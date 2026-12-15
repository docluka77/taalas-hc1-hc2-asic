set f [open [file join [file dirname [info script]] input_hold.tcl]]
set s [read $f]
close $f
if {![info complete $s]} {error "bad TCL"}
eval [string range $s [string first "proc cfg_rows" $s] [expr {[string first "set cfg_limit 9" $s]-1}]]
foreach {n expected} {8 0 11 0 12 1 16 5 19 8 20 9 23 9} {
    if {[cfg_move_count $n 1]!=$expected || [cfg_move_count $n 0]!=($n<12 ? 0:8)} {error "bad move $n"}
}
puts CONFIG_MOVE_BOUNDS_PASS
set entry "    4.5000   slack (MET)\n"
if {[cfg_data_guard [string repeat $entry 128]]!=3} {error "lost safe pad"}
if {[cfg_data_guard "[string repeat $entry 127] 2.0 slack (MET)\n"]!=0} {error "exceeded margin"}
if {![catch {cfg_data_guard $entry}]} {error "accepted truncated report"}
if {$argc} {
    set f [open [lindex $argv 0]]
    puts "LIVE_DATA_GUARD [cfg_data_guard [read $f]]"
    close $f
}

foreach {n expected} {9 0 11 0 12 1 18 7 22 11 28 12} {
    if {[cfg_move_count $n 2]!=$expected} {error "adaptive relocation $n"}
}
foreach {low high result} {
    {ss 1.4 tt 1.1 ff 0.90} {ss 8 tt 12 ff 15} {0 0 6}
    {ss 0.04 tt 0.07 ff 0.03} {ss 5.63 tt 11 ff 15} {4 4 4}
    {ss 0.04 tt 0.07 ff 0.03} {ss 1.1 tt 11 ff 15} {0 4 0}
    {ss 0.04 tt 0.07 ff 0.03} {ss 10 tt 2.3 ff 15} {2 4 2}
} {
    if {[cfg_budget $low $high] ne $result} {error "incorrect guard for $low $high"}
}
if {![catch {cfg_budget {ss 0.7 tt 0.8} {ss 5 tt 7 ff 9}}]} {error "accepted missing corner"}
puts CONFIG_BUDGET_PASS
# Supply different measured constraints for each bus and exercise parsing.
proc get_full_name {port} {return $port}
proc report_checks {args} {
    set port [lindex [lindex $args 1] 0]
    set c [lindex $args 3]
    set kind [lindex $args 5]
    set value [expr {$kind eq "max" ? 5.63 : ($port eq "cfg_valid_i" ? 0.03 : 1.20)}]
    set f [open [lindex $args end] w]
    puts $f "Startpoint: $port (input port)\nCorner: $c\nclock network delay (propagated)\n$value slack (MET)"
    close $f
}
set signals cfg_valid_i
foreach {bus n} {cfg_addr_i 16 cfg_space_i 3 cfg_data_i 128} {
    for {set i 0} {$i<$n} {incr i} {lappend signals [format {%s[%d]} $bus $i]}
}
set root [pwd]
if {[info exists ::env(TMPDIR)]} {set root $::env(TMPDIR)}
set filename [file join $root cfg_test_[pid]_[clock clicks]]
if {[llength [glob -nocomplain "$filename*"]]} {error "test collision"}
set pads [cfg_budgets $signals $filename]
if {$pads ne {cfg_valid_i 4 cfg_addr_i 0 cfg_space_i 0 cfg_data_i 0}} {error "coupled bus padding"}
foreach bus [dict keys $pads] {
    foreach c {ss tt ff} {
        foreach kind {min max} {file delete -- $filename.$bus.$c.$kind.rpt}
    }
}
puts CONFIG_BUS_ISOLATION_PASS

# Minimal OpenDB-shaped graph. Include both select polarities, a verified
# buffer, an inverter, the wrong data bit and an ambiguous mux.
proc mock_mux {op pin} {return $pin}
proc A0 {op} {return $::leg0}
proc A1 {op} {return $::leg1}
proc direct {op} {return {mock_bterm}}
proc mock_bterm {op} {
    if {$op eq "getIoType"} {return INPUT}
    return {cfg_data_i[34]}
}
proc internal {op} {
    if {$op eq "getBTerms"} {return {}}
    return {mock_out}
}
proc mock_out {op} {
    switch -- $op {
        getMTerm {return mock_out}
        getIoType {return OUTPUT}
        getInst {return mock_driver}
    }
}
proc mock_driver {op args} {
    switch -- $op {
        getMaster {return mock_driver}
        getName {return $::cell}
        findITerm {return mock_buffer_input}
    }
}
proc mock_buffer_input {op} {return direct}
set leg0 internal
set leg1 direct
set cell sg13g2_dfrbpq_2
if {[cfg_select_data mock_mux {cfg_data_i[34]}] ne "A1"} {error "missed A1"}
set leg0 direct
set leg1 internal
if {[cfg_select_data mock_mux {cfg_data_i[34]}] ne "A0"} {error "missed A0"}
if {![catch {cfg_select_data mock_mux {cfg_data_i[33]}}]} {error "accepted wrong bit"}
set cell sg13g2_buf_4
if {![catch {cfg_select_data mock_mux {cfg_data_i[34]}}]} {error "ambiguous data leg"}
set leg0 NULL
if {[cfg_select_data mock_mux {cfg_data_i[34]}] ne "A1"} {error "unrecognized buffer"}
set cell sg13g2_inv_1
if {![catch {cfg_select_data mock_mux {cfg_data_i[34]}}]} {error "accepted inversion"}
puts CONFIG_MUX_POLARITY_PASS


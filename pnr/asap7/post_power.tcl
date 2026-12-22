# Measured transition counts per cycle and time high from the active TT window.
# Resolve names by actual net objects, including vector bits and escaped names.
set fp [open "$inputs/activity/activity.tsv" r]
while {[gets $fp line] >= 0} {
    lassign [split $line "\t"] label toggles duty
    set wave($label) [list $toggles $duty]
}
close $fp
set misses [open missing.tsv w]
set drivers 0
set ports 0
set clocks 0
set missing 0
set nets 0
foreach port [all_inputs] {
    set name [get_name $port]
    if {![info exists wave($name)]} {
        puts $misses "input\t$name"
        incr missing
        continue
    }
    lassign $wave($name) act duty
    if {$name eq [expr {$smoke ? "clk_i" : "clk"}]} {
        if {abs($act - 2.0) > 0.02 || abs($duty - 0.5) > 0.01} {error "Clock mismatch"}
        incr clocks
        continue
    }
    set_power_activity -input_ports $port -activity $act -duty $duty
    incr ports
}
foreach net [get_nets -hierarchical *] {
    set drv [get_pins -quiet -of_objects $net -filter "direction == output"]
    if {![llength $drv]} {continue}
    incr nets
    set name [string map [list "\\" ""] [get_full_name $net]]
    if {![info exists wave($name)]} {
        puts $misses "net\t$name"
        incr missing
        continue
    }
    lassign $wave($name) act duty
    set_power_activity -pins $drv -activity $act -duty $duty
    incr drivers [llength $drv]
}
close $misses
puts "POST_ACTIVITY inputs=$ports drivers=$drivers driven_nets=$nets clocks=$clocks missing=$missing"
if {$clocks != 1 || !$drivers || !$ports || $missing} {error "Incomplete direct VCD coverage"}
report_power -corner tt
set_pdnsim_source_settings -bump_dx 12 -bump_dy 12 -bump_size 3 -bump_interval 2
foreach {net volts} {VDD 0.70 VSS 0.0} {
    check_power_grid -net $net
    set_pdnsim_net_voltage -net $net -voltage $volts -corner tt
    puts "POST_GRID $net"
    analyze_power_grid -net $net -corner tt -source_type BUMPS -enable_em \
        -em_outfile "grid.$net.currents.csv" -voltage_file "grid.$net.voltages.csv"
}

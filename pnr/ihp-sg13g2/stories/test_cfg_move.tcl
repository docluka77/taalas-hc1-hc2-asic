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

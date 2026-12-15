# Isolate weak gates from long wires on slow setup paths. Keep the original
# signal net on the load side so the inserted buffer drives every old load.
estimate_parasitics -placement
# The previous route lost up to 1.57 ns on arithmetic endpoints.
# Include alternate paths to the same register in the final drive pass.
set window [expr {$stage eq "strengthen" ? 2.40 : 1.0}]
set paths [expr {$stage eq "strengthen" ? 3 : 1}]
report_checks -corner ss -path_delay max -group_count 12000 -endpoint_count $paths \
    -slack_max $window -digits 5 -no_line_splits -fields {slew capacitance fanout} \
    > $w/$stage.targets.rpt
set block [ord::get_db_block]
set targets {}
set f [open $w/$stage.targets.rpt r]
while {[gets $f line]>=0} {
    if {![regexp {^\s*\d+\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+[-0-9.]+\s+[\^v]\s+(\w+)/(\w+)\s+\((sg13g2_\w+_[12])\)} $line -> cap slew delay inst pin cell]} {continue}
    if {$stage eq "strengthen"} {
        # After long branches are rebuilt, smaller loads on slow XOR
        # and carry outputs dominate. A buf_4 presents about 3.7 fF.
        if {$cap<0.016 || $slew<0.26 || $delay<0.26} {continue}
        if {[regexp {^sg13g2_buf_} $cell]} {continue}
    } elseif {$cap<0.050 || $slew<0.40 || $delay<0.45} {continue}
    if {[regexp {^sg13g2_(df|dl|dly|tie|clk)} $cell]} {continue}
    set size [expr {$cap>0.18 ? 16 : 8}]
    if {$stage eq "strengthen" && $cap<0.066} {set size 4}
    dict set targets [list $inst $pin $cell] $size
}
close $f
if {$stage eq "strengthen" && $::env(BITS)==10} {
    source [file join $::env(SCRIPTS) branch.tcl]
    source [file join $::env(SCRIPTS) ready_branch.tcl]
    puts "CONFIG_READY [ready_split]"
}
source [file join $::env(SCRIPTS) isolate.tcl]

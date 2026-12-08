# Isolate weak gates from long wires on slow setup paths. Keep the original
# signal net on the load side so the inserted buffer drives every old load.
estimate_parasitics -placement
report_checks -corner ss -path_delay max -group_count 12000 -endpoint_count 1 \
    -slack_max 1.0 -digits 5 -no_line_splits -fields {slew capacitance fanout} \
    > $w/$stage.targets.rpt
set block [ord::get_db_block]
set targets {}
set f [open $w/$stage.targets.rpt r]
while {[gets $f line]>=0} {
    if {![regexp {^\s*\d+\s+([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+[-0-9.]+\s+[\^v]\s+(\w+)/(\w+)\s+\((sg13g2_\w+_[12])\)} $line -> cap slew delay inst pin cell]} {continue}
    if {$cap<0.050 || $slew<0.40 || $delay<0.45} {continue}
    if {[regexp {^sg13g2_(df|dl|dly|tie|clk)} $cell]} {continue}
    dict set targets [list $inst $pin $cell] [expr {$cap>0.18 ? 16 : 8}]
}
close $f
source [file join $::env(SCRIPTS) isolate.tcl]

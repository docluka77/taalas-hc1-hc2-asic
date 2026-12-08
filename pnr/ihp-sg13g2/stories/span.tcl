# Inspect all signal nets, including paths hidden by a worse predecessor
# at the same endpoint. The placement model is 0.173 fF/um on data nets.
set block [ord::get_db_block]
set targets {}
foreach net [$block getNets] {
    if {[$net getSigType] ne "SIGNAL"} {continue}
    set terms [$net getITerms]
    if {[llength $terms]<2} {continue}
    set key {}
    foreach t $terms {
        set pin [$t getMTerm]
        if {[$pin getIoType] ne "OUTPUT"} {continue}
        set i [$t getInst]
        set cell [[$i getMaster] getName]
        if {![regexp {^sg13g2_(a|o|n|x|mux|inv|maj|buf|ha|fa)\w*_[12]$} $cell]} {break}
        set key [list [$i getName] [$pin getName] $cell]
        break
    }
    if {![llength $key]} {continue}
    set l 10000000
    set b 10000000
    set r 0
    set tmax 0
    foreach term $terms {
        lassign [$term getAvgXY] ok x y
        if {!$ok} {error "missing data pin geometry"}
        set l [expr {min($l,$x)}]
        set r [expr {max($r,$x)}]
        set b [expr {min($b,$y)}]
        set tmax [expr {max($tmax,$y)}]
    }
    set span [expr {$r-$l+$tmax-$b}]
    if {$span>=230000} {dict set targets $key [expr {$span>=950000 ? 16 : 8}]}
}
source [file join $::env(SCRIPTS) isolate.tcl]

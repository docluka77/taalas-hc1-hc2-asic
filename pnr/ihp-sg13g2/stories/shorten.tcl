set targets {}
foreach i [$block getInsts] {
    set m [[$i getMaster] getName]
    if {![string match sg13g2_df* $m]} {continue}
    set pin [$i findITerm Q]
    if {$pin eq "NULL"} {continue}
    set net [$pin getNet]
    if {$net eq "NULL" || [$net getSigType] ne "SIGNAL"} {continue}
    lassign [$pin getAvgXY] ok x y
    foreach term [$net getITerms] {
        lassign [$term getAvgXY] ok u v
        if {abs($u-$x)+abs($v-$y)>420000} {
            dict set targets [list [$i getName] Q $m] 8
            break
        }
    }
}
source [file join $::env(SCRIPTS) isolate.tcl]

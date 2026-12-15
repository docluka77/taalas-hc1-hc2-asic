# Keep the port driver and every external branch intact. Only duplicate
# the identity-buffer portion leading to the internal AND input.
proc ready_source {net} {
    set visited {}
    set output $net
    for {set depth 0} {$depth<64} {incr depth} {
        if {$net eq "NULL" || [dict exists $visited $net]} {error "invalid ready tree"}
        dict set visited $net 1
        if {[$net getSigType] ne "SIGNAL" || [$net getWire] ne "NULL" ||
            [llength [$net getSWires]] || ($net ne $output && [llength [$net getBTerms]])} {return {}}
        set drivers {}
        foreach t [$net getITerms] {
            if {[[$t getMTerm] getIoType] eq "OUTPUT"} {lappend drivers $t}
        }
        if {[llength $drivers]!=1} {error "ambiguous ready driver"}
        set pin [lindex $drivers 0]
        set i [$pin getInst]
        set cell [[$i getMaster] getName]
        if {![regexp {^sg13g2_buf_(1|2|4|8|16)$} $cell]} {
            # Include no logic (even an inverter) in the bypass.
            if {!$depth} {return {}}
            return [list $net $pin $depth]
        }
        if {[[$pin getMTerm] getName] ne "X"} {error "bad ready buffer"}
        set net [[$i findITerm A] getNet]
    }
    error "unexpected ready depth"
}
proc ready_split {} {
    global block master boxes nbuf
    set net NULL
    foreach port [$block getBTerms] {
        if {[$port getName] ne "cfg_ready_o" || [$port getIoType] ne "OUTPUT"} {continue}
        set net [$port getNet]
    }
    if {$net eq "NULL" || [llength [$net getBTerms]]!=1} {return "no unique port"}
    set loads {}
    foreach t [$net getITerms] {
        if {[[$t getMTerm] getIoType] eq "INPUT"} {lappend loads $t}
    }
    if {[llength $loads]!=1} {return "unexpected internal leaves"}
    set load [lindex $loads 0]
    set inst [$load getInst]
    if {![regexp {^sg13g2_and2_[0-9]+$} [[$inst getMaster] getName]] ||
        [[$load getMTerm] getName] ni {A B}} {return "unexpected internal load"}
    set driver [ready_source $net]
    if {![llength $driver]} {return "no verified upstream branch"}
    lassign $driver root source depth
    lassign [$source getAvgXY] ok x y
    if {!$ok} {error "missing source location"}
    lassign [$load getAvgXY] ok u v
    if {!$ok} {error "missing sink location"}
    set distance [expr {abs($u-$x)+abs($v-$y)}]
    if {$distance<1300000} {return "short branch $distance"}
    set master [[ord::get_db] findMaster sg13g2_buf_16]
    set nbuf 0
    set boxes {}
    foreach i [$block getInsts] {
        if {![[$i getMaster] isBlock]} {continue}
        set b [$i getBBox]
        lappend boxes [list [expr {[$b xMin]-14000}] [expr {[$b yMin]-12000}] \
                           [expr {[$b xMax]+14000}] [expr {[$b yMax]+12000}]]
    }
    set steps [expr {int(ceil($distance/600000.0))}]
    set path $root
    for {set i 0} {$i<$steps} {incr i} {
        set bx [expr {$x+($u-$x)*$i/$steps}]
        set by [expr {$y+($v-$y)*$i/$steps}]
        set path [lindex [branch $path $bx $by ready_tree SIGNAL] 0]
    }
    $load disconnect
    $load connect $path
    return "split [$inst getName] depth=$depth dbu=$distance repeaters=$nbuf"
}


# Recover local leaves that were sent to the far side of a cluster
# and back. Retain the first and last buffers, and every shared fork.
proc fold_candidates {text} {
    set chains {}
    set chain {}
    foreach line [split "$text\n" "\n"] {
        if {[regexp {[\^v] (critical_tree_\d+)/X \(sg13g2_buf_16\)} $line -> i]} {
            lappend chain $i
        } else {
            if {[llength $chain]>=6} {dict set chains $chain 1}
            set chain {}
        }
    }
    return [dict keys $chains]
}
proc fold_shape {pts} {
    set length 0
    lassign [lindex $pts 0] x y
    foreach pt [lrange $pts 1 end] {
        lassign $pt a b
        incr length [expr {abs($a-$x)+abs($b-$y)}]
        set x $a
        set y $b
    }
    lassign [lindex $pts 0] a b
    set direct [expr {abs($a-$x)+abs($b-$y)}]
    return [list [expr {$direct<=150000 && $length>=2000000}] $direct $length]
}
proc fold_chain {block names} {
    set cells {}
    set nets {}
    set pts {}
    set last NULL
    set fork -1
    foreach name $names {
        set i [$block findInst $name]
        if {$i eq "NULL" || [[$i getMaster] getName] ne "sg13g2_buf_16"} {return 0}
        set n [[$i findITerm X] getNet]
        if {$n eq "NULL" || [$n getSigType] ne "SIGNAL" || [llength [$n getBTerms]] ||
            [llength [$n getSWires]] || [$n getWire] ne "NULL"} {return 0}
        if {$last ne "NULL" && [[$i findITerm A] getNet] ne $last} {return 0}
        if {$last ne "NULL" && [llength [$last getITerms]]>2} {
            set fork [expr {[llength $cells]-1}]
        }
        set drivers 0
        foreach t [$n getITerms] {
            if {[[$t getMTerm] getIoType] eq "OUTPUT"} {incr drivers}
        }
        if {$drivers!=1 || [llength [$n getITerms]]<2} {error "invalid branch $name"}
        lassign [[$i findITerm X] getAvgXY] ok x y
        if {!$ok} {error "missing coordinates $name"}
        lappend pts [list $x $y]
        lappend cells $i
        lappend nets $n
        set last $n
    }
    lassign [fold_shape $pts] near direct length
    if {!$near || $fork<0 || $fork>=[llength $cells]-2} {return 0}
    # No branch of the old fork becomes an undriven stub. All intermediate
    # output nets must be private two-terminal connections.
    set start [expr {$fork+1}]
    set discard [lrange $nets $start end-1]
    foreach n $discard {
        if {[llength [$n getITerms]]!=2} {error "shared buffer output"}
    }
    set sink [[lindex $cells end] findITerm A]
    $sink disconnect
    $sink connect [lindex $nets 0]
    foreach i [lrange $cells $start end-1] {odb::dbInst_destroy $i}
    foreach n $discard {
        if {[llength [$n getITerms]]} {error "live buffer net"}
        odb::dbNet_destroy $n
    }
    puts "LOCAL_LEAF [lindex $names 0] [lindex $names end] direct=$direct tree=$length removed=[llength $discard]"
    return [llength $discard]
}
proc fold_local {w} {
    set f [open $w/ports.ss.max.rpt r]
    set chains [fold_candidates [read $f]]
    close $f
    set total 0
    foreach chain $chains {
        incr total [fold_chain [ord::get_db_block] $chain]
    }
    puts "LOCAL_REMOVED $total"
}


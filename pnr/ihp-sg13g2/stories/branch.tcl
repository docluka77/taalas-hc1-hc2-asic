proc branch {parent x y prefix type} {
    global block master boxes nbuf
    set x [expr {int(max(120000,min(8880000,$x)))}]
    set y [expr {int(max(120000,min(8880000,$y)))}]
    foreach box $boxes {
        lassign $box l b r t
        if {$x<=$l || $x>=$r || $y<=$b || $y>=$t} {continue}
        set delta [expr {min($x-$l,$r-$x,$y-$b,$t-$y)}]
        if {$delta==$x-$l} {set x $l} elseif {$delta==$r-$x} {set x $r} \
        elseif {$delta==$y-$b} {set y $b} else {set y $t}
    }
    set name ${prefix}_[incr nbuf]
    set i [odb::dbInst_create $block $master $name]
    set net [odb::dbNet_create $block ${name}_out]
    $net setSigType $type
    $i setLocation [expr {$x-6000}] [expr {$y-1900}]
    $i setPlacementStatus PLACED
    [$i findITerm A] connect $parent
    [$i findITerm X] connect $net
    return [list $net $x $y]
}

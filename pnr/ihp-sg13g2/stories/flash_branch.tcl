# Split a long data branch on the INT10 RoPE map before legalization.
# Refuse any change in driver or sinks. Keep the original four data loads
# and insert only non-inverting repeaters on long connections.
proc flash_branch {block net expected} {
    if {$net eq "NULL" || [$net getSigType] ne "SIGNAL" ||
        [llength [$net getBTerms]] || [llength [$net getSWires]] ||
        [$net getWire] ne "NULL"} {error "not an unrouted internal signal"}
    set actual {}
    foreach pin [$net getITerms] {
        set inst [$pin getInst]
        set p [$pin getMTerm]
        set key "[$inst getName]/[$p getName]"
        lassign [$pin getAvgXY] ok x y
        if {!$ok} {error "unplaced $key"}
        set role [list [[$inst getMaster] getName] [$p getIoType]]
        if {![dict exists $expected $key] || $role ne [dict get $expected $key]} {
            error "unexpected Flash endpoint $key $role"
        }
        dict set actual $key [list $pin $x $y]
    }
    if {[lsort [dict keys $actual]] ne [lsort [dict keys $expected]]} {error "incomplete Flash net"}
    return $actual
}
proc distribute_flash {block} {
    global boxes master nbuf
    set net [$block findNet net58678]
    set endpoints [flash_branch $block $net {
        wire58678/X {sg13g2_buf_16 OUTPUT}
        _1286566_/A {sg13g2_buf_16 INPUT}
        _1326742_/B1 {sg13g2_a22oi_1 INPUT}
        _1326869_/A2 {sg13g2_a22oi_1 INPUT}
        _1327120_/A2 {sg13g2_a22oi_1 INPUT}
    }]
    lassign [dict get $endpoints wire58678/X] source x y
    set master [[ord::get_db] findMaster sg13g2_buf_16]
    if {$master eq "NULL" || [$block findInst flash_leg_1] ne "NULL"} {error "invalid Flash ECO input"}
    set boxes {}
    set nbuf 0
    foreach i [$block getInsts] {
        if {![[$i getMaster] isBlock]} {continue}
        set b [$i getBBox]
        lappend boxes [list [expr {[$b xMin]-14000}] [expr {[$b yMin]-12000}] \
                          [expr {[$b xMax]+14000}] [expr {[$b yMax]+12000}]]
    }
    foreach key [lsort [dict keys $endpoints]] {
        if {$key eq "wire58678/X"} {continue}
        lassign [dict get $endpoints $key] pin u v
        set dx [expr {$u-$x}]
        set dy [expr {$v-$y}]
        set length [expr {abs($dx)+abs($dy)}]
        set steps [expr {int(ceil($length/550000.0))}]
        puts "FLASH_BRANCH $key source=$x,$y load=$u,$v distance=$length"
        if {$length<350000} {continue}
        set path $net
        for {set j 0} {$j<$steps} {incr j} {
            set bx [expr {$x+$dx*$j/$steps}]
            set by [expr {$y+$dy*$j/$steps}]
            set path [lindex [branch $path $bx $by flash_leg SIGNAL] 0]
        }
        $pin disconnect
        $pin connect $path
    }
    if {$nbuf<1 || $nbuf>128} {error "invalid branch count $nbuf"}
    puts "FLASH_REPEATERS $nbuf"
}


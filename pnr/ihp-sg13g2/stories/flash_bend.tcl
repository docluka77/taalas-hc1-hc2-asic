# A single branch point in the open channel below the bank. Coordinates
# are DBU relative to the full INT10 floorplan. The optional offset is
# used only by the cropped routing test.
proc flash_bend {db {ox 0} {oy 0}} {
    global block boxes master nbuf
    if {$block ne $db || [$block getDbUnitsPerMicron]!=1000} {error "unexpected floorplan"}
    set net [$block findNet net58678]
    set endpoints [flash_branch $block $net {
        wire58678/X {sg13g2_buf_16 OUTPUT}
        _1286566_/A {sg13g2_buf_16 INPUT}
        _1326742_/B1 {sg13g2_a22oi_1 INPUT}
        _1326869_/A2 {sg13g2_a22oi_1 INPUT}
        _1327120_/A2 {sg13g2_a22oi_1 INPUT}
    }]
    set master [[ord::get_db] findMaster sg13g2_buf_16]
    if {$master eq "NULL" || [$block findInst common_leg_1] ne "NULL" ||
        [$block findNet common_leg_1_out] ne "NULL"} {error "branch already present"}
    foreach {pin x y} {
        wire58678/X 1779837 2704548
        _1286566_/A 1775810 2681705
        _1326742_/B1 2208518 1990086
        _1326869_/A2 2262335 1975240
        _1327120_/A2 2252255 2001320
    } {
        lassign [dict get $endpoints $pin] term u v
        if {abs($u+$ox-$x)>10000 || abs($v+$oy-$y)>10000} {
            error "Flash endpoint outside calibrated region $pin"
        }
    }
    set nbuf 0
    set boxes {}
    set px [expr {1796000-$ox}]
    set py [expr {2010000-$oy}]
    foreach inst [$block getInsts] {
        if {![[$inst getMaster] isBlock]} {continue}
        set b [$inst getBBox]
        if {$px>[$b xMin]-14000 && $px<[$b xMax]+14000 &&
            $py>[$b yMin]-12000 && $py<[$b yMax]+12000} {error "macro obstructs bend"}
    }
    lassign [branch $net $px $py common_leg SIGNAL] path x y
    if {$px!=$x || $py!=$y || $nbuf!=1} {error "bad branch position"}
    foreach key {_1326742_/B1 _1326869_/A2 _1327120_/A2} {
        set pin [lindex [dict get $endpoints $key] 0]
        $pin disconnect
        $pin connect $path
    }
    if {[llength [$path getITerms]]!=4 || [llength [$net getITerms]]!=3} {
        error "wrong branch degree"
    }
    puts "STORIES_FLASH_BEND $px $py"
}

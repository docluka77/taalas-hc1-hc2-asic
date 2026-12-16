# Used instead of inserting a new input delay chain. The parent must
# already have propagated CTS, two handshake ports and six delay cells.
proc t6_handshake {block} {
    set n 0
    foreach port {in_valid_i logit_ready_i} {
        set wire $port
        for {set j 0} {$j < 3} {incr j} {
            set name handshake_[incr n]
            set d [$block findInst $name]
            if {$d eq "NULL" || [[$d getMaster] getName] ne "sg13g2_dlygate4sd3_1" ||
                [[[$d findITerm A] getNet] getName] ne $wire ||
                [[[$d findITerm X] getNet] getName] ne "${name}_out"} {error "bad delay $name"}
            set wire ${name}_out
        }
    }
    puts "INPUT_DELAYS 2 2 $n"
}
proc t6_move {block file} {
    if {[$block getDbUnitsPerMicron] != 1000} {error "T6 requires 1000 DBU/um"}
    set f [open $file r]
    set seen {}
    set banks 0
    set leaves 0
    while {[gets $f line] >= 0} {
        set row [split $line "\t"]
        if {[llength $row] != 10} {error "bad plan syntax"}
        lassign $row n master x y o status nx ny no tag
        set i [$block findInst $n]
        if {[dict exists $seen $n] || $i eq "NULL" || [[$i getMaster] getName] ne $master ||
            [$i getPlacementStatus] ne $status || [$i getOrient] ne $o ||
            [[$i getBBox] xMin] != $x || [[$i getBBox] yMin] != $y} {error "stale plan for $n"}
        dict set seen $n 1
        if {$tag eq "macro"} {
            if {$master ne "RM_IHPSG13_1P_4096x16_c3_bm_bist" || $status ne "LOCKED" ||
                $no ne $o || $ny != $y || $nx-$x != ($o eq "R180" ? 320 : -320)} {error "bad phase $n"}
            incr banks
            $i setPlacementStatus PLACED
        } else {
            if {$status ne "PLACED" || $no ni {R0 MX} || $nx%480 || $ny%3780 ||
                ![regexp {^sg13g2_(buf_|dlygate)} $master] || $tag eq "A_CLK"} {error "invalid cell $n"}
            incr leaves
        }
        $i setOrient $no
        $i setLocation $nx $ny
        $i setPlacementStatus $status
        if {[[$i getBBox] xMin] != $nx || [[$i getBBox] yMin] != $ny ||
            [$i getOrient] ne $no || [$i getPlacementStatus] ne $status} {error "move failed $n"}
    }
    close $f
    if {$banks != 64 || $leaves ni {1984 3008}} {error "incomplete T6 set"}
    puts "T6_MOVED $banks $leaves"
}
set block [ord::get_db_block]
t6_handshake $block
check_placement
t6_move $block $w/moves.tsv
check_placement
puts T6_LEGAL
write_db $w/handshake.odb

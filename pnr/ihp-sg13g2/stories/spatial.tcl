# Balanced spatial clock distribution for the fixed 9 mm Stories outline.
# Start before CTS. All added cells are non-inverting. Coordinates are nm.
set block [ord::get_db_block]
if {[$block getDbUnitsPerMicron]!=1000} {error "expected nm DBU"}
set master [[ord::get_db] findMaster sg13g2_buf_16]
set clk [$block findNet clk]
set boxes {}
set sinks {}
set nbuf 0
set nr 0
set nf 0
foreach pin [$clk getITerms] {
    lassign [$pin getAvgXY] ok x y
    if {!$ok} {error "unplaced clock sink"}
    set inst [$pin getInst]
    switch -- [[$pin getMTerm] getName] {
        A_CLK {
            set box [$inst getBBox]
            set lo [$box yMin]
            set hi [$box yMax]
            lappend boxes [list [expr {[$box xMin]-15000}] [expr {$lo-13000}] \
                               [expr {[$box xMax]+15000}] [expr {$hi+13000}]]
            set y [expr {$y-$lo<$hi-$y ? $lo-18000 : $hi+18000}]
            set kind ram
            incr nr
        }
        CLK {set kind reg; incr nf}
        default {error "unexpected pre-tree clock sink"}
    }
    lappend sinks [list $x $y $pin $kind]
}
if {$nr!=$expected || $nf+$nr!=[llength [all_registers]]} {error "clock sink mismatch"}

# Place branch points outside macro interiors. Detailed placement aligns
# sites and resolves local overlaps after the complete tree is present.
source [file join $::env(SCRIPTS) branch.tcl]
proc tap {parent x y} {
    return [lindex [branch $parent $x $y spatial CLOCK] 0]
}
proc leaf {parent points} {
    set x 0
    set y 0
    foreach point $points {
        incr x [lindex $point 0]
        incr y [lindex $point 1]
    }
    set n [llength $points]
    set net [tap $parent [expr {$x/$n}] [expr {$y/$n}]]
    foreach point $points {
        set pin [lindex $point 2]
        $pin disconnect
        $pin connect $net
    }
}
proc distribute {parent x y level points} {
    if {$level==12} {
        set regs {}
        foreach point $points {
            if {[lindex $point 3] eq "ram"} {leaf $parent [list $point]} else {lappend regs $point}
        }
        set regs [lsort -integer -index 0 $regs]
        for {set i 0} {$i<[llength $regs]} {incr i 12} {
            leaf $parent [lrange $regs $i [expr {$i+11}]]
        }
        return
    }
    set axis [expr {$level%2}]
    set mid [lindex [list $x $y] $axis]
    set half [expr {2200000>>($level/2)}]
    set steps [expr {int(ceil($half/400000.0))}]
    set children {}
    foreach point $points {
        dict lappend children [expr {[lindex $point $axis]<$mid ? -1 : 1}] $point
    }
    dict for {sign subset} $children {
        set branch $parent
        for {set k 1} {$k<=$steps} {incr k} {
            set delta [expr {$sign*$half*$k/$steps}]
            set cx [expr {$x+(!$axis)*$delta}]
            set cy [expr {$y+$axis*$delta}]
            set branch [tap $branch $cx $cy]
        }
        distribute $branch $cx $cy [expr {$level+1}] $subset
    }
}
set trunk $clk
foreach x {135 570 1005 1440 1875 2310 2745 3180 3615 4050 4500} {
    set trunk [tap $trunk [expr {$x*1000}] 7950000]
}
foreach y {7520 7090 6660 6230 5800 5370 4940 4500} {
    set trunk [tap $trunk 4500000 [expr {$y*1000}]]
}
distribute $trunk 4500000 4500000 0 $sinks
if {[llength [$clk getITerms]]!=1} {error "unassigned root sinks"}
puts "SPATIAL_TREE flops=$nf macros=$nr buffers=$nbuf"
global_connect
write_db $w/retap.odb
detailed_placement -max_displacement {400 400}
check_placement
write_db $w/spatial.odb

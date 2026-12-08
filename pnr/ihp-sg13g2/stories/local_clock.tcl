# The trunk waypoints follow free channels in the 9 mm Stories floorplan.
# Keep the package-facing port and existing tree root fixed in the netlist.
set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]
set root [$block findInst clkbuf_0_clk]
set driver [$root getMaster]
if {[$driver getName] ne "sg13g2_buf_16" || $dbu != 1000} {error "unexpected CTS base"}
proc drive {name input x y} {
    global block driver
    set inst [odb::dbInst_create $block $driver $name]
    set net [odb::dbNet_create $block ${name}_out]
    $net setSigType CLOCK
    $inst setLocation [expr {int($x-6000)}] [expr {int($y-1900)}]
    $inst setPlacementStatus PLACED
    [$inst findITerm A] connect $input
    [$inst findITerm X] connect $net
    return $net
}
proc reconnect {pin net} {
    $pin disconnect
    $pin connect $net
}
set trunk [[$root findITerm A] getNet]
if {[$trunk getName] ne "clk" || [llength [$trunk getITerms]]!=1} {error "unexpected root input"}
set j 0
foreach x {135 580 1025 1470 1915 2360 2805 3250 3695 4140 4585 5040} {
    set trunk [drive trunk_[incr j] $trunk [expr {$x*1000}] 7950000]
}
foreach y {7520 7090 6660 6230 5800 5370 4940} {
    set trunk [drive trunk_[incr j] $trunk 5040000 [expr {$y*1000}]]
}
reconnect [$root findITerm A] $trunk
set leaves {}
set macros {}
foreach i [$block getInsts] {
    if {[[$i getMaster] isBlock]} {lappend macros $i}
    if {![string match clkbuf_* [$i getName]]} {continue}
    if {![string match clknet_*__leaf_clk [[[$i findITerm X] getNet] getName]]} {continue}
    set pin [$i findITerm X]
    lassign [$pin getAvgXY] ok x y
    if {!$ok} {error "missing buffer geometry"}
    set net [$pin getNet]
    lappend leaves [list $x $y $net [llength [$net getITerms]]]
}
if {[llength $macros]!=$expected || ![llength $leaves]} {error "unexpected tree"}
set n 0
foreach i $macros {
    set pin [$i findITerm A_CLK]
    lassign [$pin getAvgXY] ok x y
    if {!$ok} {error "missing SRAM clock geometry"}
    set box [$i getBBox]
    set target [expr {$y-[$box yMin] < [$box yMax]-$y ? [$box yMin]-16000 : [$box yMax]+16000}]
    set best Inf
    foreach leaf $leaves {
        lassign $leaf lx ly net fan
        set cost [expr {abs($x-$lx)+abs($target-$ly)+6000*$fan}]
        if {$cost<$best} {set best $cost; set tap $net}
    }
    set out [drive ramclk_[incr n] $tap $x $target]
    reconnect $pin $out
    puts "LOCAL_CLOCK [$i getName] [$tap getName] [$out getName]"
}
detailed_placement
check_placement
global_connect
write_db $w/local_clock.odb

# Read an exact SRAM-only DEF from reticle_floorplan.py into OpenDB.
# KV_MACRO_LEFS is a Tcl list of LEF paths. Macros must be fixed and
# nonoverlapping. This validation has no standard cells, nets or timing.
set_thread_count 1
read_lef $::env(KV_TECH_LEF)
foreach macro [lsort -unique $::env(KV_MACRO_LEFS)] {
    read_lef $macro
}
read_def $::env(KV_FLOORPLAN_DEF)
set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]
set extent [$block getDieArea]
set area 0
set inventory [dict create]
set boxes {}
foreach inst [$block getInsts] {
    set master [$inst getMaster]
    set name [$inst getName]
    if {[$inst getPlacementStatus] ne "FIRM" && [$inst getPlacementStatus] ne "LOCKED"} {
        error "Expected fixed macro $name, got [$inst getPlacementStatus]"
    }
    set box [$inst getBBox]
    set x0 [$box xMin]
    set y0 [$box yMin]
    set x1 [$box xMax]
    set y1 [$box yMax]
    if {$x0 < [$extent xMin] || $y0 < [$extent yMin] ||
        $x1 > [$extent xMax] || $y1 > [$extent yMax]} {
        error "Macro $name is outside the die"
    }
    dict incr inventory [$master getName]
    incr area [expr {([$master getWidth] * [$master getHeight])}]
    lappend boxes [list $x0 $y0 $x1 $y1 $name]
}
if {![llength $boxes]} { error "No hard macros loaded" }
set active {}
foreach box [lsort -integer -index 0 $boxes] {
    lassign $box x0 y0 x1 y1 name
    set next {}
    foreach other $active {
        lassign $other x0o y0o x1o y1o other_name
        if {$x1o <= $x0} { continue }
        if {$y0 < $y1o && $y0o < $y1} { error "Macro overlap: $name and $other_name" }
        lappend next $other
    }
    lappend next $box
    set active $next
}
foreach name [lsort [dict keys $inventory]] {
    puts "KV_MACRO_COUNT $name [dict get $inventory $name]"
}
puts [format "KV_FLOORPLAN_VALID macros=%d area_mm2=%.6f width_um=%.3f height_um=%.3f overlaps=0" \
    [llength $boxes] [expr {$area / (1e6 * $dbu * $dbu)}] \
    [expr {double([$extent xMax]-[$extent xMin]) / $dbu}] \
    [expr {double([$extent yMax]-[$extent yMin]) / $dbu}]]
write_db $::env(KV_FLOORPLAN_ODB)

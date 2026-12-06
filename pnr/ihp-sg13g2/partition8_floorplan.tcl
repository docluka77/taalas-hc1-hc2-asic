# Linked eight-layer SG13G2 partition. Signal placement and routing follow
# this macro, C2C pin, and power-grid checkpoint.
set_thread_count 2
set work $::env(KV_WORK)
set views $::env(KV_VIEWS)
read_lef $views/sg13g2_tech.lef
read_lef $views/sg13g2_stdcell.lef
foreach name {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    if {$name ne "sg13g2_stdcell"} { read_lef $views/$name.lef }
    read_liberty $views/${name}_typ_1p20V_25C.lib
}
read_verilog $::env(KV_NETLIST)
link_design taalas_hc1_32layer_reticle_top

set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]
set groups [dict create]
foreach macro [$block getInsts] {
    set master [$macro getMaster]
    if {![string match RM_IHPSG13_1P_* [$master getName]]} { continue }
    set name [$macro getName]
    set hierarchy [string map [list [format %c 92] ""] $name]
    if {![regexp {gen_layer_tiles\[([0-7])\].*u_(key|value)_bank.*gen_depth\[([0-7])\]} \
            $hierarchy matched layer bank slice]} { error "Unexpected SRAM hierarchy $name" }
    set w [expr {double([$master getWidth]) / $dbu}]
    set h [expr {double([$master getHeight]) / $dbu}]
    dict lappend groups "$layer,$slice,$bank" [list $name $w $h]
}
if {[dict size $groups] != 128} { error "Expected eight layers, eight slices and two banks" }

# Rows of opposing SRAM pin edges leave logic and routing channels.
# Three tile columns fit in the reference 26 x 31.35 mm footprint.
set columns 3
set tile_pitch_x 8000
set tile_pitch_y 8600
set slice_pitch_x 3675
set slice_pitch_y 2000
set edge 260
set pair_gap 640
set macro_gap 40
set width 24520
set height 26320
initialize_floorplan -site CoreSite -die_area [list 0 0 $width $height] \
    -core_area [list 30 30 [expr {$width-30}] [expr {$height-30}]]
source $views/make_tracks.tcl
source $views/setRC.tcl
# The PDN TopMetal2 stripes repeat on a 25.2 um pitch. This phase leaves
# clearance at the edges of both the short VDD and VDDARRAY Metal4
# landings in the R0 and R180 SRAMs, even after track snapping.
set core_y [expr {double([[$block getCoreArea] yMin]) / $dbu}]
set supply_pitch 25.2
set sram_y_phase [expr {$core_y + 6.85}]
set expected_macros 384
set placed 0
for {set layer 0} {$layer < 8} {incr layer} {
    set row [expr {$layer / $columns}]
    set col [expr {$row % 2 ? $columns - 1 - $layer % $columns : $layer % $columns}]
    for {set slice 0} {$slice < 8} {incr slice} {
        set x0 [expr {$edge+$col*$tile_pitch_x+($slice%2)*$slice_pitch_x}]
        set y0 [expr {$edge+$row*$tile_pitch_y+($slice/2)*$slice_pitch_y}]
        foreach bank {key value} {
            set members [dict get $groups "$layer,$slice,$bank"]
            if {[llength $members] != 3} { error "Incomplete bank $layer/$slice/$bank" }
            set x $x0
            foreach macro [lsort -dictionary $members] {
                lassign $macro name w h
                set nominal_y [expr {$bank eq "key" ? $y0 : $y0+$h+$pair_gap}]
                set y [expr {$sram_y_phase + $supply_pitch *
                    round(($nominal_y - $sram_y_phase) / $supply_pitch)}]
                set orientation [expr {$bank eq "key" ? "R180" : "R0"}]
                place_macro -macro_name $name -location [list $x $y] -orientation $orientation
                incr placed
                set x [expr {$x+$w+$macro_gap}]
            }
        }
    }
}
if {$placed != $expected_macros} { error "Incorrect partition macro count" }
set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
foreach {endpoint region} {rx left:* tx right:*} {
    set ports [get_ports c2c_${endpoint}_*]
    if {[llength $ports] != 142} { error "Missing tagged C2C $endpoint terminals" }
    set_io_pin_constraint -pin_names [lmap port $ports {get_full_name $port}] -region $region
}
place_pins -hor_layers Metal3 -ver_layers Metal2
write_db $work/partition_macros.odb
puts "KV_PARTITION_MACROS layers=8 sram=$placed width_um=$width height_um=$height"

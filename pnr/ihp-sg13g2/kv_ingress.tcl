# Place the real SG13G2 macro instances retained by the HC1 timing or
# integrated synthesis flow. The default routes a small KV/Flash slice.
# KV_FLOORPLAN_ONLY=1 emits the full-depth integrated one-layer floorplan.
set_thread_count 2
set work $::env(KV_WORK)
set views $::env(KV_VIEWS)
read_lef $views/sg13g2_tech.lef
read_lef $views/sg13g2_stdcell.lef
set sram_masters {RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist}
foreach name $sram_masters { read_lef $views/$name.lef }
set multicorner [info exists ::env(KV_CORNER_VIEWS)]
if {$multicorner} {
    set corners $::env(KV_CORNER_VIEWS)
    define_corners typical slow fast
    foreach name [linsert $sram_masters 0 sg13g2_stdcell] {
        read_liberty -corner typical $views/${name}_typ_1p20V_25C.lib
        read_liberty -corner slow $corners/${name}_slow_1p08V_125C.lib
        set fast_temp [expr {$name eq "sg13g2_stdcell" ? "m40C" : "m55C"}]
        read_liberty -corner fast $corners/${name}_fast_1p32V_${fast_temp}.lib
    }
} else {
    foreach name [linsert $sram_masters 0 sg13g2_stdcell] {
        read_liberty $views/${name}_typ_1p20V_25C.lib
    }
}
read_verilog $::env(KV_NETLIST)
link_design $::env(KV_TOP)

set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]
set groups [dict create]
foreach inst [$block getInsts] {
    set master [$inst getMaster]
    if {![string match RM_IHPSG13_1P_* [$master getName]]} { continue }
    set name [$inst getName]
    if {![regexp {u_(key|value)_bank.*gen_depth\[([0-9]+)\]} [string map [list [format %c 92] ""] $name] match bank depth]} {
        error "Unclassified KV macro $name"
    }
    set width [expr {double([$master getWidth]) / $dbu}]
    set height [expr {double([$master getHeight]) / $dbu}]
    dict lappend groups "$depth,$bank" [list $name $width $height]
}
set slices [expr {[dict size $groups] / 2}]
if {$slices == 0 || [dict size $groups] != 2*$slices} { error "Missing SRAM banks" }

# Data and ECC pins are all on the bottom edge of the IHP macro. Face the
# key and value banks into a shared logic channel.
set macro_gap 40
set pair_gap 400
if {[info exists ::env(KV_PAIR_CHANNEL_UM)]} { set pair_gap $::env(KV_PAIR_CHANNEL_UM) }
set margin 100
set group_width 0
set macro_height 0
foreach bank_macros [dict values $groups] {
    if {[llength $bank_macros] != 3} { error "Expected two data macros and one ECC macro per bank slice" }
    set width 0
    foreach macro $bank_macros {
        lassign $macro name w h
        set width [expr {$width+$w+$macro_gap}]
        set macro_height [expr {max($macro_height,$h)}]
    }
    set group_width [expr {max($group_width,$width)}]
}
set columns [expr {min($slices,2)}]
set rows [expr {($slices+$columns-1)/$columns}]
set pitch_x [expr {$group_width+$margin}]
set pitch_y [expr {2*$macro_height+$pair_gap+$margin}]
set width [expr {2*$margin+$columns*$pitch_x}]
set height [expr {2*$margin+$rows*$pitch_y}]
initialize_floorplan -site CoreSite -die_area [list 0 0 $width $height] \
    -core_area [list 20 20 [expr {$width-20}] [expr {$height-20}]]
source $views/make_tracks.tcl
source $views/setRC.tcl
set placed 0
for {set depth 0} {$depth < $slices} {incr depth} {
    set x0 [expr {$margin+($depth%$columns)*$pitch_x}]
    set y0 [expr {$margin+($depth/$columns)*$pitch_y}]
    foreach bank {key value} {
        set x $x0
        set y [expr {$bank eq "key" ? $y0 : $y0+$macro_height+$pair_gap}]
        set orient [expr {$bank eq "key" ? "R180" : "R0"}]
        foreach macro [lsort -dictionary [dict get $groups "$depth,$bank"]] {
            lassign $macro name w h
            place_macro -macro_name $name -location [list $x $y] -orientation $orient
            incr placed
            set x [expr {$x+$w+$macro_gap}]
        }
    }
}
puts "KV_FLOORPLAN slices=$slices macros=$placed width_um=$width height_um=$height"
add_global_connection -net VDD -pin_pattern {^(VDD!?|VDDARRAY!)$} -power
add_global_connection -net VSS -pin_pattern {^VSS!?$} -ground
global_connect
report_design_area
write_def $work/floorplan.def
write_db $work/floorplan.odb
if {[info exists ::env(KV_FLOORPLAN_ONLY)] && $::env(KV_FLOORPLAN_ONLY)} { exit }

create_clock -name core -period $::env(KV_PERIOD_NS) [get_ports clk]
set inputs {}
foreach port [all_inputs] {
    if {[get_full_name $port] ne "clk"} { lappend inputs $port }
}
set_input_delay -clock core 0.0 $inputs
set_driving_cell -lib_cell sg13g2_buf_2 $inputs
set_output_delay -clock core 0.0 [all_outputs]
set_load 0.005 [all_outputs]
set_false_path -from [get_ports rst_n]
set_case_analysis 1 [get_ports rst_n]
repair_tie_fanout sg13g2_tiehi/L_HI
repair_tie_fanout sg13g2_tielo/L_LO
set last_layer Metal5
if {[info exists ::env(KV_MAX_SIGNAL_LAYER)]} { set last_layer $::env(KV_MAX_SIGNAL_LAYER) }
set clock_layer [expr {$multicorner ? $last_layer : "Metal5"}]
set_routing_layers -signal Metal2-$last_layer -clock Metal3-$clock_layer
set_global_routing_layer_adjustment Metal2-$last_layer [expr {$multicorner ? 0.0 : 0.05}]
place_pins -hor_layers Metal3 -ver_layers Metal2
global_placement -density 0.42 -timing_driven
estimate_parasitics -placement
repair_design -slew_margin 10 -cap_margin 10 -max_wire_length 230
detailed_placement
clock_tree_synthesis -buf_list {sg13g2_buf_4 sg13g2_buf_8 sg13g2_buf_16} \
    -root_buf sg13g2_buf_16 -obstruction_aware
detailed_placement
set_propagated_clock [get_clocks core]
estimate_parasitics -placement
if {$multicorner} {
    repair_timing -setup -max_passes 4 -setup_margin 0.8 -repair_tns 100
    detailed_placement
    estimate_parasitics -placement
    write_db $work/pre_hold.odb
    write_sdc $work/pre_hold.sdc
    if {[info exists ::env(KV_PRE_HOLD_ONLY)] && $::env(KV_PRE_HOLD_ONLY)} { exit }
    set hold_margin 0.15
    if {[info exists ::env(KV_HOLD_MARGIN_NS)]} { set hold_margin $::env(KV_HOLD_MARGIN_NS) }
    repair_timing -hold -hold_margin $hold_margin -max_buffer_percent 20
} else {
    repair_timing -setup -max_passes 2 -repair_tns 25
    repair_timing -hold -hold_margin 0.03 -max_buffer_percent 10
}
detailed_placement
check_placement
write_db $work/cts.odb
write_sdc $work/cts.sdc
set route_iterations 80
if {[info exists ::env(KV_GRT_ITERS)]} { set route_iterations $::env(KV_GRT_ITERS) }
set route_options {-allow_congestion}
if {$multicorner} { set route_options {-critical_nets_percentage 20} }
global_route -guide_file $work/route.guide -congestion_iterations $route_iterations {*}$route_options -verbose
estimate_parasitics -global_routing
set read_pins {}
set write_pins {}
foreach pin [get_pins -hierarchical *] {
    set name [get_full_name $pin]
    if {![regexp {u_(key|value)_bank} $name]} { continue }
    if {[regexp {/A_DOUT(\[|$)} $name]} { lappend read_pins $pin }
    if {[regexp {/A_(MEN|REN|WEN|ADDR|DIN|BM)(\[|$)} $name]} { lappend write_pins $pin }
}
if {[llength $read_pins] != $slices*160 || [llength $write_pins] == 0} {
    error "Incomplete SRAM timing pins"
}
puts "KV_GLOBAL_READ"
report_checks -through $read_pins -path_delay min_max -digits 4
puts "KV_GLOBAL_WRITE"
report_checks -to $write_pins -path_delay min_max -digits 4
puts "KV_GLOBAL_ALL"
report_checks -path_delay min_max -digits 4
report_worst_slack -max -digits 4
report_worst_slack -min -digits 4
if {$multicorner} {
    foreach corner {typical slow fast} {
        puts "KV_GLOBAL_CORNER $corner"
        report_checks -corner $corner -path_delay min_max -digits 4
    }
}
report_design_area
write_sdc $work/global.sdc
write_def $work/global.def
write_db $work/global.odb

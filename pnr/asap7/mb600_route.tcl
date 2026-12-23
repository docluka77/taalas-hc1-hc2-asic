set_thread_count 1
set pdk $::env(ASAP7)
set flow $::env(STORIES_FLOW)
set mode mbist
set top taalas_sram_mbist_ctrl
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
source "$flow/stories_corners.tcl"
read_lef "$pdk/lef/asap7_tech_1x_201209.lef"
read_lef "$pdk/lef/asap7sc7p5t_28_R_1x_220121a.lef"
read_verilog mapped.v
link_design $top
create_clock -name clk_i -period 600.0 [get_ports clk_i]
set_clock_uncertainty -setup 35.0 [all_clocks]
set_clock_uncertainty -hold 15.0 [all_clocks]
set_timing_derate -early 0.95
set_timing_derate -late 1.05
set_input_delay 90.0 -clock clk_i [all_inputs -no_clocks]
set_output_delay 90.0 -clock clk_i [all_outputs]
source "$pdk/setRC.tcl"
set_dont_use {ICG* SDF* *xp33* *xp5* *xp67* *x1p*}
set_placement_padding -global -left 1 -right 1
initialize_floorplan -utilization 30 -aspect_ratio 1.0 -core_space 4.0 -site asap7sc7p5t
source "$pdk/openRoad/make_tracks.tcl"
tapcell -distance 25 -tapcell_master TAPCELL_ASAP7_75t_R -endcap_master TAPCELL_ASAP7_75t_R
place_pins -hor_layers M4 -ver_layers M5
source "$pdk/openRoad/pdn/global_connect.tcl"
global_connect
source "$pdk/openRoad/pdn/grid_strategy-M1-M2-M5-M6.tcl"
pdngen
set_routing_layers -signal M2-M7 -clock M3-M7
set_global_routing_layer_adjustment M2-M7 0.25
proc legal {} {detailed_placement; check_placement -verbose}
proc show {tag} {
    puts "MEASURE $tag"
    report_worst_slack -max -digits 4
    report_worst_slack -min -digits 4
    report_tns -digits 4
    foreach kind {max min} {
        report_checks -path_delay $kind -group_count 100 -digits 4 > $tag.$kind.rpt
    }
}
global_placement -density 0.55 -pad_left 1 -pad_right 1
legal
estimate_parasitics -placement
repair_design -max_wire_length 120
legal
configure_cts_characterization -max_slew 60 -max_cap 20
clock_tree_synthesis -root_buf BUFx4_ASAP7_75t_R \
    -buf_list {BUFx4_ASAP7_75t_R BUFx8_ASAP7_75t_R} \
    -sink_clustering_enable -sink_clustering_size 20 -sink_clustering_max_diameter 40
set_propagated_clock [all_clocks]
repair_clock_nets
legal
estimate_parasitics -placement
show initial
write_db cts.odb
help repair_timing
repair_timing -setup -setup_margin 15 -max_passes 7
legal
estimate_parasitics -placement
repair_timing -hold -hold_margin 15
legal
global_connect
global_route -congestion_iterations 40
estimate_parasitics -global_routing
show grt
write_guides route.guide
write_db grt.odb
write_verilog -remove_cells TAPCELL_ASAP7_75t_R grt.v

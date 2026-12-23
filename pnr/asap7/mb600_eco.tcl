set_thread_count 1
set pdk $::env(ASAP7)
set flow $::env(STORIES_FLOW)
set mode mbist
set top taalas_sram_mbist_ctrl
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
source "$flow/stories_corners.tcl"
set prior [expr {[info exists ::env(STORIES_INPUT)] ? $::env(STORIES_INPUT) : "/in"}]
read_db "$prior/grt.odb"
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
set_propagated_clock [all_clocks]
global_route -congestion_iterations 40
estimate_parasitics -global_routing
show restored
repair_timing -setup -setup_margin 28 -max_passes 6
legal
global_connect
global_route -congestion_iterations 40
estimate_parasitics -global_routing
show grt
write_guides route.guide
write_global_route_segments route.segments
write_db grt.odb
write_verilog -remove_cells TAPCELL_ASAP7_75t_R grt.v

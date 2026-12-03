# OpenROAD 2.0, Nangate45 typical. All dimensions and timing in um/ns.
# Environment: PLATFORM, FLOW_DIR, DUT_AREA, PERIOD, MODE. TOP is optional.
set_thread_count 2
set work $::env(FLOW_DIR)
set platform $::env(PLATFORM)
read_lef $platform/NangateOpenCellLibrary.tech.lef
read_lef $platform/NangateOpenCellLibrary.macro.mod.lef
read_liberty $platform/NangateOpenCellLibrary_typical.lib
read_verilog $work/mapped.v
set top hc1_flash_path
if {[info exists ::env(TOP)]} {set top $::env(TOP)}
link_design $top
create_clock -name core -period $::env(PERIOD) [get_ports clk]
if {$top eq "hc1_flash_path"} {
    set inputs [get_ports {start_seq_i kv_valid_i kv_last_i q* k_byte* v_byte*}]
} else {
    set inputs {}
    set clock_port [get_ports clk]
    set reset_port [get_ports rst_n]
    foreach port [all_inputs] {
        if {$port ne $clock_port && $port ne $reset_port} {lappend inputs $port}
    }
}
set_input_delay 0.1 -clock core $inputs
set_driving_cell -lib_cell BUF_X1 $inputs
set_output_delay 0.1 -clock core [all_outputs]
set_load 5 [all_outputs]
set_input_delay 0.1 -clock core [get_ports rst_n]
set_false_path -from [get_ports rst_n]
set side [expr {ceil(sqrt($::env(DUT_AREA)/0.30))+20.0}]
initialize_floorplan -site FreePDK45_38x28_10R_NP_162NW_34O \
    -die_area [list 0 0 $side $side] -core_area [list 10 10 [expr {$side-10}] [expr {$side-10}]]
source $platform/make_tracks.tcl
if {[file exists $platform/pdn.tcl]} {
    add_global_connection -net VDD -inst_pattern .* -pin_pattern {^VDD$} -power
    add_global_connection -net VSS -inst_pattern .* -pin_pattern {^VSS$} -ground
    global_connect
    source $platform/pdn.tcl
    pdngen
}
repair_tie_fanout -separation 1 LOGIC0_X1/Z
repair_tie_fanout -separation 1 LOGIC1_X1/Z
source $platform/setRC.tcl
set_routing_layers -signal metal2-metal8 -clock metal3-metal8
place_pins -hor_layers metal3 -ver_layers metal4
global_placement -density 0.45
estimate_parasitics -placement
repair_design
detailed_placement
clock_tree_synthesis -root_buf BUF_X4 -buf_list {BUF_X4 BUF_X8}
detailed_placement
set_propagated_clock [get_clocks core]
global_route -guide_file $work/route.guide -congestion_report_file $work/congestion.rpt
estimate_parasitics -global_routing
# The Verilog reader can create an empty constant net even when all
# actual tie loads are connected to LOGIC0/LOGIC1 cells.
set block [ord::get_db_block]
foreach name {zero_ one_} {
    set net [$block findNet $name]
    if {$net eq "NULL"} {continue}
    if {[llength [$net getITerms]] || [llength [$net getBTerms]] || [llength [$net getSWires]]} {
        error "unbound constant net $name"
    }
    odb::dbNet_destroy $net
}
write_db $work/global.odb
report_design_area
report_worst_slack
report_tns
report_checks -path_delay max
if {[info exists ::env(ACTIVITY_TCL)] && $top eq "hc1_flash_path"} {
    source $::env(ACTIVITY_TCL)
} else {
    set_power_activity -global -activity 0.10 -duty 0.5
}
report_power
if {$::env(MODE) eq "detail"} {
    detailed_route -output_drc $work/drc.rpt -droute_end_iter 20
    write_def $work/routed.def
    write_db $work/routed.odb
    report_design_area
}

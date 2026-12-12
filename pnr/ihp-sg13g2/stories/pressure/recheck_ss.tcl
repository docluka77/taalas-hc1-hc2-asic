# Single-corner estimate on the original placed INT10 handshake ODB.
# SEGMENTS is a full-chip route, not a guide file.
set c $::env(CORNERS)
set v $::env(VIEWS)
foreach cell {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    read_liberty $c/${cell}_slow_1p08V_125C.lib
}
read_db $::env(PLACED)
create_clock -name core -period 20 [get_ports clk]
set inputs {}
foreach port [all_inputs] {
    if {[get_full_name $port] ne "clk"} {lappend inputs $port}
}
set_input_delay 0 -clock core $inputs
set_driving_cell -lib_cell sg13g2_buf_2 $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0 -clock core [all_outputs]
set_load 0.005 [all_outputs]
source $v/setRC.tcl
set_propagated_clock [all_clocks]
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
read_global_route_segments $::env(SEGMENTS)
puts SEGMENTS_LOADED
estimate_parasitics -global_routing
puts RC_ESTIMATED
report_checks -path_delay max -digits 5 -fields {slew capacitance fanout} > setup.rpt
report_checks -path_delay min -digits 5 -fields {slew capacitance fanout} > hold.rpt
report_worst_slack -max -digits 5
report_worst_slack -min -digits 5
puts SS_DONE

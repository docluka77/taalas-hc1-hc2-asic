# Run after detailed routing. Energy uses the nominated period and a
# VCD pin activity or a default activity assumption with routed loading.
set_thread_count 2
set work $::env(FLOW_DIR)
set platform $::env(PLATFORM)
read_liberty $platform/NangateOpenCellLibrary_typical.lib
read_db $work/routed.odb
create_clock -name core -period $::env(PERIOD) [get_ports clk]
set_propagated_clock [get_clocks core]
set inputs [get_ports {start_seq_i kv_valid_i kv_last_i q* k_byte* v_byte*}]
set_input_delay 0.1 -clock core $inputs
set_driving_cell -lib_cell BUF_X1 $inputs
set_output_delay 0.1 -clock core [all_outputs]
set_load 5 [all_outputs]
set_input_delay 0.1 -clock core [get_ports rst_n]
set_false_path -from [get_ports rst_n]
extract_parasitics -ext_model_file $platform/rcx_patterns.rules
write_spef $work/routed.spef
read_spef $work/routed.spef
report_design_area
report_checks -path_delay min_max -digits 4
report_worst_slack -digits 4
report_tns -digits 4
if {[info exists ::env(ACTIVITY_VCD)]} {
    read_vcd -scope hc1_flash_path $::env(ACTIVITY_VCD)
} else {
    set_power_activity -global -activity 0.10 -duty 0.5
}
report_power

set_host_options -max_cores 1
set_app_var target_library [list $::env(NORM_DB)]
set_app_var link_library [concat "*" $target_library]
set_svf norm.svf
define_design_lib WORK -path ./work
if {![analyze -format sverilog norm.sv]} {exit 1}
elaborate norm
current_design norm
if {![link]} {exit 1}
create_clock -period 20 -name core [get_ports clk]
set_input_delay 0 -clock core [remove_from_collection [all_inputs] [get_ports clk]]
set_output_delay 0 -clock core [all_outputs]
check_design > design.rpt
compile -map_effort medium
change_names -rules verilog -hierarchy
report_qor > qor.rpt
report_area > area.rpt
report_timing -max_paths 5 > max.rpt
report_timing -delay_type min -max_paths 5 > min.rpt
write -format verilog -hierarchy -output norm_mapped.v
write -format ddc -hierarchy -output norm.ddc
set_svf -off
puts DC_COMPLETE
exit

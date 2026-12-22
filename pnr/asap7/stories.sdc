# Single-clock Tier 1, units ps and fF. Preserve the reference IO budget.
create_clock -name clk -period 2500.0 [get_ports clk]
set_clock_uncertainty -setup 35.0 [get_clocks clk]
set_clock_uncertainty -hold 15.0 [get_clocks clk]
set_timing_derate -early 0.95
set_timing_derate -late 1.05
set data_inputs {}
foreach p [all_inputs] {
    if {[get_name $p] ne "clk"} {lappend data_inputs $p}
}
set_input_delay 250.0 -clock clk $data_inputs
set_output_delay 250.0 -clock clk [all_outputs]
set_driving_cell -lib_cell BUFx2_ASAP7_75t_R -pin Y $data_inputs
set_load 10.0 [all_outputs]
set_max_fanout 16 [current_design]

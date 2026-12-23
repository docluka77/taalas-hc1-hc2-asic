# Functional mode, ASAP7 RVT in ps/fF. Three unrelated external clocks.
# The latch-based RVT ICG passes CORE edges unchanged. It is not a divider.
# In the companion CDC review view retain inter-clock paths for inspection.
create_clock -name HOST -period 5000 [get_ports host_clk_i]
create_clock -name CORE -period 2500 [get_ports core_clk_i]
create_clock -name TCK -period 20000 [get_ports jtag_tck_i]
set_clock_uncertainty -setup 35 [all_clocks]
set_clock_uncertainty -hold 15 [all_clocks]
set_timing_derate -early 0.95
set_timing_derate -late 1.05

# Deliberate, exhaustive top-level partition. Keep reset release timed.
set soc_in(HOST) [get_ports {host_rst_n_i s_axi*_i}]
set soc_in(CORE) [get_ports {core_rst_n_i mbist_fault_*_i}]
set soc_in(TCK)  [get_ports {jtag_trst_n_i jtag_tms_i jtag_tdi_i}]
set soc_test [get_ports {dft_rst_bypass_i dft_scan_en_i}]
set soc_out(HOST) [get_ports {s_axi*_o irq_o}]
set soc_out(TCK)  [get_ports {jtag_tdo_o jtag_tdo_oe_o}]
set_case_analysis 0 $soc_test
foreach {domain n} {HOST 222 CORE 32 TCK 3} {
    if {[llength $soc_in($domain)] != $n} {error "Unexpected $domain input count"}
    set_input_delay -min 0 -clock $domain $soc_in($domain)
    set_input_delay -max 250 -clock $domain $soc_in($domain)
    set_driving_cell -lib_cell BUFx2_ASAP7_75t_R -pin Y $soc_in($domain)
}
# The TAP drives TDO on falling TCK and the external capture is rising.
foreach {domain n} {HOST 43 TCK 2} {
    if {[llength $soc_out($domain)] != $n} {error "Unexpected $domain output count"}
    set_output_delay -min -50 -clock $domain $soc_out($domain)
    set_output_delay -max 250 -clock $domain $soc_out($domain)
    set_load 10.0 $soc_out($domain)
}
if {[llength [all_inputs]] != 262 || [llength [all_outputs]] != 45 ||
    [llength $soc_test] != 2 || [llength [all_clocks]] != 3} {error "SoC interface changed"}
set_max_fanout 16 [current_design]
if {![info exists soc_cdc_review]} {set soc_cdc_review 0}
if {$soc_cdc_review ni {0 1}} {error "Invalid CDC review mode"}
if {!$soc_cdc_review} {
    set_clock_groups -asynchronous -group [get_clocks HOST] -group [get_clocks CORE] -group [get_clocks TCK]
}
puts "SOC_CONSTRAINTS clocks=3 inputs=262 outputs=45 static=2 cdc_review=$soc_cdc_review"

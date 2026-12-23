# Compare the proven, cycle-equivalent specialization with unmodified routed.v.
# Yosys merges the identical fanout registers for repeated signature bits.
# Ask Formality to identify equivalent registers automatically on both sides.
set_app_var verification_merge_duplicated_registers true
set top taalas_sram_mbist_ctrl
read_sverilog -r "$::env(MB600_BUILD)/candidate.sv"
set_top -parameter {NUM_BANKS=4,ADDR_W=12,DATA_W=16} r:/WORK/$top
read_verilog -i "$::env(POST_ROUTE)/routed.v"
read_verilog -i "$::env(ASAP7)/verilog/asap7_rvt_formality.v"
set_top i:/WORK/$top
match
set result [verify]
report_unmatched_points
report_black_boxes
puts "POST_FM_RESULT $top $result"
exit

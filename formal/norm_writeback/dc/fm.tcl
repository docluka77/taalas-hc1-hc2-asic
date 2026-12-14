set synopsys_auto_setup true
set_svf norm.svf
read_db -technology_library $::env(NORM_DB)
read_sverilog -r norm.sv
set_top r:/WORK/norm
read_verilog -i norm_mapped.v
set_top i:/WORK/norm
match
report_unmatched_points > unmatched.rpt
set passed [verify]
report_failing_points > failing.rpt
report_aborted_points > aborted.rpt
puts "FM_RESULT $passed"
exit

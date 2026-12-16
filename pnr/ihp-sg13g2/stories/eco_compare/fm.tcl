set kind $::env(CANDIDATE)
if {$kind ni {split bend}} {error "unknown physical candidate"}
read_verilog -r ref.v
set_top r:/WORK/cone
read_verilog -i $kind.v
set_top i:/WORK/cone
match
report_unmatched_points > $kind.unmatched.rpt
set passed [verify]
report_failing_points > $kind.failing.rpt
report_aborted_points > $kind.aborted.rpt
puts "FM_RESULT $passed"
exit

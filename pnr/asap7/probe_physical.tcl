if {[llength [info commands set_host_options]]} {set_host_options -max_cores 1}
puts "P1_START_OK [info nameofexecutable]"
foreach c {create_lib create_workspace read_lib read_liberty read_db read_lef read_ndm read_verilog read_sdc place_opt route_auto check_routes check_legality compile_fusion compile_ultra write_lib commit_workspace report_host_options} {
    puts "P1_SUPPORT $c [llength [info commands $c]]"
}
puts "P1_DONE"
exit

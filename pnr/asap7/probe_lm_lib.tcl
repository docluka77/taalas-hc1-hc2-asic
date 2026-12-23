if {[llength [info commands set_host_options]]} {set_host_options -max_cores 1}
set lib $::env(P1_INVBUF)
set lef $::env(ASAP7)/lef/asap7_tech_1x_201209.lef
puts "P1_WS [create_workspace -flow normal asap7]"
set lc [catch {read_lib $lib} result]
puts "P1_LIB status=$lc return=$result"
set tc [catch {read_lef -include tech $lef} result]
puts "P1_LEF status=$tc return=$result"
report_workspace
set nc [catch {sizeof_collection [get_lib_cells -quiet */*]} cells]
puts "P1_CELLS status=$nc count=$cells"
if {$lc || $tc || $nc || $cells != 37} {puts "P1_INCOMPLETE";exit 3}
puts "P1_COUNT_OK"
exit

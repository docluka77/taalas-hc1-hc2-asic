# Run inside a private build directory. Only generated DB files belong here.
# Set P1_INVBUF to the absolute path of the pinned SS INVBUF Liberty view.
set_host_options -max_cores 1
puts "P1_DC [get_app_var sh_product_version]"
foreach tool {read_lib write_lib read_db compile_ultra insert_dft set_scan_configuration} {
    puts "P1_CMD $tool [llength [info commands $tool]]"
}
set view $::env(P1_INVBUF)
# The public INVBUF file suffix (220122) differs from the Liberty group (211120).
if {[file exists inv_ss.db]} {puts "P1_ERROR stale_db"; exit 3}
set fd [open $view r]
set header [read $fd 16384]
close $fd
if {![regexp -line {^[ \t]*library[ \t]*\([ \t]*"?([a-zA-Z0-9_]+)"?[ \t]*\)} $header -> lib]} {
    puts "P1_ERROR no_library_group"
    exit 3
}
puts "P1_INTERNAL_NAME $lib"
if {$lib ne "asap7sc7p5t_INVBUF_RVT_SS_nldm_211120"} {exit 3}
if {[catch {read_lib $view} msg]} {puts "P1_READ_EXCEPTION $msg"}
set libs [get_libs -quiet $lib]
puts "P1_LIBRARY_COUNT [sizeof_collection $libs]"
if {[sizeof_collection $libs] == 1} {
    set count [sizeof_collection [get_lib_cells -quiet "$lib/*"]]
    puts "P1_CELL_COUNT $count"
    if {$count != 37} {exit 4}
    if {[catch {write_lib $lib -format db -output inv_ss.db} msg]} {puts "P1_WRITE_EXCEPTION $msg"}
}
puts "P1_DB [file exists inv_ss.db]"
if {[sizeof_collection $libs] != 1 || ![file exists inv_ss.db] || ![file size inv_ss.db]} {exit 2}
exit

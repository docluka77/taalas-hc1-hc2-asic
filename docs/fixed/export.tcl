set_thread_count 1
read_db [file normalize $::env(ARCH5B_ODB)]
set b [ord::get_db_block]
if {[$b getName] ne "arch5b_hc1_3b6b_cse" || ![design_is_routed -verbose]} { error "Unexpected layout" }
set die [$b getDieArea]
puts "TILE [$b getName] [$b getDbUnitsPerMicron] [$die xMin] [$die yMin] [$die xMax] [$die yMax]"
set f [open cells.tsv w]
foreach i [$b getInsts] {
  set r [$i getBBox]
  puts $f "[$i getName]\t[[$i getMaster] getName]\t[$r xMin]\t[$r yMin]\t[$r xMax]\t[$r yMax]"
}
close $f
write_def route.def
puts "READOUT_OK"

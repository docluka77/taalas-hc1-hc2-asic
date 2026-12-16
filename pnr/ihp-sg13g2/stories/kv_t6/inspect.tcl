set_thread_count 1
read_db [file join $::env(START) handshake.odb]
set b [ord::get_db_block]
puts "DBU [$b getDbUnitsPerMicron]"
set o [open rows.tsv w]
foreach row [$b getRows] {
 set box [$row getBBox]
 puts $o [join [list [$box xMin] [$box yMin] [$box xMax] [$box yMax] [$row getOrient] [$row getSpacing]] "\t"]
}
close $o
set o [open cells.tsv w]
foreach i [$b getInsts] {
 set bb [$i getBBox]
 puts $o [join [list [$i getName] [[$i getMaster] getName] [$bb xMin] [$bb yMin] [$bb xMax] [$bb yMax] [$i getOrient] [$i getPlacementStatus]] "\t"]
}
close $o
puts GEOMETRY_OK
exit

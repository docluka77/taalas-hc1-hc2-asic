read_db /input/route_global.odb
set b [ord::get_db_block]
set scale [$b getDbUnitsPerMicron]
set box [$b getDieArea]
puts "DIE [$b getName] $scale [$box xMax] [$box yMax]"
set grid [$b getGCellGrid]
if {$grid ne "NULL"} {
    puts "GRID_X [llength [$grid getGridX]] GRID_Y [llength [$grid getGridY]]"
}
set fp [open inst.tsv w]
foreach inst [$b getInsts] {
 set m [$inst getMaster]
 set bb [$inst getBBox]
 puts $fp "[$inst getName] [$m getName] [$bb xMin] [$bb yMin] [$bb xMax] [$bb yMax] [$m isBlock]"
}
close $fp
puts "DB_EXPORTED"

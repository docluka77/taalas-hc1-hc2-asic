# Resume from the saved global route database without redoing placement.
set_thread_count 2
set work $::env(FLOW_DIR)
set platform $::env(PLATFORM)
read_liberty $platform/NangateOpenCellLibrary_typical.lib
read_db $work/global.odb
set_routing_layers -signal metal2-metal8 -clock metal3-metal8
set block [ord::get_db_block]
foreach name {zero_ one_} {
    set net [$block findNet $name]
    if {$net eq "NULL"} {continue}
    if {[llength [$net getITerms]] || [llength [$net getBTerms]] || [llength [$net getSWires]]} {
        error "unbound constant net $name"
    }
    odb::dbNet_destroy $net
}
read_guides $work/route.guide
detailed_route -output_drc $work/drc.rpt -droute_end_iter 20
write_def $work/routed.def
write_db $work/routed.odb
report_design_area

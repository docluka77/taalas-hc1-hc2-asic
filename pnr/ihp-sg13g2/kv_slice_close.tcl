# Replay signal routing on the six-macro CTS checkpoint.
# KV_STAGE is global or detail. KV_WORK is a new run directory.
set work $::env(KV_WORK)
set views $::env(KV_VIEWS)
set stage $::env(KV_STAGE)
if {$stage ni {global detail}} { error "KV_STAGE must be global or detail" }
set_thread_count [expr {$stage eq "global" ? 2 : 3}]
foreach name {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    read_liberty $views/${name}_typ_1p20V_25C.lib
}
read_db $::env(KV_START_DB)
read_sdc $::env(KV_START_SDC)
source $views/setRC.tcl
# The slice has no top-metal PDN. The partition has its own routing budget.
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
set_propagated_clock [all_clocks]

if {$stage eq "global"} {
    set_global_routing_layer_adjustment Metal2-TopMetal2 0.0
    global_route -congestion_iterations 30 -guide_file $work/route.guide \
        -congestion_report_file $work/congestion.rpt -verbose
    estimate_parasitics -global_routing
    report_worst_slack -max -digits 4
    report_worst_slack -min -digits 4
    write_db $work/global.odb
    write_sdc $work/global.sdc
    exit
}

# The mapping may leave no-load placeholders. Never drop a connected net.
set block [ord::get_db_block]
foreach name {zero_ one_} {
    set net [$block findNet $name]
    if {$net eq "NULL"} { continue }
    if {[llength [$net getITerms]] || [llength [$net getBTerms]] || [llength [$net getSWires]]} {
        error "Unexpected connected constant placeholder $name"
    }
    odb::dbNet_destroy $net
}
read_guides $::env(KV_GUIDE)
detailed_route -output_drc $work/drc.rpt -droute_end_iter 40 -verbose 1
write_db $work/routed.odb
write_def $work/routed.def
if {![design_is_routed -verbose]} { error "The detailed route has unrouted nets" }
if {[file size $work/drc.rpt] != 0} { error "The detailed route has remaining DRC markers" }
puts "KV_DETAILED_ROUTE_CLEAN"

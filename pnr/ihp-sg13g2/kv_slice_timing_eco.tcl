# Repair setup and hold against a global-route estimate before detailed routing.
# The fast standard-cell view is -40 C and the fast SRAM view is -55 C.
set work $::env(KV_WORK)
set views $::env(KV_VIEWS)
set corners $::env(KV_CORNER_VIEWS)
set_thread_count 2
define_corners typical slow fast
foreach name {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    read_liberty -corner typical $views/${name}_typ_1p20V_25C.lib
    read_liberty -corner slow $corners/${name}_slow_1p08V_125C.lib
    set fast_temp [expr {$name eq "sg13g2_stdcell" ? "m40C" : "m55C"}]
    read_liberty -corner fast $corners/${name}_fast_1p32V_${fast_temp}.lib
}
read_db $::env(KV_START_DB)
read_sdc $::env(KV_START_SDC)
set_propagated_clock [all_clocks]
source $views/setRC.tcl
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
set_global_routing_layer_adjustment Metal2-TopMetal2 0.0
proc timing_snapshot {stage} {
    foreach corner {typical slow fast} {
        puts "KV_GUARDED $stage $corner"
        report_checks -corner $corner -path_delay min_max -digits 4
    }
}

global_route -congestion_iterations 30 -critical_nets_percentage 20 -verbose
estimate_parasitics -global_routing
timing_snapshot pre_eco
global_route -start_incremental
repair_timing -setup -setup_margin 1.50 -max_passes 5 -repair_tns 100
detailed_placement
global_route -end_incremental
estimate_parasitics -global_routing
timing_snapshot before_hold
write_db $work/pre_hold.odb
write_sdc $work/pre_hold.sdc

# The large delay gate is inexpensive at FF and disproportionately slow at SS.
# Restrict its use during hold repair and reserve setup at the actual route estimate.
set_dont_use sg13g2_dlygate4sd3_1
global_route -start_incremental
repair_timing -hold -setup_margin 1.25 -hold_margin 0.08 -max_buffer_percent 20
detailed_placement
check_placement
global_route -end_incremental
estimate_parasitics -global_routing
timing_snapshot routed
write_guides $work/route.guide
write_global_route_segments $work/route.segments
write_db $work/global.odb
write_sdc $work/global.sdc
write_verilog $work/global.v

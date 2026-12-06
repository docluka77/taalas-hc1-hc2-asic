# Reuse one extracted nominal routed SPEF for the characterized cell PVTs.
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
if {![design_is_routed -verbose]} { error "RC extraction requires a completed detailed route" }
define_process_corner -ext_model_index 0 rc_nominal
extract_parasitics -ext_model_file $views/IHP_rcx_patterns.rules
write_spef $work/routed.spef
set reads {}
set writes {}
foreach pin [get_pins -hierarchical *] {
    set name [get_full_name $pin]
    if {![regexp {u_(key|value)_bank} $name]} { continue }
    if {[regexp {/A_DOUT(\[|$)} $name]} { lappend reads $pin }
    if {[regexp {/A_(MEN|REN|WEN|ADDR|DIN|BM)(\[|$)} $name]} { lappend writes $pin }
}
if {[llength $reads] != 160 || ![llength $writes]} { error "Incomplete SRAM pin groups" }
foreach corner {typical slow fast} {
    read_spef -corner $corner $work/routed.spef
}
report_parasitic_annotation -report_unannotated
foreach corner {typical slow fast} {
    puts "KV_EXTRACTED corner=$corner"
    puts "KV_TIMING_READ corner=$corner"
    report_checks -corner $corner -through $reads -path_delay min_max -digits 4
    puts "KV_TIMING_WRITE corner=$corner"
    report_checks -corner $corner -to $writes -path_delay min_max -digits 4
    puts "KV_TIMING_ALL corner=$corner"
    report_checks -corner $corner -path_delay min_max -digits 4
}

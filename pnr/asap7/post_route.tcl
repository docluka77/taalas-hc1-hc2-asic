# Each call loads one corner into a new OpenROAD process.
set_thread_count 1
set pdk $::env(ASAP7)
set flow $::env(STORIES_FLOW)
set mode $::env(POST_MODE)
set step $::env(POST_STEP)
set inputs $::env(POST_INPUT)
set route $::env(POST_ROUTE)
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
if {$mode ni {stories mbist}} {error "Unsupported design"}
set smoke [expr {$mode eq "mbist"}]
set top [expr {$smoke ? "taalas_sram_mbist_ctrl" : "taalas_stories260k_top"}]
source "$flow/stories_corners.tcl"
read_db "$route/routed.odb"
set block [ord::get_db_block]
if {[$block getName] ne $top || ![design_is_routed -verbose]} {error "Unrouted or wrong top"}
puts "POST_BEGIN mode=$mode step=$step top=$top corner=$c"
if {$step eq "rcx"} {
    define_process_corner -ext_model_index 0 rc_nominal
    extract_parasitics -ext_model_file "$pdk/rcx_patterns.rules"
    write_spef routed.spef
} else {
    if {$smoke} {
        create_clock -name clk_i -period 600.0 [get_ports clk_i]
        set_clock_uncertainty -setup 35.0 [all_clocks]
        set_clock_uncertainty -hold 15.0 [all_clocks]
        set_timing_derate -early 0.95
        set_timing_derate -late 1.05
        set_input_delay 90.0 -clock clk_i [all_inputs -no_clocks]
        set_output_delay 90.0 -clock clk_i [all_outputs]
    } else {
        source "$flow/stories.sdc"
    }
    set_propagated_clock [all_clocks]
    read_spef -corner $c "$inputs/rcx/routed.spef"
    report_parasitic_annotation -report_unannotated > annotation.rpt
    if {$step eq "sta_$c"} {
        report_worst_slack -max -digits 4
        report_worst_slack -min -digits 4
        report_tns -digits 4
        foreach kind {max min} {
            report_checks -corner $c -path_delay $kind -group_count 10 -digits 4 > $kind.rpt
        }
        if {!$smoke} {
            source "$flow/ram_inputs.tcl"
            report_checks -corner $c -to [ram_inputs] -path_delay min -group_count 50 -digits 4 > ram_hold.rpt
        }
        write_sdf -corner $c routed.sdf
    } elseif {$step eq "power" && $c eq "tt"} {
        source "$flow/post_power.tcl"
    } else {
        error "Wrong step/corner"
    }
}
puts "POST_END mode=$mode step=$step top=$top corner=$c"

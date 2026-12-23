# One invocation per step. Inputs are mounted read-only. The driver verifies
# the stdout transcript, required artifacts and upstream hashes before reuse.
set_thread_count 1
set pdk $::env(ASAP7)
set flow $::env(STORIES_FLOW)
set mode $::env(STORIES_MODE)
set step $::env(STORIES_STAGE)
set in $::env(STORIES_INPUT)
if {$mode ni {stories mbist soc}} {error "Unknown design $mode"}
set smoke [expr {$mode eq "mbist"}]
set soc [expr {$mode eq "soc"}]
set top [dict get {mbist taalas_sram_mbist_ctrl stories taalas_stories260k_top soc taalas_stories260k_soc_top} $mode]
if {$soc && ([info exists ::env(SOC_CDC_REVIEW)] && $::env(SOC_CDC_REVIEW) ne "0")} {
    error "Use the functional SDC for implementation"
}
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
source "$flow/stories_corners.tcl"
set corners [dict create seed ss gpl ss cts ss grt ff sta_ss ss sta_tt tt sta_ff ff drt ss]
if {$c ne [dict get $corners $step]} {error "Wrong corner $c for $step"}
if {$step eq "seed"} {
    if {!$smoke} {error "No synthetic Stories input permitted"}
    read_lef "$pdk/lef/asap7_tech_1x_201209.lef"
    read_lef "$pdk/lef/asap7sc7p5t_28_R_1x_220121a.lef"
    read_verilog "$in/mapped.v"
    link_design $top
} else {
    set inputs [dict create gpl floorplan_pdn cts gpl grt placed_cts sta_ss grt sta_tt grt sta_ff grt drt grt]
    read_db "$in/[dict get $inputs $step].odb"
}
set block [ord::get_db_block]
if {[$block getName] ne $top} {error "Wrong checkpoint top [$block getName]"}
if {$smoke} {
    create_clock -name clk_i -period 600.0 [get_ports clk_i]
    set_clock_uncertainty -setup 35.0 [all_clocks]
    set_clock_uncertainty -hold 15.0 [all_clocks]
    set_timing_derate -early 0.95
    set_timing_derate -late 1.05
    set_input_delay 90.0 -clock clk_i [all_inputs -no_clocks]
    set_output_delay 90.0 -clock clk_i [all_outputs]
} elseif {$soc} {
    source "$flow/soc.sdc"
} else {
    source "$flow/stories.sdc"
}
source "$pdk/setRC.tcl"
if {[llength [all_clocks]] != ($soc ? 3 : 1)} {error "Clock count mismatch for $mode"}
set_dont_use {ICG* SDF* *xp33* *xp5* *xp67* *x1p*}
set_placement_padding -global -left 1 -right 1
if {$step ni {seed gpl cts}} {set_propagated_clock [all_clocks]}
if {$step ni {seed gpl}} {
    set_routing_layers -signal M2-M7 -clock M3-M7
    set_global_routing_layer_adjustment M2-M7 0.25
}
proc verify_macros {} {
    global smoke block soc
    if {$smoke} {return}
    set plan [open $::env(MACRO_PLAN) r]
    set found {}
    while {[gets $plan row] >= 0} {
        lassign [split $row "\t"] name master x y orientation
        set inst [$block findInst $name]
        if {$inst eq "NULL"} {
            set escaped [string map [list "\[" "\\\[" "\]" "\\\]"] $name]
            set inst [$block findInst $escaped]
        }
        if {$inst eq "NULL" || [dict exists $found $name]} {error "Missing or duplicate RAM $name"}
        dict set found $name $inst
        if {[[$inst getMaster] getName] ne $master || [$inst getLocation] ne [list $x $y] ||
            [$inst getOrient] ne $orientation || [$inst getPlacementStatus] ni {FIRM LOCKED}} {
            error "RAM drift: $name"
        }
        foreach supply {VDD VSS} {
            set terminal [$inst findITerm $supply]
            if {$terminal eq "NULL" || [[$terminal getNet] getName] ne $supply} {error "Unbound $name/$supply"}
        }
    }
    close $plan
    set n [expr {$soc ? 77 : 53}]
    if {[dict size $found] != $n} {error "Incomplete SRAM plan"}
    puts "STORIES_RAM_LOCK count=$n pg=[expr {2*$n}]"
}
proc ram_inputs {} {
    global block soc
    set inputs {}
    set counts [dict create]
    set f [open $::env(MACRO_PLAN) r]
    while {[gets $f row] >= 0} {
        lassign [split $row "\t"] name master
        set escaped [string map [list "\[" "\\\[" "\]" "\\\]"] $name]
        set cell [sta::find_instance $escaped]
        if {$cell eq "NULL"} {set cell [sta::find_instance $name]}
        if {$cell eq "NULL"} {error "STA instance missing: $name"}
        set targets 0
        foreach pin [get_pins -of_objects $cell] {
            set port [get_property $pin name]
            if {[get_property $pin direction] ne "input"} {continue}
            if {$port eq "clk"} {dict incr counts clocks; continue}
            if {![regexp {^(wd_in|addr_in)\[[0-9]+\]$|^(we_in|ce_in)$} $port]} {
                error "Unexpected RAM input $port"
            }
            dict incr counts [lindex [split $port "\["] 0]
            lappend inputs $pin
            incr targets
        }
        set expected [dict get {fakeram_2048x128 141 fakeram_512x128 139 fakeram7_2048x39 52 fakeram7_256x32 42} $master]
        if {$targets != $expected} {error "RAM endpoint count $name $targets"}
    }
    close $f
    set expect {clocks 53 wd_in 4236 addr_in 543 we_in 53 ce_in 53}
    if {$soc} {set expect {clocks 77 wd_in 5884 addr_in 799 we_in 77 ce_in 77}}
    foreach {key number} $expect {
        if {[dict get $counts $key] != $number} {error "Unexpected $key count: $counts"}
    }
    puts "STORIES_RAM_INPUTS data=[dict get $counts wd_in] address=[dict get $counts addr_in] controls=[expr {2*[dict get $counts we_in]}] excluded_clocks=[dict get $counts clocks]"
    return $inputs
}
proc save_checkpoint {stem} {
    global step
    global_connect
    verify_macros
    write_db $stem.odb
    if {![file size $stem.odb]} {error "Empty checkpoint"}
}
proc legalize {} {
    detailed_placement
    check_placement -verbose
}
proc run_grt {} {
    global_route -congestion_iterations 40 -verbose
    if {![grt::have_routes]} {error "GRT produced no routes"}
    estimate_parasitics -global_routing
}
puts "STORIES_BEGIN mode=$mode step=$step top=$top corner=$c"
if {!$smoke} {verify_macros}
switch -- $step {
    seed {
        initialize_floorplan -utilization 30 -aspect_ratio 1.0 -core_space 4.0 -site asap7sc7p5t
        source "$pdk/openRoad/make_tracks.tcl"
        tapcell -distance 25 -tapcell_master TAPCELL_ASAP7_75t_R -endcap_master TAPCELL_ASAP7_75t_R
        place_pins -hor_layers M4 -ver_layers M5
        source "$pdk/openRoad/pdn/global_connect.tcl"
        global_connect
        source "$pdk/openRoad/pdn/grid_strategy-M1-M2-M5-M6.tcl"
        pdngen
        save_checkpoint floorplan_pdn
    }
    gpl {
        global_placement -density 0.55 -pad_left 1 -pad_right 1
        save_checkpoint gpl
    }
    cts {
        legalize
        estimate_parasitics -placement
        repair_design -max_wire_length 120
        legalize
        clock_tree_synthesis -root_buf BUFx4_ASAP7_75t_R \
            -buf_list {BUFx2_ASAP7_75t_R BUFx3_ASAP7_75t_R BUFx4_ASAP7_75t_R BUFx6f_ASAP7_75t_R BUFx8_ASAP7_75t_R} \
            -sink_clustering_enable -sink_clustering_size 20 -sink_clustering_max_diameter 40
        set_propagated_clock [all_clocks]
        repair_clock_nets
        legalize
        estimate_parasitics -placement
        repair_timing -setup -setup_margin 20
        legalize
        estimate_parasitics -placement
        report_cts -out_file cts.rpt
        report_clock_skew -setup
        save_checkpoint placed_cts
    }
    grt {
        check_placement -verbose
        run_grt
        # Fast-corner hold repair uses actual first-pass global route lengths.
        repair_timing -hold -hold_margin 15
        legalize
        global_connect
        run_grt
        write_guides route.guide
        write_global_route_segments route.segments
        save_checkpoint grt
    }
    sta_ss - sta_tt - sta_ff {
        read_global_route_segments "$in/route.segments"
        if {![grt::have_routes]} {error "Could not restore routing segments"}
        estimate_parasitics -global_routing
        report_clock_skew -setup
        report_clock_skew -hold
        report_worst_slack -max -digits 3
        report_worst_slack -min -digits 3
        report_tns -digits 3
        foreach kind {max min} {
            report_checks -corner $c -path_delay $kind -group_count 10 -digits 3 > $kind.rpt
        }
        if {!$smoke} {
            set pins [ram_inputs]
            if {![llength $pins]} {error "No RAM data pins"}
            report_checks -corner $c -path_delay min -to $pins -group_count 50 -digits 3 > ram_hold.rpt
        }
        puts "STORIES_RC estimate_only=1 source=global_route_segments"
    }
    drt {
        check_placement -verbose
        read_guides "$in/route.guide"
        detailed_route -output_drc drc.rpt -output_guide_coverage coverage.csv -verbose 1
        set count [detailed_route_num_drvs]
        set complete [design_is_routed -verbose]
        puts "STORIES_DRT violations=$count routed=$complete"
        if {!$complete || $count != 0 || ![file isfile drc.rpt] || [file size drc.rpt] != 0} {
            write_db diagnostic.odb
            error "DRT incomplete or remaining router markers"
        }
        set fillers {DECAPx10_ASAP7_75t_R DECAPx6_ASAP7_75t_R DECAPx4_ASAP7_75t_R DECAPx2_ASAP7_75t_R DECAPx1_ASAP7_75t_R FILLER_ASAP7_75t_R FILLERxp5_ASAP7_75t_R}
        filler_placement $fillers
        global_connect
        check_placement -verbose
        if {![design_is_routed -verbose]} {error "Incomplete routing after fill"}
        write_verilog -remove_cells [concat $fillers TAPCELL_ASAP7_75t_R] routed.v
        save_checkpoint routed
    }
}
puts "STORIES_END mode=$mode step=$step top=$top corner=$c"

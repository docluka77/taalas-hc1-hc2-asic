# All changes start from the legal, default CTS database.
proc macro_slews {w tag expected} {
    set pins [get_pins -hierarchical *A_CLK]
    puts "MACRO_CLOCK_PINS [llength $pins]"
    if {[llength $pins] != $expected} {error "bad macro pin count"}
    # Force delay calculation before accessing the timing graph.
    report_checks -corner ss -path_delay min -digits 4 > $w/$tag.warm.rpt
    set f [open $w/$tag.slew.tsv w]
    puts $f "pin\tcorner\tedge\tbound\tslew_ns"
    foreach pin $pins {
        set vertices [$pin vertices]
        if {[llength $vertices]!=1} {error "ambiguous vertex"}
        set vertex [lindex $vertices 0]
        foreach c {ss tt ff} {
            set corner [sta::find_corner $c]
            foreach edge {rise fall} {
                foreach bound {min max} {
                    set value [sta::format_time [$vertex slew_corner $edge $corner $bound] 8]
                    puts $f "[get_full_name $pin]\t$c\t$edge\t$bound\t$value"
                }
            }
        }
    }
    close $f
}
set_propagated_clock [all_clocks]
switch -- $stage {
    local_clock {source [file join $::env(SCRIPTS) local_clock.tcl]}
    batch1 -
    batch2 -
    batch3 {source [file join $::env(SCRIPTS) batch_hold.tcl]}
    fix_hold {
        estimate_parasitics -placement
        repair_timing -hold -hold_margin 0.03 -allow_setup_violations \
            -max_buffer_percent 3 -max_passes 4 -verbose
        detailed_placement
        check_placement
        global_connect
        write_db $w/fix_hold.odb
    }
    route_global {
        check_placement
        set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
        global_route -congestion_iterations 30 -guide_file $w/route.guide \
            -congestion_report_file $w/congestion.rpt -verbose
        write_db $w/route_global.odb
    }
    route_detail {
        set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
        read_guides $w/route.guide
        detailed_route -output_drc $w/drc.rpt -droute_end_iter 40 -verbose 1
        write_db $w/route_detail.odb
        if {![design_is_routed -verbose] || [file size $w/drc.rpt]} {error "incomplete or dirty route"}
    }
    extracted {
        if {![design_is_routed -verbose] || [file size $w/drc.rpt]} {error "require clean detail"}
        define_process_corner -ext_model_index 0 rc_nominal
        extract_parasitics -ext_model_file $v/IHP_rcx_patterns.rules
        write_spef $w/routed.spef
        foreach c {ss tt ff} {read_spef -corner $c $w/routed.spef}
    }
}
if {$stage eq "route_global"} {
    estimate_parasitics -global_routing
} elseif {$stage ni {route_detail extracted}} {
    estimate_parasitics -placement
}
if {$stage ne "route_detail"} {
    macro_slews $w $stage $expected
    if {$stage ne "baseline_clock"} {timing $w $stage}
}

# One supply per run to release the sparse solver between VDD and VSS.
if {$bits != 10 || $stage ni {power_VDD power_VSS}} {error "expected INT10 supply run"}
set net [string range $stage 6 end]
foreach script {apply_activity power_reports grid_eval} {
    source [file join $::env(SCRIPTS) $script.tcl]
}
set_propagated_clock [all_clocks]
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
switch -- $::env(START) {
    route_detail {
        if {![design_is_routed -verbose] || [file size $w/drc.rpt]} {error "require clean detail"}
        read_spef -corner tt $w/routed.spef
        puts "STORIES_GRID_RC nominal_spef"
    }
    route_global {
        read_global_route_segments $w/route.segments
        estimate_parasitics -global_routing
        puts "STORIES_GRID_RC global_estimate"
    }
    default {error "unsupported power checkpoint"}
}
stories_activity $w/activity.tsv
stories_power $w/$stage tt $expected
stories_grid $w/grid $net

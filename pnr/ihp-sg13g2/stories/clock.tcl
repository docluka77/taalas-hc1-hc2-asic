# All changes start from the legal, default CTS database.
proc macro_slews {w tag expected} {
    set pins [get_pins -hierarchical *A_CLK]
    puts "MACRO_CLOCK_PINS [llength $pins]"
    if {[llength $pins] != $expected} {error "bad macro pin count"}
    # Force delay calculation before accessing the timing graph.
    report_checks -corner ss -path_delay min -digits 4 > $w/$tag.warm.rpt
    pin_slews $pins $w/$tag.slew.tsv
    set regs {}
    foreach pin [get_pins -hierarchical *CLK] {
        if {[string match */CLK [get_full_name $pin]]} {lappend regs $pin}
    }
    if {[llength $regs]+$expected != [llength [all_registers]]} {error "missing flop clocks"}
    puts "REGISTER_CLOCK_PINS [llength $regs]"
    pin_slews $regs $w/$tag.flops.tsv
}
proc pin_slews {pins path} {
    set f [open $path w]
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
if {$stage eq "handshake" && [file exists [file join $::env(SCRIPTS) fold_local.tcl]]} {
    source [file join $::env(SCRIPTS) fold_local.tcl]
    fold_local $w
    if {[file exists [file join $::env(SCRIPTS) flash_branch.tcl]]} {
        source [file join $::env(SCRIPTS) branch.tcl]
        source [file join $::env(SCRIPTS) flash_branch.tcl]
        set block [ord::get_db_block]
        distribute_flash $block
    }
}
switch -- $stage {
    local_clock {source [file join $::env(SCRIPTS) local_clock.tcl]}
    handshake -
    ports -
    balance -
    trim -
    input_hold {source [file join $::env(SCRIPTS) input_hold.tcl]}
    critical -
    shorten -
    fanout {source [file join $::env(SCRIPTS) fanout.tcl]}
    strengthen -
    drive {source [file join $::env(SCRIPTS) drive.tcl]}
    span {source [file join $::env(SCRIPTS) span.tcl]}
    spatial {source [file join $::env(SCRIPTS) spatial.tcl]}
    releaf {source [file join $::env(SCRIPTS) releaf.tcl]}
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
        if {$::env(START) eq "route_global"} {
            # Restore the actual routing segments. A guide alone does
            # not describe the layer lengths needed by parasitic estimation.
            read_global_route_segments $w/route.segments
            puts "STORIES_SEGMENTS_RELOADED"
        } else {
            set iterations 30
            if {$::env(START) in {trim balance ports handshake}} {
                # The first pass exhausted 30 iterations along a single
                # vertical channel. Reserve capacity around both competing
                # GCells on the fixed INT10 floorplan and allow more rip-up.
                set_global_routing_region_adjustment {5758 2759 5809 2816} -layer Metal4 -adjustment 0.60
                set iterations 60
            }
            set export_options {}
            set reserve [file join $::env(SCRIPTS) strict_m4.tcl]
            if {[file exists $reserve]} {source $reserve}
            global_route {*}$export_options -congestion_iterations $iterations -guide_file $w/route.guide \
                -congestion_report_iter_step 5 -congestion_report_file $w/congestion.rpt -verbose
            write_db $w/route_global.odb
            # Preserve the actual layer-by-layer segments before the memory
            # peak of multi-corner estimation. Guides alone omit this detail.
            write_global_route_segments $w/route.segments
            puts "STORIES_ROUTE_EXPORTED"
            exit
        }
    }
    route_detail {
        set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
        # OpenROAD may retain empty synthesis placeholders. Never remove
        # a connected net, even if it has a reserved name.
        set block [ord::get_db_block]
        foreach name {zero_ one_} {
            set net [$block findNet $name]
            if {$net eq "NULL"} {continue}
            if {![llength [$net getITerms]] && ![llength [$net getBTerms]] &&
                ![llength [$net getSWires]] && [$net getWire] eq "NULL"} {
                odb::dbNet_destroy $net
            }
        }
        read_guides $w/route.guide
        detailed_route -output_drc $w/drc.rpt -drc_report_iter_step 1 -droute_end_iter 40 -verbose 1
        write_db $w/route_detail.odb
        if {![design_is_routed -verbose] || [file size $w/drc.rpt]} {error "incomplete or dirty route"}
    }
    extracted {
        if {![design_is_routed -verbose] || [file size $w/drc.rpt]} {error "require clean detail"}
        define_process_corner -ext_model_index 0 rc_nominal
        extract_parasitics -ext_model_file $v/IHP_rcx_patterns.rules
        write_spef $w/routed.spef
        foreach c {ss tt ff} {read_spef -corner $c $w/routed.spef}
        report_parasitic_annotation -report_unannotated > $w/extracted.annotation.rpt
        set fd [open $w/extracted.annotation.rpt r]
        set lines [string trim [read $fd]]
        close $fd
        if {$lines ne "Found 0 unannotated drivers.\nFound 0 partially unannotated drivers."} {
            error "incomplete SPEF coverage"
        }
    }
}
if {$stage eq "route_global"} {
    estimate_parasitics -global_routing
    puts "STORIES_ROUTED_RC"
} elseif {$stage ni {route_detail extracted}} {
    estimate_parasitics -placement
}
if {$stage ne "route_detail"} {
    set groups [file join $::env(SCRIPTS) groups.tcl]

    if {$stage in {spatial drive batch1 batch2 batch3 handshake route_global extracted}} {
        set host {}
        foreach x $inputs {if {[string match cfg_* [get_full_name $x]]} {lappend host $x}}
        if {[llength $host]<148} {error "missing configuration pins"}
        foreach c {ss tt ff} {
            foreach sense {min max} {
                report_checks -from $host -path_delay $sense -corner $c -digits 5 -no_line_splits \
                    > $w/$stage.$c.cfg.$sense.rpt
            }
        }
    }
    macro_slews $w $stage $expected
    if {$stage ne "baseline_clock"} {timing $w $stage}
    if {$stage in {balance trim ports handshake input_hold route_global extracted}} {
        foreach c {ss tt ff} {
            report_checks -from $inputs -corner $c -path_delay max -digits 5 > $w/$stage.$c.inputs.rpt
        }
    }
    if {$stage in {handshake route_global extracted}} {
        # Capture every short endpoint while the routed parasitics are
        # resident. Reloading a guide file alone loses those delays.
        foreach c {ss tt ff} {
            report_checks -corner $c -path_delay min -group_count 100000 -endpoint_count 1 \
                -slack_max 0.025 -digits 5 -no_line_splits -format full \
                > $w/$stage.$c.targets.rpt
            # Save one worst path per failing setup pin, including paths
            # outside the named arithmetic cones. Check against global WNS.
            report_checks -corner $c -path_delay max -group_count 100000 -endpoint_count 1 \
                -slack_max 0.0 -digits 5 -no_line_splits -format full \
                > $w/$stage.$c.setup.rpt
            foreach sense {min max} {
                report_checks -corner $c -path_delay $sense -format full_clock_expanded \
                    -digits 5 -fields {slew capacitance fanout} > $w/$stage.$c.$sense.expanded.rpt
            }
        }
    }
}

# Capture WNS, short endpoints and clock edges before optional group queries.
if {$stage ne "route_detail" && [file exists $groups]} {source $groups}

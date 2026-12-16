proc timing {w label} {
    foreach corner {ss tt ff} {
        foreach sense {max min} {
            report_checks -corner $corner -path_delay $sense -group_count 10 -digits 4 \
                -fields {slew capacitance fanout} > $w/$label.$corner.$sense.rpt
        }
    }
}
switch -- $stage {
    pdn {
        add_global_connection -net VDD -pin_pattern {^(VDD!?|VDDARRAY!)$} -power
        add_global_connection -net VSS -pin_pattern {^VSS!?$} -ground
        global_connect
        set_voltage_domain -name CORE -power VDD -ground VSS
        define_pdn_grid -name core -voltage_domains CORE -pins {TopMetal1 TopMetal2}
        add_pdn_ring -grid core -layers {TopMetal1 TopMetal2} -widths 5 -spacings 2 -core_offsets 4.5
        add_pdn_stripe -grid core -layer Metal1 -width 0.44 -pitch 7.56 -followpins -extend_to_core_ring
        add_pdn_stripe -grid core -layer TopMetal1 -width 2.2 -pitch 75.6 -offset 13.6 -extend_to_core_ring
        add_pdn_stripe -grid core -layer TopMetal2 -width 2.2 -pitch 25.2 -offset 13.6 -extend_to_core_ring
        add_pdn_connect -grid core -layers {Metal1 TopMetal1}
        add_pdn_connect -grid core -layers {TopMetal1 TopMetal2}
        define_pdn_grid -name ram -macro -grid_over_boundary -cells $srams -halo {2 2}
        add_pdn_connect -grid ram -layers {Metal4 TopMetal2}
        cut_rows -halo_width_x 5 -halo_width_y 5
        pdngen -failed_via_report $w/failed_vias.rpt
        set count 0
        foreach inst [[ord::get_db_block] getInsts] {
            if {![[$inst getMaster] isBlock]} {continue}
            foreach term [$inst getITerms] {
                set pin [[$term getMTerm] getName]
                if {$pin ni {VDD! VDDARRAY! VSS!}} {continue}
                set target [expr {$pin eq "VSS!" ? "VSS" : "VDD"}]
                if {[[$term getNet] getName] ne $target} {error "Bad power pin [$inst getName] $pin"}
                incr count
            }
        }
        if {$count!=3*$expected} {error "Unexpected power pin count $count"}
        puts "STORIES_POWER_TERMS $count"

        foreach net {VDD VSS} {
            set report $w/$net.errors
            check_power_grid -net $net -floorplanning -error_file $report
            if {[file exists $report] && [file size $report]} {error "Disconnected $net"}
        }
        if {[file exists $w/failed_vias.rpt] && [file size $w/failed_vias.rpt]} {error "Review PDN via failures"}
        write_db $w/pdn.odb
    }
    place {
        global_placement -density 0.43 -bin_grid_count 256 -initial_place_max_iter 12 \
            -initial_place_max_fanout 200 -overflow 0.12
        write_db $w/gpl.odb
    }
    legal_db -
    legal {
        detailed_placement
        check_placement
        global_connect
        write_db $w/legal.odb
        if {![string match *_db $stage]} {
            estimate_parasitics -placement
            timing $w legal
        }
    }
    audit_legal {
        check_placement
        estimate_parasitics -placement
        timing $w audit_legal
    }
    spread_db -
    spread {
        global_placement -incremental -density 0.52 -bin_grid_count 256 \
            -init_density_penalty 0.001 -reference_hpwl 5000000000 -overflow 0.08
        write_db $w/spread.odb
        detailed_placement
        check_placement
        global_connect
        write_db $w/repair.odb
        if {![string match *_db $stage]} {
            estimate_parasitics -placement
            timing $w repair
        }
    }
    repair {
        estimate_parasitics -placement
        set_max_fanout 24 [current_design]
        set length 350
        if {[info exists ::env(MAX_WIRE_UM)]} {set length $::env(MAX_WIRE_UM)}
        if {![string is double -strict $length] || $length <= 0} {error "Invalid MAX_WIRE_UM"}
        puts "STORIES_MAX_WIRE_UM $length"
        repair_design -slew_margin 5 -cap_margin 5 -max_wire_length $length
        write_db $w/repair_prelegal.odb
    }
    legal_repair {
        detailed_placement
        check_placement
        global_connect
        write_db $w/repair.odb
        if {![string match *_db $stage]} {
            estimate_parasitics -placement
            timing $w repair
        }
    }
    hold {
        set db [ord::get_db]
        set block [ord::get_db_block]
        set master [$db findMaster sg13g2_dlygate4sd3_1]
        if {$master eq "NULL"} {error "Missing SRAM delay cell"}
        set f [open $w/hold_targets.txt r]
        set count 0
        while {[gets $f name] >= 0} {
            set inst [$block findInst $name]
            if {$inst eq "NULL" || [[$inst getMaster] getName] ne "sg13g2_buf_1"} {
                error "Unexpected hold target $name"
            }
            $inst swapMaster $master
            if {[[$inst getMaster] getName] ne "sg13g2_dlygate4sd3_1"} {
                error "Failed to restore $name"
            }
            puts "STORIES_RESTORE_DELAY $name"
            incr count
        }
        close $f
        if {!$count} {error "Empty hold target list"}
        detailed_placement
        check_placement
        global_connect
        write_db $w/hold.odb
    }
    hold_sta {
        check_placement
        estimate_parasitics -placement
        timing $w hold
    }
    cts_db -
    cts -
    cts_cluster {
        set options {}
        if {$stage eq "cts_cluster"} {lappend options -sink_clustering_enable}
        estimate_parasitics -placement
        clock_tree_synthesis -buf_list {sg13g2_buf_4 sg13g2_buf_8 sg13g2_buf_16} \
            -root_buf sg13g2_buf_16 -obstruction_aware {*}$options
        report_cts
        write_db $w/cts_prelegal.odb
        set_propagated_clock [all_clocks]
        detailed_placement
        check_placement
        global_connect
        write_db $w/cts.odb
        if {![string match *_db $stage]} {
            estimate_parasitics -placement
            timing $w cts
        }
    }
    internal {
        set_propagated_clock [all_clocks]
        estimate_parasitics -placement
        set regs [all_registers]
        puts "STORIES_INTERNAL_REGISTERS [llength $regs]"
        foreach corner {ss tt ff} {
            foreach sense {max min} {
                report_checks -format full_clock_expanded -from $regs -to $regs -corner $corner -path_delay $sense \
                    -group_count 10 -digits 4 -fields {slew capacitance fanout} \
                    > $w/internal.$corner.$sense.rpt
            }
        }
    }
    power_VDD -
    power_VSS {source [file join $::env(SCRIPTS) power_stage.tcl]}
    audit_power -
    audit_cts {
        check_placement
        source [file join $::env(SCRIPTS) dump.tcl]
        foreach net {VDD VSS} {
            set report $w/$::env(START).$net.errors
            check_power_grid -net $net -error_file $report
            if {[file exists $report] && [file size $report]} {error "Disconnected $net"}
        }
    }
    balance -
    trim -
    input_hold -
    handshake -
    ports -
    strengthen -
    critical -
    shorten -
    fanout -
    drive -
    span -
    spatial -
    releaf -
    batch1 -
    batch2 -
    batch3 -
    clock_sta -
    fix_hold -
    route_global -
    route_detail -
    extracted -
    baseline_clock -
    local_clock {source [file join $::env(SCRIPTS) clock.tcl]}
    pins {source [file join $::env(SCRIPTS) dump.tcl]}
    default {error "Unknown stage $stage"}
}

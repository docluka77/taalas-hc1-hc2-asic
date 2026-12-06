# Physical continuation of the tagged eight-layer middle partition.
set work $::env(KV_WORK)
set views $::env(KV_VIEWS)
set stage $::env(KV_STAGE)
set_thread_count $::env(KV_THREADS)
foreach name {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    read_liberty $views/${name}_typ_1p20V_25C.lib
}
read_db $::env(KV_START_DB)
source $views/setRC.tcl
set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
if {$stage in {place global_place}} {
    create_clock -name core -period 20.0 [get_ports clk]
    set inputs {}
    foreach port [all_inputs] {
        if {[get_full_name $port] ni {clk rst_n}} { lappend inputs $port }
    }
    set_input_delay -max 2.0 -clock core $inputs
    set_input_delay -min 0.0 -clock core $inputs
    set_driving_cell -lib_cell sg13g2_buf_2 $inputs
    set_output_delay -max 2.0 -clock core [all_outputs]
    set_output_delay -min 0.0 -clock core [all_outputs]
    set_load 0.005 [all_outputs]
    set_false_path -from [get_ports rst_n]
    set_case_analysis 1 [get_ports rst_n]
} else {
    read_sdc $::env(KV_START_SDC)
}

proc save_legal_placement {work} {
    detailed_placement
    check_placement
    write_db $work/place.odb
    write_sdc $work/place.sdc
    puts "KV_PARTITION_LEGAL"
}

switch -- $stage {
    place -
    global_place {
        global_placement -skip_io -density 0.33 -bin_grid_count 256 \
            -initial_place_max_iter 12 -initial_place_max_fanout 200 -overflow 0.12 \
            -init_density_penalty 0.001 -reference_hpwl 5000000000 -max_phi_coef 1.08
        if {$stage eq "global_place"} {
            write_db $work/global_place.odb
            write_sdc $work/global_place.sdc
            puts "KV_PARTITION_GLOBAL_PLACE_READY"
        } else {
            save_legal_placement $work
        }
    }
    legalize {
        save_legal_placement $work
    }
    cts {
        clock_tree_synthesis -buf_list {sg13g2_buf_4 sg13g2_buf_8 sg13g2_buf_16} \
            -root_buf sg13g2_buf_16 -obstruction_aware -sink_clustering_enable
        global_connect
        set_propagated_clock [all_clocks]
        report_cts
        # Keep the clock tree if the large detailed placement needs a fresh process.
        write_db $work/cts_pre_legal.odb
        write_sdc $work/cts_pre_legal.sdc
        exec gzip -1 -- $work/cts_pre_legal.odb
        detailed_placement
        check_placement
        write_db $work/cts.odb
        write_sdc $work/cts.sdc
        puts "KV_PARTITION_CTS_LEGAL"
    }
    global {
        set_propagated_clock [all_clocks]
        set_global_routing_layer_adjustment Metal2-Metal5 0.05
        global_route -congestion_iterations 30 -allow_congestion -verbose \
            -guide_file $work/route.guide -congestion_report_file $work/congestion.rpt
        write_db $work/global.odb
        estimate_parasitics -global_routing
        report_worst_slack -max -digits 4
        report_worst_slack -min -digits 4
    }
    detail {
        read_guides $::env(KV_GUIDE)
        detailed_route -output_drc $work/drc.rpt -droute_end_iter 40 -verbose 1
        write_db $work/detail.odb
        if {![design_is_routed -verbose] || [file size $work/drc.rpt] != 0} {
            error "Partition signal routing is incomplete"
        }
        puts "KV_PARTITION_DETAIL_CLEAN"
    }
    ir {
        set_propagated_clock [all_clocks]
        estimate_parasitics -placement
        set_power_activity -input -activity 0.10 -duty 0.50
        set period [get_property [get_clocks core] period]
        # Optional sensitivity run for tools that overestimate activity through XOR cones.
        if {[info exists ::env(KV_IR_ACTIVITY_CAP)]} {
            set cap $::env(KV_IR_ACTIVITY_CAP)
            set frequency [expr {1.0 / [sta::time_ui_sta $period]}]
            set overrides [dict create]
            set count 0
            set max_density 0.0
            # Read all densities before making any annotation invalidates the analysis.
            foreach pin [get_pins -hierarchical -filter {direction == output} *] {
                lassign [get_property $pin activity] density duty origin
                if {$origin ne "propagated" || $density <= $cap * $frequency} { continue }
                dict lappend overrides $duty $pin
                incr count
                set max_density [expr {max($max_density, $density)}]
            }
            dict for {duty pins} $overrides {
                set_power_activity -pins $pins -activity $cap -duty $duty
            }
            puts "KV_PARTITION_IR_CAPPED outputs=$count max_uncapped_per_cycle=[expr {$max_density / $frequency}] cap_per_cycle=$cap"
        }
        set_pdnsim_source_settings -bump_dx 400 -bump_dy 400 -bump_size 40 -bump_interval 1
        puts "KV_PARTITION_IR_VECTORLESS period_ns=$period input_transitions_per_cycle=0.10 bump_grid_um=400 bump_size_um=40"
        set supplies {VDD 1.20 VSS 0.0}
        if {[info exists ::env(KV_IR_NET)]} {
            set net $::env(KV_IR_NET)
            set supplies [list $net [dict get $supplies $net]]
        }
        foreach {net voltage} $supplies {
            set_pdnsim_net_voltage -net $net -voltage $voltage
            analyze_power_grid -net $net -source_type BUMPS -enable_em -error_file $work/${net}_errors.rpt
        }
        puts "KV_PARTITION_IR_COMPLETE"
    }
    default { error "Unsupported partition stage $stage" }
}

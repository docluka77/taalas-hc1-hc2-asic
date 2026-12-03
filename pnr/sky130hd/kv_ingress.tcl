# Signal placement/CTS/global route for the 1,024-row HC1 SRAM22 ingress
# timing harness. Use SRAM22 and SKY130HD views from the same TT corner.
proc kv_report {label} {
    puts "KV_PHYSICAL_STAGE $label"
    report_design_area
    report_checks -from $::kv_macro_outputs \
        -to [all_registers -data_pins] -path_delay max -digits 4
    report_checks -from $::kv_macro_outputs \
        -to [all_registers -data_pins] -path_delay min -digits 4
    report_checks -to $::kv_macro_inputs \
        -path_delay min_max -digits 4
    report_worst_slack -max -digits 4
    report_worst_slack -min -digits 4
}

set_thread_count 2
set work [file normalize $::env(KV_WORK)]
set views [file normalize $::env(KV_VIEWS)]
set period $::env(KV_PERIOD_NS)
read_lef $views/sky130_fd_sc_hd.tlef
read_lef $views/sky130_fd_sc_hd_merged.lef
read_liberty $views/sky130_fd_sc_hd__tt_025C_1v80.lib
foreach name {sram22_1024x64m4w8 sram22_1024x8m8w1} {
    read_lef $views/$name.lef
    read_liberty $views/${name}_tt_025C_1v80.lib
}
if {[info exists ::env(KV_CAPTURE_PINS)] && [file exists $work/global.odb]} {
    # Rebuild route segments on the same placed database for extraction.
    # Reading a guide file alone lacks the segments used for estimation.
    read_db $work/global.odb
    if {[info exists ::env(KV_SDC)]} {
        source $::env(KV_SDC)
    } else {
        source $work/global.sdc
    }
    source $views/setRC.tcl
    set_routing_layers -signal met1-met5 -clock met2-met5
    set_global_routing_layer_adjustment met1-met5 0.2
    global_route -guide_file $work/replay.guide -congestion_iterations 80 -allow_congestion -verbose
    estimate_parasitics -global_routing
    report_checks -path_delay min_max -digits 4
    report_worst_slack -max -digits 4
    report_worst_slack -min -digits 4

    # Concrete FF pins survive placement, whereas aliased net names do not.
    source $::env(KV_CAPTURE_PINS)
    set pin_db [dict create]
    set launches [dict create key {} value {}]
    set mac_inputs {}
    foreach pin [get_pins -hierarchical *] {
        set name [get_full_name $pin]
        dict set pin_db $name $pin
        if {[regexp {u_(key|value)_bank.*/dout(\[|$)} $name match bank]} {
            dict lappend launches $bank $pin
        }
        if {[regexp {u_(key|value)_bank.*/(ce|we|wmask|addr|din)(\[|$)} $name]} {
            lappend mac_inputs $pin
        }
    }
    proc kv_pins {names} {
        set pins {}
        foreach name $names {
            if {![dict exists $::pin_db $name]} { error "Could not restore capture pin $name" }
            lappend pins [dict get $::pin_db $name]
        }
        return $pins
    }
    proc kv_leg {name through sinks} {
        foreach mode {max min} {
            puts "=== $name $mode ==="
            report_checks -through $through -to $sinks -path_delay $mode -digits 4
        }
    }
    foreach mode {max min} {
        puts "=== macro_input $mode ==="
        report_checks -to $mac_inputs -path_delay $mode -digits 4
    }
    if {[info exists kv_ecc_key]} {
        foreach bank {key value} {
            kv_leg ${bank}_to_ecc_key [dict get $launches $bank] [kv_pins $kv_ecc_key]
            kv_leg ${bank}_to_ecc_value [dict get $launches $bank] [kv_pins $kv_ecc_value]
        }
        kv_leg ecc_key_to_score [kv_pins $kv_ecc_key_q] [kv_pins $kv_score]
        kv_leg ecc_value_to_value [kv_pins $kv_ecc_value_q] [kv_pins $kv_value]
    } else {
        foreach bank {key value} {
            kv_leg ${bank}_to_score [dict get $launches $bank] [kv_pins $kv_score]
            kv_leg ${bank}_to_value [dict get $launches $bank] [kv_pins $kv_value]
        }
    }
    exit
}
read_verilog $::env(KV_NETLIST)
link_design $::env(KV_TOP)

set kv_macro_outputs {}
set kv_macro_inputs {}
foreach pin [get_pins -hierarchical *] {
    set pin_name [get_full_name $pin]
    if {![regexp {u_(key|value)_bank.*\/(dout|addr|din|ce|we)} $pin_name match bank function]} { continue }
    if {$function eq "dout"} {
        lappend kv_macro_outputs $pin
    } else {
        lappend kv_macro_inputs $pin
    }
}
if {[llength $kv_macro_outputs] != 144 || [llength $kv_macro_inputs] < 144} {
    error "Could not identify all SRAM22 timing pins"
}

# Each column holds one logical bank. The channel between the K and V
# columns is reserved for ECC and Flash logic. Reserve space outside the
# macro outlines for I/O and CTS.
set db [ord::get_db_block]
set dbu [$db getDbUnitsPerMicron]
set banks [dict create]
foreach inst [$db getInsts] {
    set master [$inst getMaster]
    if {![string match sram22_1024x* [$master getName]]} { continue }
    set inst_name [$inst getName]
    if {![regexp {u_(key|value)_bank} $inst_name match bank]} {
        error "Unknown SRAM bank instance $inst_name"
    }
    set width [expr {double([$master getWidth]) / $dbu}]
    set height [expr {double([$master getHeight]) / $dbu}]
    dict lappend banks $bank [list $inst_name $width $height]
}
foreach bank {key value} {
    if {![dict exists $banks $bank] || [llength [dict get $banks $bank]] != 2} {
        error "Expected the two SRAM22 width slices for bank $bank"
    }
}
set margin 75
set vertical_channel 90
set horizontal_channel 380
set width [expr {2*$margin + $horizontal_channel + 2*716}]
set height [expr {2*$margin + $vertical_channel + 777 + 453}]
initialize_floorplan -site unithd -die_area [list 0 0 $width $height] \
    -core_area [list 20 20 [expr {$width-20}] [expr {$height-20}]]
source $views/make_tracks.tcl
source $views/setRC.tcl
set x $margin
foreach bank {key value} {
    set y $margin
    set widest 0
    foreach macro [lsort -decreasing -real -index 1 [dict get $banks $bank]] {
        lassign $macro name w h
        place_macro -macro_name $name -location [list $x $y] -orientation R0
        puts "KV_MACRO $bank $name $x $y $w $h"
        set y [expr {$y+$h+$vertical_channel}]
        set widest [expr {max($widest,$w)}]
    }
    set x [expr {$x+$widest+$horizontal_channel}]
}
write_db $work/floorplan.odb

create_clock -name core -period $period [get_ports clk]
set inputs {}
foreach inp [all_inputs] {
    if {[get_full_name $inp] ne "clk"} { lappend inputs $inp }
}
set_driving_cell -lib_cell sky130_fd_sc_hd__buf_2 $inputs
set_input_delay -clock core -max 0.0 $inputs
set_input_delay -clock core -min 0.0 $inputs
set_output_delay -clock core -max 0.0 [all_outputs]
set_output_delay -clock core -min 0.0 [all_outputs]
set_load 0.005 [all_outputs]
set_false_path -from [get_ports rst_n]
set_case_analysis 1 [get_ports rst_n]
report_clock_properties [get_clocks core]

# Connect the LEF power pins to logical supply nets. This experiment stops
# at signal global routing and uses estimated interconnect parasitics.
add_global_connection -net VDD -pin_pattern {^(VPWR|VPB|vdd|VDD)$} -power
add_global_connection -net VSS -pin_pattern {^(VGND|VNB|vss|VSS)$} -ground
global_connect
repair_tie_fanout sky130_fd_sc_hd__conb_1/HI
repair_tie_fanout sky130_fd_sc_hd__conb_1/LO
set_routing_layers -signal met1-met5 -clock met2-met5
set_global_routing_layer_adjustment met1-met5 0.2
place_pins -hor_layers met3 -ver_layers met2
global_placement -density 0.42 -timing_driven
estimate_parasitics -placement
repair_design -slew_margin 10 -cap_margin 10 -max_wire_length 150
estimate_parasitics -placement
kv_report placement
detailed_placement
check_placement

clock_tree_synthesis -buf_list {sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8} \
    -root_buf sky130_fd_sc_hd__clkbuf_8 -obstruction_aware
detailed_placement
check_placement
set_propagated_clock [get_clocks core]
estimate_parasitics -placement
repair_timing -setup -max_passes 2 -repair_tns 25
repair_timing -hold -hold_margin 0.03 -max_buffer_percent 10
detailed_placement
check_placement
write_db $work/cts.odb

global_route -guide_file $work/route.guide -congestion_report_file $work/congestion.rpt \
    -congestion_iterations 80 -allow_congestion -verbose
estimate_parasitics -global_routing
kv_report global_route
write_sdc $work/global.sdc
write_def $work/global.def
write_db $work/global.odb

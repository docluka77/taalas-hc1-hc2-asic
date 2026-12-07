# Stories260K four-row physical prototype. All lengths in micrometres.
set bits $::env(BITS)
if {$bits ni {8 10}} {error "BITS must be 8 or 10"}
set stage $::env(STAGE)
set v $::env(VIEWS)
set c $::env(CORNERS)
set m $::env(MAP)
set w $::env(OUT)
set_thread_count $::env(THREADS)
set srams {RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist}
set expected [expr {78+4*$bits}]
define_corners ss tt ff
foreach cell [linsert $srams 0 sg13g2_stdcell] {
    set ft [expr {$cell eq "sg13g2_stdcell" ? "m40C" : "m55C"}]
    read_liberty -corner ss $c/${cell}_slow_1p08V_125C.lib
    read_liberty -corner tt $v/${cell}_typ_1p20V_25C.lib
    read_liberty -corner ff $c/${cell}_fast_1p32V_${ft}.lib
}
if {$stage eq "floor"} {
    read_lef $v/sg13g2_tech.lef
    foreach cell [linsert $srams 0 sg13g2_stdcell] {read_lef $v/$cell.lef}
    read_verilog $m/boundary.v
    read_verilog $m/isolated.v
    link_design taalas_stories260k_top
    initialize_floorplan -die_area {0 0 9000 9000} -core_area {100 100 8900 8900} -site CoreSite
    source $v/make_tracks.tcl
    set block [ord::get_db_block]
    set groups {}
    foreach inst [$block getInsts] {
        if {![[$inst getMaster] isBlock]} {continue}
        set name [$inst getName]
        set family [lindex [split $name .] 0]
        regsub -all {[^a-z0-9_]} $family {} family
        dict lappend groups $family $name
    }
    set y0 [expr {double([[$block getCoreArea] yMin])/[$block getDbUnitsPerMicron]+6.85}]
    set placed 0
    proc put {name x row} {
        global y0 placed
        # Align the short SRAM Metal4 supply landings to TopMetal2.
        set y [expr {$y0+25.2*round((230+970*$row-$y0)/25.2)}]
        set orient [expr {$row==8 || $row%2 ? "R0" : "R180"}]
        place_macro -macro_name $name -location [list $x $y] -orientation $orient
        incr placed
    }
    # Each pair faces a shared channel. Keep each 16-bank KV group together.
    for {set g 0} {$g<4} {incr g} {
        set banks [lsort -dictionary [dict get $groups kv_group$g]]
        if {[llength $banks]!=16} {error "Bad KV group"}
        set i 0
        foreach name $banks {
            put $name [expr {240+540*(8*($g%2)+$i%8)}] [expr {2*($g/2)+$i/8}]
            incr i
        }
        set banks [lsort -dictionary [dict get $groups rows$g]]
        if {[llength $banks]!=$bits} {error "Bad MAC group"}
        set i 0
        foreach name $banks {
            put $name [expr {240+540*(8*($g%2)+$i%5)}] [expr {4+2*($g/2)+$i/5}]
            incr i
        }
    }
    set i 0
    foreach family {gamma phases scales sigmoid} {
        foreach name [lsort -dictionary [dict get $groups $family]] {
            put $name [expr {240+540*(5+8*($i%2)+($i/2)%2)}] [expr {4+$i/4}]
            incr i
        }
    }
    set i 0
    foreach name [lsort -dictionary [dict get $groups embeddings]] {
        put $name [expr {450+2170*$i}] 8
        incr i
    }
    if {$placed!=$expected || $i!=4} {error "Unexpected macro count $placed"}
    puts "STORIES_MACROS $placed"
    set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
    place_pins -hor_layers Metal3 -ver_layers Metal2
    write_db $w/floor.odb
} else {
    read_db $w/$::env(START).odb
}
create_clock -name core -period 20 [get_ports clk]
set inputs {}
foreach port [all_inputs] {
    if {[get_full_name $port] ne "clk"} {lappend inputs $port}
}
set_input_delay 0 -clock core $inputs
set_driving_cell -lib_cell sg13g2_buf_2 $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0 -clock core [all_outputs]
set_load 0.005 [all_outputs]
source $v/setRC.tcl
set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
if {$stage ne "floor"} {source [file join $::env(SCRIPTS) stages.tcl]}
report_design_area
puts "STORIES_STAGE_OK $bits $stage"
exit

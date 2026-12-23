# Import the 77 macros in a geometry fixture or an actual mapped SoC.
# No propagated delay, clock tree, route or extracted timing in this stage.
set_thread_count 1
set flow $::env(STORIES_FLOW)
set pdk $::env(ASAP7)
set dir $::env(SOC_PLAN_DIR)
set full [info exists ::env(SOC_MAPPED_V)]
set soc_cdc_review 0
if {[info exists ::env(SOC_CDC_REVIEW)]} {set soc_cdc_review $::env(SOC_CDC_REVIEW)}
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
source [file join $flow stories_corners.tcl]
read_lef "$pdk/lef/asap7_tech_1x_201209.lef"
read_lef "$pdk/lef/asap7sc7p5t_28_R_1x_220121a.lef"
foreach m $masters {read_lef "$pdk/lef/$m.lef"}
if {$full} {
    read_verilog $::env(SOC_MAPPED_V)
    link_design taalas_stories260k_soc_top
} else {
    read_verilog "$dir/soc_geometry.v"
    link_design soc_geometry
}
source [file join $flow soc.sdc]

# Guard the exact names and masters before applying any placement.
set block [ord::get_db_block]
set tech [ord::get_db_tech]
if {[$tech getDbUnitsPerMicron] != 1000} {error "Unexpected DBU"}
set macros [dict create]
foreach inst [$block getInsts] {
    if {![[ $inst getMaster] isBlock]} {continue}
    set name [string map [list "\\" "" "/" "."] [$inst getName]]
    if {[dict exists $macros $name]} {error "Ambiguous macro $name"}
    dict set macros $name $inst
}
if {[dict size $macros] != 77} {error "Expected 77 physical SRAM instances"}
set fp [open "$dir/soc_macros.tsv" r]
set rows [split [string trim [read $fp]] "\n"]
close $fp
set checked {}
set boxes {}
foreach row $rows {
    lassign [split $row "\t"] name master x y ori
    set inst [dict get $macros $name]
    dict unset macros $name
    set cell [$inst getMaster]
    if {[$cell getName] ne $master || $master ni $masters || $ori ni {R0 MY}} {error "Bad macro $name"}
    if {$x % 540 || $y % 540} {error "Off grid $name"}
    set right [expr {$x+[$cell getWidth]}]
    set top [expr {$y+[$cell getHeight]}]
    if {min($x,$y,1080000-$right,1080000-$top) < 12960} {error "Halo leaves core $name"}
    if {($ori eq "MY") != ($x+$right < 1080000)} {error "Outward-facing pins $name"}
    foreach box $boxes {
        lassign $box lx ly ux uy
        if {max($x-$ux,$y-$uy,$lx-$right,$ly-$top) < 4320} {error "Halo conflict $name"}
    }
    lappend boxes [list $x $y $right $top]
    lappend checked [list $inst $x $y $ori]
}
if {[dict size $macros] || [llength $checked] != 77} {error "Incomplete plan"}
initialize_floorplan -die_area {0 0 1080 1080} -core_area {10.8 10.8 1069.2 1069.2} -site asap7sc7p5t
source "$pdk/openRoad/make_tracks.tcl"
set grid [$block findTrackGrid [$tech findLayer M4]]
set tracks [dict create]
foreach ty [$grid getGridY] {dict set tracks $ty 1}
if {![dict size $tracks]} {error "Missing M4 tracks"}
foreach tup $checked {
    lassign $tup inst x y ori
    $inst setOrient $ori
    $inst setLocation $x $y
    $inst setPlacementStatus FIRM
    if {[$inst getLocation] ne [list $x $y] || [$inst getOrient] ne $ori} {
        error "Placement mismatch [$inst getName]"
    }
}
cut_rows -halo_width_x 2.16 -halo_width_y 2.16
source "$pdk/openRoad/pdn/global_connect.tcl"
global_connect
set signals 0
set pg 0
foreach tup $checked {
    set inst [lindex $tup 0]
    foreach term [$inst getITerms] {
        set pin [[$term getMTerm] getName]
        if {$pin in {VDD VSS}} {
            set net [$term getNet]
            if {$net eq "NULL" || [$net getName] ne $pin} {error "Supply mismatch [$inst getName]/$pin"}
            incr pg
        } else {
            lassign [$term getAvgXY] ok tx ty
            if {!$ok || ![dict exists $tracks $ty]} {error "Off M4 [$inst getName]/$pin"}
            incr signals
        }
    }
}
if {$signals != 12798 || $pg != 154} {error "Bad physical pin totals"}
puts "SOC_PLACED full=$full macros=77 signals=$signals supply=$pg off_track=0"
if {$full} {
    puts "SOC_MAPPED_PLACEMENT_ONLY"
} else {
    source [file join $flow soc_probe.tcl]
    puts "SOC_FIXTURE_PASS corner=$c review=$soc_cdc_review"
}

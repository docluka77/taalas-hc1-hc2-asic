# Only real mapped SoCs reach this entry point. Use the fixture separately.
if {![info exists ::env(SOC_MAPPED_V)] || ![file isfile $::env(SOC_MAPPED_V)]} {
    error "Missing mapped SoC netlist"
}
if {$::env(STORIES_CORNER) ne "ss"} {error "Run SoC floorplanning with SS logic"}
if {[info exists ::env(SOC_CDC_REVIEW)] && $::env(SOC_CDC_REVIEW) ne "0"} {error "Functional SDC required"}
source [file join $::env(STORIES_FLOW) soc_floorplan.tcl]
if {!$full || [$block getName] ne "taalas_stories260k_soc_top"} {error "Expected mapped SoC"}
if {[llength [all_clocks]] != 3} {error "Expected three clocks"}
set count [llength [$block getInsts]]
if {$count < 10000} {error "Missing mapped logic"}
puts "SOC_LINK_CHECK cells=$count macros=77"
source "$pdk/setRC.tcl"
set_dont_use {ICG* SDF* *xp33* *xp5* *xp67* *x1p*}
set_placement_padding -global -left 1 -right 1
place_pins -hor_layers M4 -ver_layers M5
tapcell -distance 25 -tapcell_master TAPCELL_ASAP7_75t_R -endcap_master TAPCELL_ASAP7_75t_R -halo_width_x 2.16 -halo_width_y 2.16
global_connect
source "$pdk/openRoad/pdn/grid_strategy-M1-M2-M5-M6.tcl"
pdngen
global_connect
foreach tup $checked {
    lassign $tup inst x y ori
    if {[$inst getLocation] ne [list $x $y] || [$inst getOrient] ne $ori ||
        [$inst getPlacementStatus] ni {FIRM LOCKED}} {error "Macro moved during PDN"}
}
write_db floorplan_pdn.odb
if {![file size floorplan_pdn.odb]} {error "Empty SoC ODB"}
puts "SOC_PDN_SAVED"

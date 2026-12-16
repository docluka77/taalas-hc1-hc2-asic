set v $::env(VIEWS)
set w [pwd]
set mode $::env(STAGE)
set libs $::env(CORNERS)
set srams RM_IHPSG13_1P_4096x16_c3_bm_bist
define_corners ss tt ff
read_lef $v/sg13g2_tech.lef
foreach cell [list sg13g2_stdcell $srams] {
    set temp [expr {$cell eq "sg13g2_stdcell" ? "m40C" : "m55C"}]
    read_liberty -corner tt $v/${cell}_typ_1p20V_25C.lib
    read_liberty -corner ss $libs/${cell}_slow_1p08V_125C.lib
    read_liberty -corner ff $libs/${cell}_fast_1p32V_${temp}.lib
    read_lef $v/$cell.lef
}
read_verilog test.v
link_design flash_coupon
initialize_floorplan -die_area {0 0 1750 1110} -core_area {100 100 1650 1010} -site CoreSite
source $v/make_tracks.tcl
set block [ord::get_db_block]
set expected 3
# Crop at whole track and PDN periods, preserving the site's row phase.
set ox 1209600
set oy 1814400
foreach x {1320820 1860820 2400820} {
    set i [odb::dbInst_create $block [[ord::get_db] findMaster $srams] m$x]
    $i setOrient R180
    $i setLocation [expr {$x-$ox}] [expr {2175310-$oy}]
    $i setPlacementStatus FIRM
}
foreach {name pin x y} {
    wire58678 X 1779837 2704548
    _1286566_ A 1775810 2681705
    _1326742_ B1 2208518 1990086
    _1326869_ A2 2262335 1975240
    _1327120_ A2 2252255 2001320
} {
    set i [$block findInst $name]
    $i setPlacementStatus PLACED
    $i setLocation 0 0
    lassign [[$i findITerm $pin] getAvgXY] ok a b
    if {!$ok} {error $name}
    $i setLocation [expr {$x-$ox-$a}] [expr {$y-$oy-$b}]
}
source $v/setRC.tcl
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
foreach {port x y} {src 578.4 1109.4 nearby 558.72 1109.4 a 998.88 0.6 b 1053.12 0.6 c 1042.56 0.6} {
  place_pin -pin_name $port -layer Metal2 -location [list $x $y] -pin_size {0.2 1.2}
}
create_clock -name virt -period 20
set_input_delay 0 -clock virt [get_ports src]
set_input_transition 0.08 [get_ports src]
set_output_delay 0 -clock virt [all_outputs]
set_load 0.005 [all_outputs]
source $::env(SCRIPTS)/branch.tcl
source $::env(SCRIPTS)/flash_branch.tcl
switch $mode {
  split {distribute_flash $block}
  bend {source $::env(SCRIPTS)/flash_bend.tcl; flash_bend $block $ox $oy}
  pair -
  triple -
  trunk {
    set boxes {}
    set nbuf 0
    set master [[ord::get_db] findMaster sg13g2_buf_16]
    set net [$block findNet net58678]
    set pts [dict get {
      bend {1796000 2010000}
      pair {1796000 2365000 1796000 2010000}
      triple {1796000 2365000 1796000 2010000 2181000 2010000}
      trunk {1796000 2695000 1796000 2365000 1796000 2010000 2181000 2010000}
    } $mode]
    foreach {x y} $pts {
        set net [lindex [branch $net [expr {$x-$ox}] [expr {$y-$oy}] common_leg SIGNAL] 0]
    }
    foreach {sink pin} {_1326742_ B1 _1326869_ A2 _1327120_ A2} {
        set t [[$block findInst $sink] findITerm $pin]
        if {[[$t getNet] getName] ne "net58678"} {error $sink}
        $t disconnect
        $t connect $net
    }
  }
  baseline {}
  default {error $mode}
}
set stage pdn
source $::env(SCRIPTS)/stages.tcl
detailed_placement
check_placement
global_route -guide_file local.guide -congestion_iterations 12
detailed_route -output_drc local.drc -droute_end_iter 12 -verbose 1
write_def local.def
if {![design_is_routed -verbose] || [file size local.drc]} {error "dirty detail"}
define_process_corner -ext_model_index 0 rc_nominal
extract_parasitics -ext_model_file $v/IHP_rcx_patterns.rules
write_spef local.spef
foreach corner {ss tt ff} {
  read_spef -corner $corner local.spef
  foreach port {nearby a b c} {
    report_checks -corner $corner -path_delay max -from [get_ports src] -to [get_ports $port] -group_count 1 -digits 5 -fields {input_pins capacitance fanout slew} > $corner.$port.rpt
  }
}
report_parasitic_annotation -report_unannotated > coverage.rpt
report_design_area
puts "COUPON_DONE $mode"
exit

set v $::env(VIEWS)
set w [pwd]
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
read_verilog kv.v
link_design kv
initialize_floorplan -die_area {0 0 604.8 1990.8} -core_area {24.4 100 580.4 1890.8} -site CoreSite
source $v/make_tracks.tcl
set block [ord::get_db_block]
set expected 2
if {[llength [$block getInsts]]!=230} {error "incomplete bank pair"}
source place.tcl
source $v/setRC.tcl
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
set stage pdn
source $::env(SCRIPTS)/stages.tcl
detailed_placement
check_placement
global_connect
set count 0
foreach i [$block getInsts] {
    if {[[$i getMaster] isBlock]} {continue}
    foreach name {VDD VSS} {
        set t [$i findITerm $name]
        if {$t eq "NULL" || [$t getNet] eq "NULL" || [[$t getNet] getName] ne $name} {error "buffer PG"}
        incr count
    }
}
if {$count!=456} {error "bad terminals"}
puts "KV_BUFFER_PG $count"
global_route -guide_file kv.guide -congestion_iterations 24
detailed_route -output_drc kv.drc -droute_end_iter 20 -verbose 1
write_def kv.def
if {![design_is_routed -verbose] || [file size kv.drc]} {error "dirty detail"}
puts "KV_ROUTED"
define_process_corner -ext_model_index 0 rc_nominal
extract_parasitics -ext_model_file $v/IHP_rcx_patterns.rules
write_spef kv.spef
set_propagated_clock [all_clocks]
foreach tag {0 1} {set_output_delay 0 -clock [get_clocks core$tag] [all_outputs] -add_delay}
foreach corner {ss tt ff} {
    read_spef -corner $corner kv.spef
    foreach tag {0 1} {
        report_checks -corner $corner -path_delay max -from [get_clocks core$tag] -to [all_outputs] -digits 5 -fields {input_pins capacitance fanout slew} > $corner.$tag.rpt
    }
}
report_parasitic_annotation -report_unannotated > annotation.rpt
source $::env(SCRIPTS)/power_reports.tcl
source $::env(SCRIPTS)/grid_eval.tcl
set_power_activity -input -activity 0 -duty 0
set f [open trace.tsv r]
set n 0
while {[gets $f row]>=0} {
    lassign [split $row "\t"] pin buffer rate duty
    foreach name [list $pin $buffer] {
        set obj [sta::find_pin $name]
        if {$obj eq "NULL"} {error "missing $name"}
        set_power_activity -pins [list $obj] -activity $rate -duty $duty
    }
    incr n
}
close $f
if {$n!=94} {error "trace mismatch"}
puts "KV_ACTIVITY $n"
stories_power kv tt 2
foreach net {VDD VSS} {stories_grid kv $net}
puts "KV_PAIR_PASS"
exit

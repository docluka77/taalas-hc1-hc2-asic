set v $::env(VIEWS)
set w [pwd]
set libs $::env(CORNERS)
set srams RM_IHPSG13_1P_4096x16_c3_bm_bist
define_corners ss tt ff
foreach cell [list sg13g2_stdcell $srams] {
    set temp [expr {$cell eq "sg13g2_stdcell" ? "m40C" : "m55C"}]
    read_liberty -corner tt $v/${cell}_typ_1p20V_25C.lib
    read_liberty -corner ss $libs/${cell}_slow_1p08V_125C.lib
    read_liberty -corner ff $libs/${cell}_fast_1p32V_${temp}.lib
}
read_db pdn.odb
set block [ord::get_db_block]
source $v/setRC.tcl
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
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
create_clock -name core0 -period 20 [get_ports p0_65]
create_clock -name core1 -period 20 [get_ports p1_48]
if {$::env(STAGE) ne "seed0"} {source $::env(SCRIPTS)/strict_m4.tcl}
global_route -guide_file test.guide -congestion_iterations 24 -verbose
write_global_route_segments test.segments
puts "KV_SEED_TEST_PASS"
exit

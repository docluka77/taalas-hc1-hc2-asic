# Placement and signal-graph probe only. Start from an unmodified folded
# pre-route checkpoint. A later run must recheck timing and PDN.
set w [pwd]
set v $::env(VIEWS)
foreach cell {sg13g2_stdcell RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} {
    read_liberty $v/${cell}_typ_1p20V_25C.lib
}
if {[file exists $w/bend.odb] || $::env(START) ne "bend"} {error "expected fresh workspace"}
read_db $w/folded.odb
set block [ord::get_db_block]
foreach s {flash_branch branch flash_bend} {source [file join $::env(SCRIPTS) $s.tcl]}
check_placement
flash_bend $block
detailed_placement
check_placement
global_connect
set i [$block findInst common_leg_1]
lassign [[$i findITerm X] getAvgXY] ok x y
if {!$ok || abs($x-1796000)>25000 || abs($y-2010000)>25000} {error "branch displaced"}
foreach pin {VDD VSS} {
    set t [$i findITerm $pin]
    if {$t eq "NULL" || [$t getNet] eq "NULL" || [[$t getNet] getName] ne $pin} {error "power $pin"}
}
puts "STORIES_BEND_PIN $x $y"
write_db $w/bend.odb
source [file join $::env(SCRIPTS) dump.tcl]
report_design_area
puts "BEND_PLACEMENT_ONLY_PASS"
exit

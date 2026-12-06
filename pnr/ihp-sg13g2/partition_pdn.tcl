# Attach the power grid to a macro and port placement checkpoint.
# The SRAM LEFs expose VDD!, VDDARRAY!, and VSS! on vertical Metal4 stripes.
set_thread_count 2
set work $::env(KV_WORK)
set expected_macros 384
read_db $::env(KV_START_DB)

add_global_connection -net VDD -pin_pattern {^(VDD!?|VDDARRAY!)$} -power
add_global_connection -net VSS -pin_pattern {^VSS!?$} -ground
global_connect
set_voltage_domain -name CORE -power VDD -ground VSS
define_pdn_grid -name core -voltage_domains CORE -pins {TopMetal1 TopMetal2}
add_pdn_ring -grid core -layers {TopMetal1 TopMetal2} -widths 5.0 -spacings 2.0 \
    -core_offsets 4.5
add_pdn_stripe -grid core -layer Metal1 -width 0.44 -pitch 7.56 -followpins -extend_to_core_ring
add_pdn_stripe -grid core -layer TopMetal1 -width 2.2 -pitch 75.6 -offset 13.6 -extend_to_core_ring
# Every short VDD landing strip spans at least one VDD TopMetal2 strap.
add_pdn_stripe -grid core -layer TopMetal2 -width 2.2 -pitch 25.2 -offset 13.6 -extend_to_core_ring
add_pdn_connect -grid core -layers {Metal1 TopMetal1}
add_pdn_connect -grid core -layers {TopMetal1 TopMetal2}

define_pdn_grid -name kv -macro -grid_over_boundary \
    -cells {RM_IHPSG13_1P_8192x32_c4 RM_IHPSG13_1P_4096x16_c3_bm_bist} -halo {2 2}
add_pdn_connect -grid kv -layers {Metal4 TopMetal2}
cut_rows -halo_width_x 2 -halo_width_y 2
pdngen -failed_via_report $work/pdn_failed_vias.rpt
set sram_term_count 0
foreach inst [[ord::get_db_block] getInsts] {
    if {![string match RM_IHPSG13_1P_* [[$inst getMaster] getName]]} { continue }
    foreach term [$inst getITerms] {
        set pin [[$term getMTerm] getName]
        if {$pin ni {VDD! VDDARRAY! VSS!}} { continue }
        set net [$term getNet]
        set target [expr {$pin eq "VSS!" ? "VSS" : "VDD"}]
        if {$net eq "NULL" || [$net getName] ne $target} {
            error "Unconnected SRAM supply [$inst getName]/$pin"
        }
        incr sram_term_count
    }
}
if {$sram_term_count != $expected_macros * 3} { error "Unexpected SRAM supply terminal count" }
puts "KV_SRAM_POWER_TERMS count=$sram_term_count"
foreach net {VDD VSS} {
    set errors $work/${net}_power_errors.rpt
    check_power_grid -net $net -floorplanning -error_file $errors
    if {[file exists $errors] && [file size $errors] > 0} {
        error "Disconnected shapes on $net. See $errors"
    }
}

write_db $work/partition_pdn.odb
puts "KV_PARTITION_PDN macros=$expected_macros power_terminals=$sram_term_count"

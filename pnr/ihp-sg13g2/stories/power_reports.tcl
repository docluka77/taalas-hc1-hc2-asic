# Keep SRAM power separate from the Liberty-based group names.
proc stories_power {prefix corner expected} {
    set ram [get_cells -hierarchical -filter {ref_name =~ RM_IHPSG13*} *]
    if {[llength $ram] != $expected} {error "unexpected SRAM instance count [llength $ram]"}
    report_power -corner $corner -digits 8 > $prefix.total.rpt
    report_power -instances $ram -corner $corner -digits 8 > $prefix.sram.rpt
    puts "STORIES_POWER_REPORT $corner [llength $ram]"
}

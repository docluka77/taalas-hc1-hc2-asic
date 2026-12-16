# Static, idealized package. Explicit source pitch in um. The EM report
# contains branch currents, not foundry current-density checks.
proc stories_grid {prefix net} {
    if {$net ni {VDD VSS}} {error "unknown supply $net"}
    set volts [expr {$net eq "VDD" ? 1.20 : 0.0}]
    set_pdnsim_net_voltage -net $net -voltage $volts -corner tt
    set_pdnsim_source_settings -bump_dx 140 -bump_dy 140 -bump_size 70 -bump_interval 3
    set dest "$prefix.$net"
    foreach ext {errors voltages.csv currents.csv} {
        if {[file exists "$dest.$ext"]} {error "stale output $dest.$ext"}
    }
    puts "STORIES_GRID $net TT $volts BUMPS 140 140 70 3"
    analyze_power_grid -net $net -corner tt -source_type BUMPS -enable_em \
        -em_outfile $dest.currents.csv -voltage_file $dest.voltages.csv -error_file $dest.errors
    if {[file exists $dest.errors] && [file size $dest.errors]} {error "disconnected $net"}
    foreach ext {voltages.csv currents.csv} {
        if {![file isfile $dest.$ext] || ![file size $dest.$ext]} {error "missing $net report $ext"}
    }
    puts "STORIES_GRID_REPORT $net"
}

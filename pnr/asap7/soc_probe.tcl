# Require setup and hold path visibility in each domain, test both directions
# of every asynchronous pair with and without the functional clock groups.
proc check_arc {label start end expected} {
    global c
    foreach kind {max min} {
        set paths [find_timing_paths -from $start -to $end -path_delay $kind -corner $c]
        set found [expr {[llength $paths] != 0}]
        puts "SOC_PATH $label $kind found=$found expect=$expected"
        if {$found != $expected} {error "Unexpected $kind path visibility for $label"}
    }
}
foreach src {HOST CORE TCK} {
    foreach dst {HOST CORE TCK} {
        set need [expr {$src eq $dst || $soc_cdc_review}]
        check_arc $src-$dst [get_clocks $src] [get_pins dst_${src}_${dst}/D] $need
    }
}
check_arc gated [get_clocks CORE] [get_pins dst_gated/D] 1
foreach {name reset} {HOST host_rst_n_i CORE core_rst_n_i TCK jtag_trst_n_i} {
    check_arc reset-$name [get_ports $reset] [get_pins src_$name/RESETN] 1
    foreach kind {max min} {
        report_checks -from [get_ports $reset] -to [get_pins src_$name/RESETN] -path_delay $kind -corner $c -digits 3
    }
}

proc ram_inputs {} {
    global block
    set inputs {}
    set counts [dict create]
    set f [open $::env(MACRO_PLAN) r]
    while {[gets $f row] >= 0} {
        lassign [split $row "\t"] name master
        set escaped [string map [list "\[" "\\\[" "\]" "\\\]"] $name]
        set cell [sta::find_instance $escaped]
        if {$cell eq "NULL"} {set cell [sta::find_instance $name]}
        if {$cell eq "NULL"} {error "STA instance missing: $name"}
        set targets 0
        foreach pin [get_pins -of_objects $cell] {
            set port [get_property $pin name]
            if {[get_property $pin direction] ne "input"} {continue}
            if {$port eq "clk"} {dict incr counts clocks; continue}
            if {![regexp {^(wd_in|addr_in)\[[0-9]+\]$|^(we_in|ce_in)$} $port]} {
                error "Unexpected RAM input $port"
            }
            dict incr counts [lindex [split $port "\["] 0]
            lappend inputs $pin
            incr targets
        }
        set expected [dict get {fakeram_2048x128 141 fakeram_512x128 139 fakeram7_2048x39 52 fakeram7_256x32 42} $master]
        if {$targets != $expected} {error "RAM endpoint count $name $targets"}
    }
    close $f
    foreach {key number} {clocks 53 wd_in 4236 addr_in 543 we_in 53 ce_in 53} {
        if {[dict get $counts $key] != $number} {error "Unexpected $key count: $counts"}
    }
    puts "STORIES_RAM_INPUTS data=4236 address=543 controls=106 excluded_clocks=53"
    return $inputs
}

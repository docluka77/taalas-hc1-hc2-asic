# VCS inference samples normalized to transitions per cycle. The caller
# supplies only pins with known adjacent observations, never X -> zero.
proc stories_activity {path} {
    set objects {}
    foreach port [all_inputs] {
        set name [get_full_name $port]
        if {$name ne "clk"} {dict set objects $name [list -input_ports $port]}
    }
    if {[dict size $objects] != 203} {error "expected 203 INT10 data/control ports"}
    foreach pin [get_pins -hierarchical *A_*] {
        set name [string map [list "\\" ""] [get_full_name $pin]]
        if {![regexp {^(.+\.ram/ram)/A_(MEN|WEN|REN|(ADDR|DIN|DOUT)\[[0-9]+\])$} $name _ inst]} {continue}
        if {[dict exists $objects $name]} {error "duplicate mapped pin $name"}
        dict set instances $inst 1
        dict set objects $name [list -pins $pin]
    }
    if {[dict size $objects] != 5881 || [dict size $instances] != 118} {
        error "wrong INT10 object count [dict size $objects]"
    }
    set f [open $path r]
    set n 0
    while {[gets $f line] >= 0} {
        set fields [split $line "\t"]
        lassign $fields name rate duty
        if {[llength $fields]!=3 || ![dict exists $objects $name]} {error "unmapped or repeated pin $name"}
        foreach val [list $rate $duty] {
            if {![regexp {^[01]\.[0-9]+$} $val] || $val > 1.0} {error "invalid activation $name"}
        }
        lassign [dict get $objects $name] kind obj
        set_power_activity $kind [list $obj] -activity $rate -duty $duty
        dict unset objects $name
        incr n
    }
    close $f
    if {[dict size $objects]} {error "missing observations on [dict size $objects] pins"}
    puts "STORIES_ACTIVITY_OK $n"
}

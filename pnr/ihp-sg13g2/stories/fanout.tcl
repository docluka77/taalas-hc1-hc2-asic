# Replace deep internal identity-buffer trees. Check the entire component
# before reconnecting sinks. Leave clocks, reset and port trees intact.
source [file join $::env(SCRIPTS) branch.tcl]
set block [ord::get_db_block]
set master [[ord::get_db] findMaster sg13g2_buf_16]
set boxes {}
set parents {}
set nbuf 0
set removed 0
foreach i [$block getInsts] {
    set m [$i getMaster]
    if {[$m isBlock]} {
        set b [$i getBBox]
        lappend boxes [list [expr {[$b xMin]-14000}] [expr {[$b yMin]-12000}] \
                           [expr {[$b xMax]+14000}] [expr {[$b yMax]+12000}]]
    }
    if {![regexp {^sg13g2_buf_(1|2|4|8|16)$} [$m getName]]} {continue}
    set out [[$i findITerm X] getNet]
    if {$out ne "NULL"} {dict set parents $out [[$i findITerm A] getNet]}
}
set roots {}
if {$stage eq "critical"} {
    # A shallow tree can have a very long detour between two adjacent
    # levels. Select components by actual cell/wire delay and capacitance.
    # Restrict changes to identity buffers on internal data nets.
    estimate_parasitics -placement
    set report $w/$stage.targets.rpt
    report_checks -corner ss -path_delay max -group_count 30000 -endpoint_count 1 \
        -slack_max 1.5 -digits 5 -no_line_splits -fields {slew capacitance fanout} > $report
    # State and host launches share the cfg register D pins. A single
    # worst path per endpoint can hide the slower host wire behind state
    # logic. Reuse the same electrical filter and de-duplicate both sets.
    set reports [list $report]
    set host {}
    foreach port $inputs {
        if {[string match cfg_* [get_full_name $port]]} {lappend host $port}
    }
    if {[llength $host]} {
        set host_report $w/$stage.host.targets.rpt
        report_checks -corner ss -from $host -path_delay max -group_count 512 -endpoint_count 1 \
            -slack_max 6.5 -digits 5 -no_line_splits -fields {slew capacitance fanout} > $host_report
        lappend reports $host_report
    }
    set seen {}
    foreach report $reports {
        set before [dict size $roots]
        set f [open $report r]
        while {[gets $f line]>=0} {
            if {![regexp {^\s*\d+\s+([0-9.]+)\s+[0-9.]+\s+([0-9.]+)\s+[-0-9.]+\s+[\^v]\s+(\w+)/X\s+\(sg13g2_buf_\d+\)} $line -> cap delay name]} {continue}
            if {($cap<0.12 && $delay<0.45) || [dict exists $seen $name]} {continue}
            dict set seen $name 1
            set i [$block findInst $name]
            if {$i eq "NULL"} {error "missing timing driver $name"}
            set n [[$i findITerm X] getNet]
            set depth 0
            while {[dict exists $parents $n]} {
                set n [dict get $parents $n]
                if {[incr depth]>256} {error "cycle or unexpected depth"}
            }
            if {$depth && $n ne "NULL"} {dict set roots $n 1}
        }
        close $f
        puts "CRITICAL_NEW_ROOTS [file tail $report] [expr {[dict size $roots]-$before}]"
    }
    puts "CRITICAL_CANDIDATES [dict size $seen] [dict size $roots]"
} else {
    dict for {out input} $parents {
        set depth 0
        set n $out
        while {[dict exists $parents $n]} {
            set n [dict get $parents $n]
            if {[incr depth]>256} {error "cycle or unexpected depth"}
        }
        if {$depth>=($stage eq "shorten" ? 8 : 25) && $n ne "NULL"} {dict set roots $n 1}
    }
}
proc cluster {parent x y points} {
    set a [lsort -integer -index 0 $points]
    set b [lsort -integer -index 1 $points]
    set dx [expr {[lindex $a end 0]-[lindex $a 0 0]}]
    set dy [expr {[lindex $b end 1]-[lindex $b 0 1]}]
    set n [llength $points]
    set mid [expr {$n/2}]
    set tx [lindex $a $mid 0]
    set ty [lindex $b $mid 1]
    set split [expr {$n>12 || $dx+$dy>=260000}]
    if {$dy>$dx} {set a $b}
    if {$dx+$dy>800000} {
        set tx [expr {($tx+$x)/2}]
        set ty [expr {($ty+$y)/2}]
    }
    set steps [expr {max(1,int(ceil((abs($tx-$x)+abs($ty-$y))/600000.0)))}]
    set net $parent
    for {set k 1} {$k<=$steps} {incr k} {
        lassign [branch $net [expr {$x+($tx-$x)*$k/$steps}] \
                             [expr {$y+($ty-$y)*$k/$steps}] $::prefix SIGNAL] net cx cy
    }
    if {$split} {
        cluster $net $cx $cy [lrange $a 0 [expr {$mid-1}]]
        cluster $net $cx $cy [lrange $a $mid end]
    } else {
        foreach point $points {
            set pin [lindex $point 2]
            $pin disconnect
            $pin connect $net
        }
    }
}
set prefix [expr {$stage eq "shorten" ? "matrix_tree" : "data_tree"}]
if {$stage eq "critical"} {set prefix critical_tree}
set rebuilt 0
foreach root [dict keys $roots] {
    if {$stage eq "shorten" && ![regexp {^matrix\[} [$root getName]]} {continue}
    if {[$root getSigType] ne "SIGNAL" || [$root getName] in {clk rst_n}} {continue}
    set pending [list $root]
    set old {}
    set children {}
    set loads {}
    set source {}
    set safe 1
    while {[llength $pending] && $safe} {
        set net [lindex $pending end]
        set pending [lrange $pending 0 end-1]
        if {[llength [$net getBTerms]] || [llength [$net getSWires]] ||
            [$net getSigType] ne "SIGNAL" || [$net getWire] ne "NULL"} {set safe 0; break}
        set drivers 0
        foreach pin [$net getITerms] {
            set port [$pin getMTerm]
            set i [$pin getInst]
            if {[$port getIoType] eq "OUTPUT"} {
                incr drivers
                if {$net eq $root} {set source $pin}
                continue
            }
            if {[$port getIoType] ne "INPUT" || [$port getName] in {CLK A_CLK RESET_B}} {
                set safe 0
                break
            }
            if {[regexp {^sg13g2_buf_(1|2|4|8|16)$} [[$i getMaster] getName]]} {
                set next [[$i findITerm X] getNet]
                if {$next eq "NULL" || [dict get $parents $next] ne $net} {set safe 0; break}
                lappend old $i
                lappend children $next
                lappend pending $next
            } else {
                lassign [$pin getAvgXY] ok x y
                if {!$ok} {error "missing sink geometry"}
                lappend loads [list $x $y $pin]
            }
        }
        if {$drivers!=1} {set safe 0}
    }
    if {!$safe || ![llength $loads]} {continue}
    lassign [$source getAvgXY] ok x y
    if {!$ok} {error "missing driver geometry"}
    lassign [branch $root $x $y $::prefix SIGNAL] net cx cy
    cluster $net $cx $cy $loads
    foreach i $old {odb::dbInst_destroy $i; incr removed}
    foreach n $children {
        if {[llength [$n getITerms]] || [llength [$n getBTerms]]} {error "live branch"}
        odb::dbNet_destroy $n
    }
    incr rebuilt
    puts "DATA_TREE [$root getName] [llength $old] [llength $loads]"
}
if {!$rebuilt} {error "no eligible deep trees"}
puts "DATA_TREES $rebuilt $removed $nbuf"
if {$stage eq "shorten"} {
    source [file join $::env(SCRIPTS) shorten.tcl]
} else {
    global_connect
    detailed_placement -max_displacement {400 400}
    check_placement
    write_db $w/$stage.odb
}

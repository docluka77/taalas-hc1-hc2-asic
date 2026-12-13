# One shared timing traversal per corner. Delay only the violating sink
# branch. The initial step estimates come from the small-load delay tables.
# Always re-estimate after legalization, including setup at every corner.
estimate_parasitics -placement
set count_by_pin {}
foreach {corner step} {ss 0.53 tt 0.34 ff 0.235} {
    set path $w/$stage.$corner.targets.rpt
    report_checks -corner $corner -path_delay min -group_count 100000 -endpoint_count 1 \
        -slack_max 0.025 -digits 5 -no_line_splits -format full > $path
    set f [open $path r]
    set last ""
    set endpoint ""
    set seen 0
    set config 0
    set from_cfg 0
    while {[gets $f line]>=0} {
        if {[regexp {^Startpoint:} $line]} {
            set last ""
            set endpoint ""
            set from_cfg [regexp {^Startpoint: cfg_[^ ]*} $line]
        }
        if {[regexp {\s[\^v]\s+(\S+)\s+\(} $line -> pin]} {set last $pin}
        if {$endpoint eq "" && [string match "*data arrival time*" $line]} {set endpoint $last}
        if {[regexp {^\s*(-?[0-9.]+)\s+slack \(} $line -> slack]} {
            if {$endpoint eq "" || ![string match */* $endpoint]} {error "inspect endpoint $endpoint"}
            # Registered configuration inputs can have very short launch
            # arcs. Budget legalization drift only on these sink branches.
            set margin 0.060
            if {$from_cfg} {
                incr config
                set margin 0.300
            }
            set n [expr {int(ceil(($margin-$slack)/$step))}]
            if {$n<1 || $n>64} {error "unexpected delay count $n"}
            if {![dict exists $count_by_pin $endpoint] || [dict get $count_by_pin $endpoint]<$n} {
                dict set count_by_pin $endpoint $n
            }
            incr seen
        }
    }
    close $f
    if {$seen>=100000} {error "truncated endpoint set"}
    puts "CONFIG_HOLD_TARGETS $corner $config"
    puts "HOLD_TARGETS $corner $seen"
}
set block [ord::get_db_block]
set master [[ord::get_db] findMaster sg13g2_dlygate4sd3_1]
set by_inst {}
dict for {path count} $count_by_pin {
    set slash [string last / $path]
    dict lappend by_inst [string range $path 0 [expr {$slash-1}]] [string range $path [expr {$slash+1}] end] $count
}
set total 0
set fixed 0
foreach inst [$block getInsts] {
    set name [string map [list "\\" ""] [$inst getName]]
    if {![dict exists $by_inst $name]} {continue}
    foreach {pin count} [dict get $by_inst $name] {
        set t [$inst findITerm $pin]
        if {$t eq "NULL"} {
            foreach term [$inst getITerms] {
                if {[string map [list "\\" ""] [[$term getMTerm] getName]] eq $pin} {set t $term; break}
            }
        }
        if {$t eq "NULL" || [[$t getMTerm] getIoType] ne "INPUT" || $pin in {CLK A_CLK RESET_B}} {
            error "unexpected hold target $name/$pin"
        }
        set net [$t getNet]
        lassign [$t getAvgXY] ok x y
        if {!$ok} {error "missing location $name/$pin"}
        if {[[$inst getMaster] isBlock]} {
            set box [$inst getBBox]
            set y [expr {$y-[$box yMin] < [$box yMax]-$y ? [$box yMin]-21000 : [$box yMax]+21000}]
        }
        puts "DELAY_BRANCH $name/$pin $count"
        for {set j 0} {$j<$count} {incr j} {
            set id ${stage}_[incr total]
            if {[$block findInst $id] ne "NULL" || [$block findNet ${id}_out] ne "NULL"} {
                error "delay branch already present, use the next batch"
            }
            set cell [odb::dbInst_create $block $master $id]
            set next [odb::dbNet_create $block ${id}_out]
            $cell setLocation [expr {$x+11000*(($j%5)-2)}] [expr {$y+4000*($j/5)}]
            $cell setPlacementStatus PLACED
            [$cell findITerm A] connect $net
            [$cell findITerm X] connect $next
            set net $next
        }
        $t disconnect
        $t connect $net
        incr fixed
    }
}
if {$fixed!=[dict size $count_by_pin]} {error "missing targets"}
puts "DELAY_TOTAL $fixed $total"
detailed_placement
check_placement
global_connect
write_db $w/$stage.odb

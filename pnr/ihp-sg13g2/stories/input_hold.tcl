# Calibration comes from the three routed min reports of the batch2
# comparison on this fixed map. Share delay before a port's fanout tree.
# Counts include guard for rerouting and nearest-site legalization.
set counts {cfg_space_i 9 cfg_data_i 8 cfg_addr_i 8 out_ready_i 7
            cmd_valid_i 6 eos_id_i 5 logit_ready_i 4 prompt_len_i 6
            cfg_valid_i 3}
set block [ord::get_db_block]
set master [[ord::get_db] findMaster sg13g2_dlygate4sd3_1]
# The pipelined host interface already received per-sink delay in batch1.
# Recheck its live min/max budget before applying legacy port padding.
# Distinguish guard padding from compensation for relocated delays.
# Move existing identity delays from a private register D branch to
# its private configuration mux data input. This keeps those delays on
# external data paths and off internal state and feedback paths.
proc cfg_rows {report} {
    set f [open $report r]
    set rows {}
    set port ""
    while {[gets $f s]>=0} {
        if {[regexp {^Startpoint: (\S+)} $s -> port]} {
            set mux ""
            set chain {}
        } elseif {[regexp {^Endpoint: (\S+)} $s -> sink]} {
            continue
        } elseif {[regexp { (\w+)/X \(sg13g2_mux2_\d+\)} $s -> mux]} {
            set chain {}
        } elseif {[regexp { ((batch1|batch2|batch3)_\d+)/X \(sg13g2_dlygate4sd3_1\)} $s -> cell]} {
            lappend chain $cell
        } elseif {[regexp {slack \(} $s] && [regexp {^cfg_data_i\[[0-9]+\]$} $port]} {
            if {[dict exists $rows $port]} {error "duplicate cfg data destination"}
            dict set rows $port [list $mux $sink $chain]
        }
    }
    close $f
    return $rows
}
# For a tight host path shift only the long tails. Leave at least
# eleven delays on the common branch, including feedback. A short
# chain may be needed to close the shortest control path.
proc cfg_data_guard {text} {
    set margins [regexp -all -inline -line {^\s*(-?[0-9.]+)\s+slack \(} $text]
    if {[llength $margins]!=256} {error "expected 128 host budgets"}
    foreach {line slack} $margins {
        if {$slack<4.0} {return 0}
    }
    return 3
}
proc cfg_move_count {length tight} {
    if {$length<12} {return 0}
    if {$tight==2} {return [expr {min(12,$length-11)}]}
    return [expr {$tight ? min(9,$length-11) : 8}]
}
# Mapped mux inputs can trade places when synthesis inverts the select.
# Walk each data input separately. Never cross a register, inverter, or
# logic cone. A mismatched bit must not inherit a different port's delay.
proc cfg_input_origin {n} {
    for {set depth 0} {$depth<64} {incr depth} {
        if {$n eq "NULL"} {return ""}
        set terms [$n getBTerms]
        if {[llength $terms]} {
            if {[llength $terms]!=1} {return ""}
            set port [lindex $terms 0]
            if {[$port getIoType] ne "INPUT"} {return ""}
            return [string map [list "\\" ""] [$port getName]]
        }
        set driver ""
        foreach t [$n getITerms] {
            if {[[$t getMTerm] getIoType] ne "OUTPUT"} {continue}
            if {$driver ne ""} {return ""}
            set driver [$t getInst]
        }
        if {$driver eq "" || ![regexp {^sg13g2_buf_(1|2|4|8|16)$} [[$driver getMaster] getName]]} {return ""}
        set n [[$driver findITerm A] getNet]
    }
    return ""
}
proc cfg_select_data {inst port} {
    set match ""
    foreach input {A0 A1} {
        set pin [$inst findITerm $input]
        if {$pin eq "NULL"} {error "missing mux input $input"}
        if {[cfg_input_origin [$pin getNet]] eq $port} {
            if {$match ne ""} {error "ambiguous data input $port"}
            set match $input
        }
    }
    if {$match eq ""} {error "unverified data input $port"}
    return $match
}
proc cfg_relocate {block rows {tight 0}} {
    if {[dict size $rows]!=128} {error "incomplete data group"}
    set moved 0
    set legs {A0 0 A1 0}
    dict for {name entry} $rows {
        lassign $entry mux sink chain
        set amount [cfg_move_count [llength $chain] $tight]
        if {!$amount} {continue}
        if {$mux eq ""} {error "missing mux on $name"}
        set i [$block findInst $mux]
        set leg [cfg_select_data $i $name]
        dict incr legs $leg
        set data [$i findITerm $leg]
        set original [$data getNet]
        set pin [[$block findInst $sink] findITerm D]
        set output [$pin getNet]
        set tail [lrange $chain [expr {[llength $chain]-$amount}] end]
        set next $output
        foreach id [lreverse $tail] {
            set i [$block findInst $id]
            if {[[$i getMaster] getName] ne "sg13g2_dlygate4sd3_1" ||
                [[$i findITerm X] getNet] ne $next || [llength [$next getITerms]]!=2 ||
                [llength [$next getBTerms]] || [llength [$next getSWires]] || [$next getWire] ne "NULL"} {
                error "non-private cfg path $id"
            }
            set first [$i findITerm A]
            set next [$first getNet]
        }
        $first disconnect
        $pin disconnect
        $data disconnect
        $pin connect $next
        $first connect $original
        $data connect $output
        incr moved $amount
    }
    puts "CONFIG_RELOCATED_LEGS $legs"
    puts "CONFIG_DELAYS_RELOCATED $moved"
    return $moved
}
proc cfg_extra_limit {paths} {
    set hold 1000
    set setup 1000
    foreach corner {ss tt ff} {
        foreach sense {min max} {
            set fp [open $paths.$corner.$sense.rpt r]
            set text [read $fp]
            close $fp
            if {![regexp -line {^Startpoint: cfg_} $text] ||
                [string first "Corner: $corner" $text]<0 ||
                [string first "clock network delay (propagated)" $text]<0 ||
                ![regexp {(-?[0-9.]+)\s+slack \(} $text -> slack]} {
                error "bad config pad report $corner $sense"
            }
            if {$sense eq "min"} {
                set hold [expr {min($hold,$slack)}]
            } else {
                set setup [expr {min($setup,$slack)}]
            }
        }
    }
    set ::cfg_setup $setup
    set ::cfg_hold $hold
    puts "CONFIG_PAD_BUDGET $hold $setup"
    if {$hold<0.250} {return 9}
    return [expr {$setup>=1.5 ? 1 : 0}]
}
# Estimate a pad count only for a given bus. Values are in ns.
# SS, TT and FF increments follow the loaded hold chain model. Reserve
# setup for legalization and global routing. Always recheck the result.
proc cfg_budget {minima maxima} {
    set wanted 0
    set allowed 9
    foreach {c step} {ss 0.53 tt 0.34 ff 0.235} {
        set margin [dict get $minima $c]
        set wanted [expr {max($wanted,int(ceil((0.75-$margin)/$step)))}]
        set limit [dict get $maxima $c]
        set allowed [expr {min($allowed,max(0,int(floor(($limit-0.85)/(2.0*$step)))))}]
    }
    return [list [expr {min($wanted,$allowed)}] $wanted $allowed]
}
proc cfg_budgets {inputs prefix} {
    set result {}
    foreach {bus width} {cfg_valid_i 1 cfg_addr_i 16 cfg_space_i 3 cfg_data_i 128} {
        set ports {}
        foreach obj $inputs {
            regexp {^[a-zA-Z0-9_]+} [get_full_name $obj] name
            if {$name eq $bus} {lappend ports $obj}
        }
        if {[llength $ports]!=$width} {error "bad port count for $bus"}
        set minima {}
        set maxima {}
        foreach c {ss tt ff} {
            foreach kind {min max} {
                set path $prefix.$bus.$c.$kind.rpt
                report_checks -from $ports -corner $c -path_delay $kind -group_count 1 -no_line_splits -digits 5 > $path
                set fp [open $path r]
                set text [read $fp]
                close $fp
                if {![regexp -line {^Startpoint: ([a-zA-Z0-9_]+)} $text -> start] ||
                    $start ne $bus || [string first "Corner: $c" $text]<0 ||
                    [string first "clock network delay (propagated)" $text]<0 ||
                    ![regexp {(-?[0-9.]+)\s+slack \(} $text -> slack]} {
                    error "incomplete $bus $c $kind budget"
                }
                if {$kind eq "min"} {dict set minima $c $slack} else {dict set maxima $c $slack}
            }
        }
        lassign [cfg_budget $minima $maxima] count want cap
        puts "CONFIG_BUS $bus applied=$count requested=$want limit=$cap min={$minima} max={$maxima}"
        dict set result $bus $count
    }
    return $result
}
set per_bus {}
set cfg_limit 9
set relocated 0
set tight_cfg 0
set data_guard 0
if {$stage eq "ports" && [$block findInst batch1_1] ne "NULL"} {
    set cfg_inputs {}
    foreach p $inputs {
        if {[string match cfg_* [get_full_name $p]]} {lappend cfg_inputs $p}
    }
    if {[llength $cfg_inputs]==148} {
        estimate_parasitics -placement
        set probe $w/$stage.prepad
        foreach corner {ss tt ff} {
            foreach sense {min max} {
                report_checks -from $cfg_inputs -path_delay $sense -corner $corner -digits 5 \
                    -no_line_splits > $probe.$corner.$sense.rpt
            }
        }
        set cfg_limit [cfg_extra_limit $probe]
        # With little setup margin the select and state paths need
        # relief at the common D pin. Data traverses the same count.
        set tight_cfg [expr {$::cfg_setup>=0.5 && $::cfg_setup<6.1 && $::cfg_hold>=0.15}]
        # A short valid path must not cause eight unconditional delay
        # cells on the address bus. Relieve shared mux tails first.
        set adaptive [expr {$::cfg_hold<0.25 || $::cfg_setup<0.5 || $::env(BITS)==10}]
        if {$adaptive} {set tight_cfg 2}
        if {$tight_cfg || ($cfg_limit==1 && $::cfg_setup>=6.1)} {
            if {$tight_cfg} {set cfg_limit 0}
            puts "CONFIG_TIGHT_MODE $tight_cfg"
            set data_ports {}
            foreach obj $cfg_inputs {
                if {[string match cfg_data_i* [get_full_name $obj]]} {lappend data_ports $obj}
            }
            report_checks -from $data_ports -corner ss -path_delay max -group_count 256 \
                -endpoint_count 1 -digits 5 -no_line_splits > $probe.data.rpt
            if {$tight_cfg==1} {
                set fp [open $probe.data.rpt r]
                set budget [read $fp]
                close $fp
                set data_guard [cfg_data_guard $budget]
                puts "CONFIG_DATA_GUARD $data_guard"
            }
            set relocated [cfg_relocate $block [cfg_rows $probe.data.rpt] $tight_cfg]
            if {$adaptive} {
                estimate_parasitics -placement
                set per_bus [cfg_budgets $cfg_inputs $probe]
            }
        }
    }
}
set total 0
set branches 0
set ports 0
foreach port [$block getBTerms] {
    if {[$port getIoType] ne "INPUT" || [$port getName] in {clk rst_n}} {continue}
    regexp {^[a-zA-Z0-9_]+} [$port getName] bus
    set count [expr {[dict exists $counts $bus] ? [dict get $counts $bus] : 2}]
    # Apply the complete balance port budget in one legalization.
    if {$stage eq "ports" && $bus in {answer_len_i cfg_valid_i}} {incr count 2}
    # On the revised INT10 route these two controls accounted for all
    # short endpoints. Three more delay cells give rerouting margin.
    if {$stage eq "handshake"} {
        if {[$port getName] ni {in_valid_i logit_ready_i}} {continue}
        set count 3
    }
    if {$stage eq "trim"} {
        if {[$port getName] ni {answer_len_i[8] cfg_valid_i}} {continue}
        set count 2
    }
    if {$stage eq "balance"} {
        # Bit 8 already has two extra gates from trim. Equalize the
        # other nine bits so rerouting cannot expose a shorter sibling.
        if {$bus ne "answer_len_i" || [$port getName] eq "answer_len_i[8]"} {continue}
        set count 2
    }
    if {$stage eq "ports" && [string match cfg_* $bus]} {
        set count [expr {min($count,$cfg_limit)}]
        # Address, space and valid also select the word muxes. Replace
        # control margin without adding delay to data. Final min
        # and max reports must be checked again after routing.
        # Global RC shortened the direct data legs on the tight map.
        # Use the data-only max report for the additional guard.
        if {$tight_cfg && $bus eq "cfg_data_i"} {set count $data_guard}
        if {$relocated && $bus ne "cfg_data_i"} {
            set count [expr {$tight_cfg ? 5 : 9}]
        }
        if {[dict exists $per_bus $bus]} {set count [dict get $per_bus $bus]}
        if {!$count} {continue}
    }
    set src [$port getNet]
    if {[$src getSigType] ne "SIGNAL"} {error "unexpected input type"}
    incr ports
    foreach pin [$src getITerms] {
        if {[[$pin getMTerm] getIoType] ne "INPUT"} {error "unexpected input driver"}
        lassign [$pin getAvgXY] ok x y
        if {!$ok} {error "missing geometry"}
        set net $src
        incr branches
        for {set j 0} {$j<$count} {incr j} {
            set id ${stage}_[incr total]
            if {[$block findInst $id] ne "NULL"} {error "input delays already present"}
            set cell [odb::dbInst_create $block $master $id]
            set next [odb::dbNet_create $block ${id}_out]
            $cell setLocation [expr {$x+11000*(($j%4)-2)}] [expr {$y+4000*($j/4)}]
            $cell setPlacementStatus PLACED
            [$cell findITerm A] connect $net
            [$cell findITerm X] connect $next
            set net $next
        }
        $pin disconnect
        $pin connect $net
    }
}
if {$stage eq "handshake" && ($ports!=2 || $branches!=2 || $total!=6)} {error "unexpected handshake fanout"}
if {$stage eq "trim" && $ports!=2} {error "missing residual input paths"}
if {$stage eq "balance" && $ports!=9} {error "unexpected answer length bus"}
puts "INPUT_DELAYS $ports $branches $total"
global_connect
detailed_placement -max_displacement {400 400}
check_placement
write_db $w/$stage.odb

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
# Move eight existing identity delays from a private register D branch to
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
proc cfg_relocate {block rows} {
    if {[dict size $rows]!=128} {error "incomplete data group"}
    set moved 0
    dict for {name entry} $rows {
        lassign $entry mux sink chain
        if {$mux eq "" || [llength $chain]<12} {continue}
        set data [[$block findInst $mux] findITerm A0]
        set original [$data getNet]
        set n $original
        # Walk back through identity buffers only. Reject a different
        # polarity, source or mux pin even if its endpoint name matches.
        for {set depth 0} {$depth<64} {incr depth} {
            if {[llength [$n getBTerms]]} {break}
            set driver ""
            foreach t [$n getITerms] {
                if {[[$t getMTerm] getIoType] eq "OUTPUT"} {set driver [$t getInst]}
            }
            if {$driver eq "" || ![regexp {^sg13g2_buf_\d+$} [[$driver getMaster] getName]]} {break}
            set n [[$driver findITerm A] getNet]
        }
        if {[llength [$n getBTerms]]!=1 || [[lindex [$n getBTerms] 0] getName] ne $name} {continue}
        set pin [[$block findInst $sink] findITerm D]
        set output [$pin getNet]
        set tail [lrange $chain end-7 end]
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
        incr moved 8
    }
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
    puts "CONFIG_PAD_BUDGET $hold $setup"
    if {$hold<0.250} {return 9}
    return [expr {$setup>=1.5 ? 1 : 0}]
}
set cfg_limit 9
set relocated 0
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
        # Only spend this budget if both sides have measured headroom.
        if {$cfg_limit==1 && $::cfg_setup>=6.1} {
            set data_ports {}
            foreach obj $cfg_inputs {
                if {[string match cfg_data_i* [get_full_name $obj]]} {lappend data_ports $obj}
            }
            report_checks -from $data_ports -corner ss -path_delay max -group_count 256 \
                -endpoint_count 1 -digits 5 -no_line_splits > $probe.data.rpt
            set relocated [cfg_relocate $block [cfg_rows $probe.data.rpt]]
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
        # the eight moved gates on their branches as well.
        if {$relocated && $bus ne "cfg_data_i"} {set count 9}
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

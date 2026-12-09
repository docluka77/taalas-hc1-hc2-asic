# Calibration comes from the three routed min reports of the batch2
# comparison on this fixed map. Share delay before a port's fanout tree.
# Counts include guard for rerouting and nearest-site legalization.
set counts {cfg_space_i 9 cfg_data_i 8 cfg_addr_i 8 out_ready_i 7
            cmd_valid_i 6 eos_id_i 5 logit_ready_i 4 prompt_len_i 6
            cfg_valid_i 3}
set block [ord::get_db_block]
set master [[ord::get_db] findMaster sg13g2_dlygate4sd3_1]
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

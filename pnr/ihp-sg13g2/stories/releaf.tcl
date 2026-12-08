# Reassign only remote flop sinks. Preserve the SRAM branches, the root
# chain, original pin polarity and all existing drivers. Bucket the leaf
# coordinates to avoid an all-pairs search.
set block [ord::get_db_block]
if {[$block getDbUnitsPerMicron]!=1000} {error "expected nm DBU"}
set bins {}
set xy {}
set loads {}
set size 250000
foreach i [$block getInsts] {
    if {![string match clkbuf_* [$i getName]]} {continue}
    set t [$i findITerm X]
    set net [$t getNet]
    set name [$net getName]
    if {![string match clknet_*__leaf_clk $name]} {continue}
    lassign [$t getAvgXY] ok x y
    if {!$ok} {error "missing leaf geometry"}
    dict set xy $name [list $x $y $net]
    dict set loads $name [llength [$net getITerms]]
    dict lappend bins [list [expr {$x/$size}] [expr {$y/$size}]] $name
}
if {![dict size $xy]} {error "no leaf taps"}
set total 0
set moved 0
set worst 0
set remote 0
foreach i [$block getInsts] {
    if {![string match sg13g2_df* [[$i getMaster] getName]]} {continue}
    set pin [$i findITerm CLK]
    set old [[$pin getNet] getName]
    lassign [dict get $xy $old] ox oy net
    lassign [$pin getAvgXY] ok x y
    if {!$ok} {error "missing flop geometry"}
    incr total
    set distance [expr {abs($x-$ox)+abs($y-$oy)}]
    if {$distance<90000} {set worst [expr {max($worst,$distance)}]; continue}
    set best [expr {$distance+2500*[dict get $loads $old]}]
    set tap $old
    for {set a -2} {$a<=2} {incr a} {
        for {set b -2} {$b<=2} {incr b} {
            set bin [list [expr {$x/$size+$a}] [expr {$y/$size+$b}]]
            if {![dict exists $bins $bin]} {continue}
            foreach candidate [dict get $bins $bin] {
                set fan [dict get $loads $candidate]
                # A hard fanout cutoff strands remote sinks when every nearby tap is full.
                lassign [dict get $xy $candidate] cx cy unused
                set cost [expr {abs($x-$cx)+abs($y-$cy)+2500*$fan+5000*max(0,$fan-16)}]
                if {$cost<$best} {set best $cost; set tap $candidate}
            }
        }
    }
    if {$tap ne $old} {
        $pin disconnect
        $pin connect [lindex [dict get $xy $tap] 2]
        dict incr loads $old -1
        dict incr loads $tap
        incr moved
    }
    lassign [dict get $xy $tap] tx ty unused
    set length [expr {abs($x-$tx)+abs($y-$ty)}]
    if {$length>500000} {incr remote}
    set worst [expr {max($worst,$length)}]
}
if {$total+[llength [get_pins -hierarchical *A_CLK]] != [llength [all_registers]]} {
    error "unaccounted sequential sinks"
}
puts "FLOP_TAPS $total $moved $worst over_500um=$remote max_terms=[lindex [lsort -integer [dict values $loads]] end]"
write_db $w/retap.odb
estimate_parasitics -placement
set_max_fanout 24 [current_design]
repair_design -slew_margin 10 -cap_margin 10 -max_wire_length 850
write_db $w/resized.odb
detailed_placement -max_displacement {400 400}
check_placement
global_connect
write_db $w/releaf.odb

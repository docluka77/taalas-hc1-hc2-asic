set d [file dirname [info script]]
source [file join $d fold_local.tcl]
set tree ""
for {set i 0} {$i<8} {incr i} {
    append tree " 1 0.020 0.025 0.120 0.220 ^ critical_tree_$i/X (sg13g2_buf_16)\n"
}
if {[llength [fold_candidates "$tree\n$tree"]] != 1} {error "duplicate tree"}
if {[llength [fold_candidates [string map {critical_tree_4 not_a_tree} $tree]]]} {error "crossed non-buffer"}
if {[fold_shape {{0 0} {0 1700000} {80000 20000}}] ne "1 100000 3460000"} {error "missed detour"}
if {[lindex [fold_shape {{0 0} {0 1700000} {1000000 0}}] 0]} {error "shortcut too long"}
if {[lindex [fold_shape {{0 0} {0 100000} {30000 0}}] 0]} {error "unnecessary shortcut"}
puts LOCAL_DETOUR_PASS
if {$argc} {
    set f [open [lindex $argv 0]]
    set chains [fold_candidates [read $f]]
    close $f
    foreach chain $chains {puts "[lindex $chain 0] [lindex $chain end] [llength $chain]"}
}

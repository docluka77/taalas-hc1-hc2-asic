# Place a non-inverting physical reset tree and preserve every original sink.
# Use the CTS checkpoint and legalize the inserted buffers in a fresh process.
set_thread_count $::env(KV_THREADS)
read_db $::env(KV_START_DB)
set block [ord::get_db_block]
set dbu [$block getDbUnitsPerMicron]
set master [[ord::get_db] findMaster sg13g2_buf_16]
if {$master eq "NULL"} { error "Missing reset buffer master" }
set name $::env(KV_RESET_NET)
set root [$block findNet $name]
if {$root eq "NULL"} {
    set slash [format %c 92]
    set left [format %c 91]
    set right [format %c 93]
    set escaped [string map [list $left $slash$left $right $slash$right] $name]
    set root [$block findNet $escaped]
}
if {$root eq "NULL"} { error "Missing reset net $name" }
set driver_count 0
foreach terminal [$root getITerms] {
    if {[$terminal getIoType] eq "OUTPUT"} { incr driver_count }
}
foreach terminal [$root getBTerms] {
    if {[$terminal getIoType] eq "INPUT"} { incr driver_count }
}
if {$driver_count != 1} { error "Expected one reset driver, found $driver_count" }
set limit 32
set original {}
foreach term [$root getITerms] {
    if {[$term getIoType] eq "INPUT"} { lappend original $term }
}
if {[llength $original] <= $limit} { error "Expected more than $limit sinks" }
set created 0
set child_nets [dict create]

proc term_coordinates {term} {
    set bbox [[$term getInst] getBBox]
    return [list [expr {([$bbox xMin] + [$bbox xMax])/2}] [expr {([$bbox yMin] + [$bbox yMax])/2}]]
}

proc branch_reset {terms} {
    set name "physical_reset_branch_[incr ::created]"
    set net [odb::dbNet_create $::block "${name}_net"]
    set inst [odb::dbInst_create $::block $::master $name]
    set x 0
    set y 0
    foreach term $terms {
        lassign [term_coordinates $term] tx ty
        incr x $tx
        incr y $ty
        $term disconnect
        $term connect $net
    }
    $inst setLocation [expr {$x/[llength $terms]}] [expr {$y/[llength $terms]}]
    $inst setPlacementStatus PLACED
    set input [$inst findITerm A]
    set output [$inst findITerm X]
    $input connect $::root
    $output connect $net
    dict set ::child_nets $input $net
    return $input
}

proc count_reset_sinks {net sinks_name} {
    upvar 1 $sinks_name sinks
    set fanout 0
    foreach term [$net getITerms] {
        if {[$term getIoType] ne "INPUT"} { continue }
        incr fanout
        if {[dict exists $::child_nets $term]} {
            count_reset_sinks [dict get $::child_nets $term] sinks
        } else {
            dict incr sinks $term
        }
    }
    if {$fanout > $::limit} { error "Reset branch fanout is $fanout" }
}

set pending $original
foreach spacing {500 3000 10000 1000000} {
    if {[llength $pending] <= $limit} { break }
    set pitch [expr {$spacing * $dbu}]
    set buckets [dict create]
    foreach term $pending {
        lassign [term_coordinates $term] x y
        set key [list [expr {$x/$pitch}] [expr {$y/$pitch}]]
        dict lappend buckets $key $term
    }
    set pending {}
    dict for {bucket terms} $buckets {
        for {set i 0} {$i < [llength $terms]} {incr i $limit} {
            lappend pending [branch_reset [lrange $terms $i [expr {$i+$limit-1}]]]
        }
    }
}
set found [dict create]
count_reset_sinks $root found
set expected [dict create]
foreach term $original { dict set expected $term 1 }
if {[dict size $found] != [dict size $expected]} { error "Reset terminal count changed" }
dict for {term count} $found {
    if {$count != 1 || ![dict exists $expected $term]} { error "Reset endpoint changed" }
}
global_connect
for {set i 1} {$i <= $created} {incr i} {
    set inst [$block findInst physical_reset_branch_$i]
    foreach supply {VDD VSS} {
        set terminal [$inst findITerm $supply]
        set net [$terminal getNet]
        if {$net eq "NULL" || [$net getName] ne $supply} { error "Missing $supply on [$inst getName]" }
    }
}
puts "KV_RESET_TREE_COVERED root=[$root getName] preserved=[dict size $found] root_fanout=[llength $pending] buffers=$created"
write_db $::env(KV_WORK)/prelegal.odb
puts "KV_RESET_TREE_CHECKPOINT"

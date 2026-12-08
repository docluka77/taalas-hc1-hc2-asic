set count 0
dict for {key size} $targets {
    lassign $key name pin cell
    set i [$block findInst $name]
    if {[[$i getMaster] getName] ne $cell} {error "master mismatch $name"}
    set t [$i findITerm $pin]
    set net [$t getNet]
    if {[[$t getMTerm] getIoType] ne "OUTPUT" || [$net getSigType] ne "SIGNAL"} {
        error "unexpected driver $name/$pin"
    }
    lassign [$t getAvgXY] ok x y
    if {!$ok} {error "missing geometry $name"}
    set id ${stage}_[incr count]
    set buf [odb::dbInst_create $block [[ord::get_db] findMaster sg13g2_buf_$size] $id]
    set stub [odb::dbNet_create $block ${id}_stub]
    $buf setLocation $x $y
    $buf setPlacementStatus PLACED
    $t disconnect
    $t connect $stub
    [$buf findITerm A] connect $stub
    [$buf findITerm X] connect $net
}
puts "SETUP_DRIVERS $count"
if {!$count} {error "no eligible setup drivers"}
global_connect
detailed_placement -max_displacement {400 400}
check_placement
write_db $w/$stage.odb

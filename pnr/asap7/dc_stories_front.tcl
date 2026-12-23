# Technology-independent front end, with explicit SRAM boundaries and no mapping.
set_host_options -max_cores 1
set top taalas_stories260k_top
set rtl $::env(P1_REPO)/rtl_v3
set macros $::env(ASAP7)/verilog
set_app_var target_library {}
set_app_var link_library {*}
set_app_var search_path [concat [list . $rtl $macros $::env(DC_HOME)/libraries/syn] $search_path]
file mkdir WORK
define_design_lib WORK -path ./WORK
puts "P1_FRONT version=[get_app_var sh_product_version] requested=MAC_ROWS4_HEAD_BITS10 mode=TAALAS_STORIES_ASAP7"
# Use the 39-bit interface from synth_stories.sh without adding a second definition.
set fd [open "$::env(P1_REPO)/pnr/asap7/synth_stories.sh" r]
set recipe [read $fd]
close $fd
if {![regexp {(?s)Path\('ram39.sv'\).write_text\("""([^"]+)"""} $recipe -> ram39]} {error "Missing macro interface"}
set fd [open ram39.sv {WRONLY CREAT EXCL}]
puts -nonewline $fd $ram39
close $fd
set paths [list $macros/fakeram_2048x128.sv $macros/fakeram_512x128.sv $macros/fakeram7_256x32.sv [pwd]/ram39.sv]
foreach cell {taalas_sram_secded_ecc taalas_stories_sram taalas_flash_decode_attention taalas_stories260k_top} {
    lappend paths $rtl/$cell.sv
}
if {![analyze -format sverilog -define {TAALAS_STORIES_ASAP7} $paths]} {
    puts "P1_ERROR analyze"
    exit 2
}
puts "P1_ANALYZE_OK"
elaborate $top -parameters {MAC_ROWS=4,HEAD_BITS=10}
set top_name [get_object_name [current_design]]
puts "P1_TOP $top_name"
set linked [link]
puts "P1_LINK $linked"
report_hierarchy > hierarchy.rpt
report_reference -hierarchy > references.rpt
report_resources -hierarchy > resources.rpt
set total 0
set ok 1
set pin_count 0
set stream [open macros.tsv w]
foreach {master count aw dw} {fakeram_2048x128 17 11 128 fakeram_512x128 8 9 128 fakeram7_2048x39 20 11 39 fakeram7_256x32 8 8 32} {
    set insts [get_cells -hierarchical -quiet -filter "ref_name == $master" *]
    set n [sizeof_collection $insts]
    if {$n != $count} {set ok 0}
    incr total $n
    puts "P1_RAM $master count=$n expected=$count"
    foreach_in_collection inst $insts {
        set name [get_object_name $inst]
        set pins [get_pins -of_objects $inst]
        set ni [sizeof_collection [filter_collection $pins "direction == in"]]
        set no [sizeof_collection [filter_collection $pins "direction == out"]]
        if {$ni != $aw+$dw+3 || $no != $dw} {set ok 0}
        incr pin_count [expr {$ni+$no}]
        puts $stream "$master\t$name\t$ni\t$no"
    }
}
close $stream
set nin [sizeof_collection [all_inputs]]
set nout [sizeof_collection [all_outputs]]
puts "P1_COUNTS macros=$total pins=$pin_count top_inputs=$nin top_outputs=$nout"
redirect -file design.rpt {check_design}
if {!$linked || !$ok || $total != 53 || $pin_count != 9174 || $nin != 204 || $nout != 68} {
    puts "P1_ERROR front_inventory"
    exit 3
}
write_file -format ddc -hierarchy -output front.ddc
if {![file exists front.ddc] || [file size front.ddc] == 0} {exit 4}
puts "P1_FRONT_PASS"
exit

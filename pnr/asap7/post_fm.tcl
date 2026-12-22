# Direct comparison. Only the four physical memories have abstract views.
set rtl "$::env(POST_REPO)/rtl_v3"
set mode $::env(POST_MODE)
set netlist_file "$::env(POST_ROUTE)/routed.v"
set cells "$::env(ASAP7)/verilog/asap7_rvt_formality.v"
if {$mode eq "mbist"} {
    set top taalas_sram_mbist_ctrl
    read_sverilog -r "$rtl/$top.sv"
    set_top -parameter {NUM_BANKS=4,ADDR_W=12,DATA_W=16} r:/WORK/$top
} elseif {$mode eq "stories"} {
    set top taalas_stories260k_top
    read_verilog -r macros.v
    foreach file {taalas_sram_secded_ecc taalas_stories_sram taalas_flash_decode_attention taalas_stories260k_top} {
        read_sverilog -r -define TAALAS_STORIES_ASAP7 "$rtl/$file.sv"
    }
    set_top -parameter {MAC_ROWS=4,HEAD_BITS=10} r:/WORK/$top
    read_verilog -i macros.v
} else {error "Unknown design"}
read_verilog -i $netlist_file
read_verilog -i $cells
set_top i:/WORK/$top
if {$mode eq "stories"} {
    foreach m {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32} {
        set_black_box r:/WORK/$m
        set_black_box i:/WORK/$m
    }
}
match
set result [verify]
report_unmatched_points
report_black_boxes
puts "POST_FM_RESULT $top $result"
exit

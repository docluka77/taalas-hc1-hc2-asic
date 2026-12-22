# Run in a new external build directory with ASAP7 and MACRO_PLAN set.
# With MAPPED_V unset only check the physical abstracts. No timing or PDN claim.
set_thread_count 1
set pdk $::env(ASAP7)
set flow $::env(STORIES_FLOW)
set full [info exists ::env(MAPPED_V)]
set masters {fakeram_2048x128 fakeram_512x128 fakeram7_2048x39 fakeram7_256x32}
set fp [open $::env(MACRO_PLAN) r]
set plan [split [string trim [read $fp]] "\n"]
close $fp
if {[llength $plan] != 53} {error "Expected 53 SRAM entries"}

source [file join $flow stories_corners.tcl]
read_lef "$pdk/lef/asap7_tech_1x_201209.lef"
read_lef "$pdk/lef/asap7sc7p5t_28_R_1x_220121a.lef"
foreach m $masters {read_lef "$pdk/lef/$m.lef"}

if {$full} {
    read_verilog $::env(MAPPED_V)
    link_design taalas_stories260k_top
    remove_buffers
} else {
    # Macro clock plus a separate path covering all seven STA-1111 cell types.
    # No functional RAM stimulus. Never export a design checkpoint.
    set fixture [open geometry.v {WRONLY CREAT EXCL}]
    puts $fixture {
module macro_geometry(input clk, a, b, output y);
    wire n1, n2, n3, n4, n5, n6, carry;
    XOR2x1_ASAP7_75t_R   g1 (.A(a),  .B(b), .Y(n1));
    XOR2x2_ASAP7_75t_R   g2 (.A(n1), .B(b), .Y(n2));
    XOR2xp5_ASAP7_75t_R  g3 (.A(n2), .B(b), .Y(n3));
    XNOR2x1_ASAP7_75t_R  g4 (.A(n3), .B(b), .Y(n4));
    XNOR2x2_ASAP7_75t_R  g5 (.A(n4), .B(b), .Y(n5));
    XNOR2xp5_ASAP7_75t_R g6 (.A(n5), .B(b), .Y(n6));
    HAxp5_ASAP7_75t_R    g7 (.A(n6), .B(b), .SN(y), .CON(carry));
    }
    foreach row $plan {
        lassign [split $row "\t"] name master x y ori
        if {$master ni $masters || ![regexp {^[a-zA-Z0-9_.\[\]]+$} $name]} {error "Bad macro $row"}
        puts $fixture "$master \\$name (.clk(clk));"
    }
    puts $fixture "endmodule"
    close $fixture
    read_verilog geometry.v
    link_design macro_geometry
}

source [file join $flow stories.sdc]
initialize_floorplan -die_area {0 0 1080 1080} -core_area {10.8 10.8 1069.2 1069.2} -site asap7sc7p5t
source "$pdk/openRoad/make_tracks.tcl"
set block [ord::get_db_block]
set tech [ord::get_db_tech]
if {[$tech getDbUnitsPerMicron] != 1000} {error "Expected 1 nm DBU"}
set grid [$block findTrackGrid [$tech findLayer M4]]
set tracks [dict create]
foreach ty [$grid getGridY] {dict set tracks $ty 1}
if {![dict size $tracks]} {error "M4 tracks missing"}
set macros [dict create]
foreach inst [$block getInsts] {
    if {![[$inst getMaster] isBlock]} {continue}
    regsub -all {\\} [$inst getName] "" clean
    if {[dict exists $macros $clean]} {error "Ambiguous block $clean"}
    dict set macros $clean $inst
}
if {[dict size $macros] != 53} {error "Expected 53 block instances"}
set ordered {}
foreach row $plan {
    lassign [split $row "\t"] name master x y ori
    set inst [dict get $macros $name]
    dict unset macros $name
    if {[[$inst getMaster] getName] ne $master || $ori ni {R0 MY}} {error "Invalid master or orientation $name"}
    $inst setOrient $ori
    $inst setLocation $x $y
    $inst setPlacementStatus FIRM
    if {[$inst getLocation] ne [list $x $y] || [$inst getOrient] ne $ori} {error "Placement mismatch $name"}
    lappend ordered $inst
}
if {$full} {
    source "$pdk/setRC.tcl"
    cut_rows -halo_width_x 2.16 -halo_width_y 2.16
    place_pins -hor_layers M4 -ver_layers M5
    tapcell -distance 25 -tapcell_master TAPCELL_ASAP7_75t_R -endcap_master TAPCELL_ASAP7_75t_R -halo_width_x 2.16 -halo_width_y 2.16
}
source "$pdk/openRoad/pdn/global_connect.tcl"
global_connect
set pg 0
set signals 0
set misses 0
set bad_macros 0
foreach inst $ordered {
    set bad 0
    foreach term [$inst getITerms] {
        set pin [$term getMTerm]
        set name [$pin getName]
        if {$name in {VDD VSS}} {
            set net [$term getNet]
            if {$net eq "NULL" || [$net getName] ne $name} {error "Supply mismatch [$inst getName]/$name"}
            incr pg
        } else {
            lassign [$term getAvgXY] ok tx ty
            if {!$ok} {error "Missing physical pin [$inst getName]/$name"}
            if {![dict exists $tracks $ty]} {incr misses; set bad 1}
            incr signals
        }
    }
    incr bad_macros $bad
}
puts "SRAM_CHECK full=$full macros=[llength $ordered] signals=$signals pg=$pg off_track=$misses off_track_macros=$bad_macros"
if {$signals != 9174 || $pg != 106 || $misses != 0} {error "SRAM geometry or PG check failed"}
if {$full} {
    source "$pdk/openRoad/pdn/grid_strategy-M1-M2-M5-M6.tcl"
    pdngen
    write_db floorplan_pdn.odb
    puts "STORIES_FLOORPLAN_PDN_SAVED"
} else {
    foreach kind {max min} {
        set paths [find_timing_paths -from [get_ports a] -to [get_ports y] -path_delay $kind -corner $c]
        if {![llength $paths]} {error "Missing probe path ($kind) at $c"}
        puts "PROBE_PATH corner=$c type=$kind"
        report_checks -from [get_ports a] -to [get_ports y] -path_delay $kind -corner $c -digits 3
    }
    puts "STORIES_MACRO_GEOMETRY_PASS"
}

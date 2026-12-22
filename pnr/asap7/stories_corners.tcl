# Use a fresh process per RVT corner. SS/TT and FF SIMPLE do not have
# identical conditional arcs. Never merge them into the same timing graph.
set c $::env(STORIES_CORNER)
if {$c ni {ss tt ff}} {error "STORIES_CORNER must be ss, tt or ff"}
define_corners $c
set suffix [string toupper $c]
foreach {group release} {SIMPLE 211120 INVBUF 220122 AO 211120 OA 211120 SEQ 220123} {
    if {$c eq "ff" && $group eq "SIMPLE"} {set release 250407}
    set lib "$pdk/lib/NLDM/asap7sc7p5t_${group}_RVT_${suffix}_nldm_${release}.lib"
    if {![file isfile $lib]} {append lib .gz}
    read_liberty -corner $c $lib
}
# All corners share the very same 0.70 V / 25 C SRAM views.
foreach master $masters {
    read_liberty -corner $c "$pdk/lib/NLDM/$master.lib"
}
puts "STORIES_VIEWS corner=$c rvt=5 nominal_sram=[llength $masters]"
report_units

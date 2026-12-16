# Dispatch and guard tests. Real DB commands are exercised separately in the SRAM pilot.
set ::env(SCRIPTS) [file normalize [file dirname [info script]]]
set tmp [file join $::env(TMPDIR) trial_[pid]]
file mkdir $tmp
set w $tmp
set expected 118
set bits 10
proc all_clocks {} {return core}
proc set_propagated_clock {args} {}
proc set_routing_layers {args} {}
proc read_global_route_segments {args} {lappend ::calls segments}
proc estimate_parasitics {args} {lappend ::calls estimate}
proc read_spef {args} {lappend ::calls spef}
proc design_is_routed {args} {return $::routed}
proc run_case {start rail} {
    set ::env(START) $start
    set ::stage power_$rail
    set ::calls {}
    uplevel #0 {source [file join $::env(SCRIPTS) power_stage.tcl]}
}
rename source real_source
proc source {path} {
    if {[file tail $path] eq "power_stage.tcl"} {uplevel 1 [list real_source $path]}
}
proc stories_power {args} {lappend ::calls power}
proc stories_activity {args} {lappend ::calls activity}
proc stories_grid {args} {lappend ::calls [lindex $args end]}
set routed 1
close [open $w/drc.rpt w]
run_case route_global VDD
if {$calls ne {segments estimate activity power VDD}} {error $calls}
run_case route_detail VSS
if {$calls ne {spef activity power VSS}} {error $calls}
if {![catch {run_case route_global VXX}]} {error "accepted missing rail"}
if {![catch {run_case handshake VDD}]} {error "accepted unrouted checkpoint"}
set routed 0
if {![catch {run_case route_detail VDD}]} {error "accepted open nets"}
set routed 1
set f [open $w/drc.rpt w]
puts $f "dirty"
close $f
if {![catch {run_case route_detail VDD}]} {error "accepted markers"}
file delete $w/drc.rpt
file delete $w
puts POWER_DISPATCH_PASS

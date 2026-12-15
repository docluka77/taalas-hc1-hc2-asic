# Exercise dispatch without allocating a large routing database.
set dir [file dirname [info script]]
set ::env(SCRIPTS) [file normalize $dir]
set stage route_global
set w [pwd]
set inputs {}
for {set i 0} {$i<148} {incr i} {lappend inputs cfg_$i}
proc get_full_name {x} {return $x}
proc all_clocks {} {return core}
proc unknown {command args} {lappend ::calls $command}
rename exit saved_exit
proc exit {} {error EXPORTED}
set calls {}
set ::env(START) handshake
if {![catch {source [file join $dir clock.tcl]} reason] || $reason ne "EXPORTED"} {error "failed export $reason"}
foreach name {global_route write_db write_global_route_segments} {
    if {$name ni $calls} {error "missing $name"}
}
if {"estimate_parasitics" in $calls} {error "unexpected STA during routing"}
set ::env(START) route_global
set calls {}
# Stop once execution enters timing. The actual clocks and design are
# separately checked in the real OpenROAD run.
proc report_checks {args} {error REPORT}
if {![catch {source [file join $dir clock.tcl]} reason] || $reason ne "REPORT"} {error "failed reload $reason"}
if {"global_route" in $calls || "write_db" in $calls || "read_global_route_segments" ni $calls ||
    [lsearch $calls estimate_parasitics] <= [lsearch $calls read_global_route_segments]} {error "wrong replay sequence"}
puts GLOBAL_RESTART_DISPATCH_PASS
rename exit {}
rename saved_exit exit

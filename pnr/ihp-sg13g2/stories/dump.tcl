# Export connectivity from an ODB checkpoint without relying on net names
# remaining stable across resizing. Keep disconnected signal terminals.
proc net_name {term} {
    set net [$term getNet]
    if {$net eq "NULL"} {return ""}
    return [$net getName]
}
set out [open [file join $w "$::env(START).pins.tsv"] w]
set block [ord::get_db_block]
foreach port [$block getBTerms] {
    if {[$port getSigType] in {POWER GROUND}} {continue}
    puts $out [join [list P [$port getName] [$port getIoType] [net_name $port]] "\t"]
}
foreach inst [$block getInsts] {
    set row [list I [$inst getName] [[$inst getMaster] getName]]
    foreach term [$inst getITerms] {
        set pin [$term getMTerm]
        if {[$pin getSigType] in {POWER GROUND}} {continue}
        lappend row [$pin getName] [net_name $term]
    }
    puts $out [join $row "\t"]
}
close $out
# Export actual pin coordinates for placement diagnostics. Keep these
# separate from the connectivity signature consumed by graph.py.
if {$::env(START) eq "handshake" && [file exists $w/handshake.ss.max.rpt]} {
    set report [open $w/handshake.ss.max.rpt r]
    set names {}
    while {[gets $report line]>=0} {
        if {[regexp {[\^v] (\w+)/\w+ \((sg13g2_\w+)\)} $line -> name]} {
            dict set names $name 1
        }
    }
    close $report
    set pins [open $w/handshake.critical.tsv w]
    puts $pins "cell\tmaster\tpin\tdirection\tnet\tx_dbu\ty_dbu"
    foreach name [dict keys $names] {
        set i [$block findInst $name]
        if {$i eq "NULL"} {continue}
        foreach t [$i getITerms] {
            set pin [$t getMTerm]
            if {[$pin getSigType] in {POWER GROUND}} {continue}
            lassign [$t getAvgXY] ok x y
            if {!$ok} {continue}
            puts $pins [join [list $name [[$i getMaster] getName] [$pin getName] \
                               [$pin getIoType] [net_name $t] $x $y] "\t"]
        }
    }
    close $pins
}

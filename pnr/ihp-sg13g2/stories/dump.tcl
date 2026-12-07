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

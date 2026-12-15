# Exercise the output-side branch walk using a mock buffered port.
source [file join [file dirname [info script]] ready_branch.tcl]
proc dbnet {name op} {
    switch -- $op {
        getSigType {return SIGNAL}
        getWire {return NULL}
        getSWires {return {}}
        getBTerms {if {$name eq "out"} {return port};return {}}
        getITerms {return [dict get $::connections $name]}
    }
}
proc term {name op args} {
    switch -- $op {
        getMTerm - getInst - getMaster {return $name}
        getIoType {return OUTPUT}
        getName {if {$name eq "X"} {return X};return [dict get $::masters $name]}
        findITerm {return [dict get $::parents $name]}
        getNet {return [dict get $::nets $name]}
    }
}
foreach n {out inner root} {interp alias {} $n {} dbnet $n}
foreach n {buf0 buf1 inv pin0 pin1} {interp alias {} $n {} term $n}
proc X {op} {if {$op eq "getName"} {return X};return OUTPUT}
foreach n {buf0 buf1 inv} {
    interp alias {} o$n {} output_pin $n
}
proc output_pin {n op} {
    if {$op eq "getInst"} {return $n}
    if {$op eq "getMTerm"} {return X}
}
set connections {out obuf0 inner obuf1 root oinv}
set masters {buf0 sg13g2_buf_16 buf1 sg13g2_buf_8 inv sg13g2_inv_1}
set parents {buf0 pin0 buf1 pin1}
set nets {pin0 inner pin1 root}
if {[ready_source out] ne "root oinv 2"} {error "failed buffer tracing"}
dict set masters buf1 sg13g2_inv_2
if {[ready_source out] ne "inner obuf1 1"} {error "bypassed inversion"}
dict set masters buf1 sg13g2_buf_8
dict set nets pin1 out
if {![catch {ready_source out}]} {error "cycle not detected"}
dict set connections inner {obuf0 obuf1}
if {![catch {ready_source out}]} {error "ambiguous driver"}
puts READY_BRANCH_PASS


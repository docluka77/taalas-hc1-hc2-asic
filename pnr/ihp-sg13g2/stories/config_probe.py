"""Emit one OpenROAD check after spread_db. Use nominal VIEWS/setRC.tcl."""
from pathlib import Path
import sys
import json
from hashlib import sha256

m,pd,out=map(lambda x: Path(x).resolve(),sys.argv[1:])
inputs=json.loads((pd/'spread_db.inputs.json').read_text())
for fn,expected in inputs['mapped'].items():
    if sha256((m/fn).read_bytes()).hexdigest()!=expected:
        raise ValueError('wrong placement inputs')
if 'STORIES_STAGE_OK 10 spread_db' not in (pd/'spread_db.log').read_text():
    raise ValueError('missing placement receipt')
s=(m/'slow_1p08V_125C.tcl').read_text()
t=s[:s.index('read_verilog')]+f"read_db {{{pd/'repair.odb'}}}\n"
t+=s[s.index('create_clock'):s.index('check_setup')]
t+="""
source $::env(VIEWS)/setRC.tcl
set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
check_placement
estimate_parasitics -placement
set host [get_ports cfg_addr_i*]
set addr {}
set port {}
set sink {}
set targets [dict create]
foreach x $host {
    if {[get_full_name $x] eq {cfg_addr_i[11]}} {lappend port $x}
}
foreach x [get_pins -hierarchical *A_ADDR*] {
    set pin [get_full_name $x]
    if {$pin eq {rows[0].weights.depth[0].width_bank[3].narrow.ram/ram/A_ADDR[6]}} {
        lappend sink $x
    }
    # OpenSTA matches instance names too, including boundary_A_ADDR_*/A.
    if {![string match */ram/A_ADDR* $pin]} {continue}
    lappend addr $x
    dict incr targets [file dirname $pin]
}
puts "BUS_COUNTS ports=[llength $host] pins=[llength $addr] macros=[dict size $targets]"
if {[llength $host]!=16 || [dict size $targets]!=118} {error "incomplete bus"}
dict for {inst n} $targets {
    if {$n!=12 && $n!=13} {error "incomplete address pins $inst"}
}
if {[llength $port]!=1 || [llength $sink]!=1} {error "unresolved address pins"}
puts DIRECT_CHECK
report_checks -from $port -to $sink -path_delay max -digits 5
puts BUS_DIRECT
report_checks -from $host -to $addr -path_delay max -digits 5
puts BUS_TO_SRAM
report_checks -to $addr -path_delay max -digits 5
puts BUS_FROM_HOST
report_checks -from $host -path_delay max -digits 5
puts TO_SRAM
report_checks -to $sink -path_delay max -digits 5
puts FROM_HOST
report_checks -from $port -path_delay max -digits 5
puts FULL_SETUP
report_checks -path_delay max -digits 5
puts FULL_HOLD
report_checks -path_delay min -digits 5
report_tns -digits 5
puts CFG_STA_FINISHED
exit
"""
with out.open('x') as f:
    f.write(t)

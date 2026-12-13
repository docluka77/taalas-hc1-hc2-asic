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
set port [get_ports {cfg_addr_i[11]}]
set sink [get_pins {rows[0].weights.depth[0].width_bank[3].narrow.ram/ram/A_ADDR[6]}]
if {[llength $port]!=1 || [llength $sink]!=1} {error "unresolved address pins"}
puts DIRECT_CHECK
report_checks -from $port -to $sink -path_delay max -digits 5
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

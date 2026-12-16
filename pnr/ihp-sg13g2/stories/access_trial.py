"""Small SRAM escape test. Preserve SG13G2 track phase, use one IO per signal.
Optional core PDN, no neighboring logic. This is a routing experiment, not a full-chip check.
"""
from pathlib import Path
import re
import argparse
from track_pins import signals, misses

def build(views, kind, orient, dx, trace=None, instance=None):
    if any(Path(x).exists() for x in ['pilot.v','pilot.tcl','pilot.def','pilot.rpt','activity.tsv']):
        raise ValueError('run from a fresh directory')
    if (trace is None)!=(instance is None) or dx % 5 or abs(dx)>240:
        raise ValueError('set both --trace and --instance, use 5 nm grid within half a track')
    if trace:
        from check_power import activity
        activity(trace)
        prefix=instance+'/ram/'
        lines=[r[len(prefix):] for r in (trace/'activity.tsv').read_text().splitlines() if r.startswith(prefix)]
        if len(lines)!=(47 if kind=='narrow' else 80):
            raise ValueError('wrong SRAM pin coverage')
        Path('activity.tsv').write_text('\n'.join(lines)+'\n')
    master = 'RM_IHPSG13_1P_' + ('8192x32_c4' if kind == 'wide' else '4096x16_c3_bm_bist')
    lef = (views / (master + '.lef')).read_text()
    pins = signals(lef)
    left, bottom = {('wide','R0'):(449920,7996510), ('narrow','R0'):(240140,1192510),
                    ('narrow','R180'):(240820,234910)}[kind,orient]
    x = 67200 + left % 3360 + dx
    y = 79930 if trace else 67200 + bottom % 3360
    margin=20 if trace else 5
    wid = 1520160 if kind == 'wide' else 416640
    H, W = 756, (1680 if kind == 'wide' else 560)
    ports, wires, connections, commands = [], [], [], []
    allpins = {}
    for name, (l, r) in pins.items():
        base = name.split('[')[0]
        if base not in allpins:
            allpins[base] = []
        match = re.search(r'PIN ' + re.escape(name) + r'\s+DIRECTION (\w+)', lef)
        port = 'p' + str(len(ports))
        ports.append(port)
        wires.append(match[1].lower() + ' ' + port + ';')
        num = int(name.split('[')[-1][:-1]) if '[' in name else 0
        center = (l+r)//2
        xx = x + (center if orient == 'R0' else wid-center)
        allpins[base].append((num,port))
        commands.append((xx, port))
    for base, entry in allpins.items():
        connections.append('.'+base+'({'+','.join(p for _, p in sorted(entry, reverse=True))+'})')
    Path('pilot.v').write_text('module pilot('+','.join(ports)+');\n'+'\n'.join(wires)+
        '\n'+master+' ram('+',\n'.join(connections)+');\nendmodule\n')
    with open('pilot.tcl','w') as f:
        def say(s):
            print(s, file=f)
        say('set v $::env(VIEWS)')
        if trace:
            say('define_corners tt')
        say('read_lef $v/sg13g2_tech.lef')
        corner = '-corner tt ' if trace else ''
        for cell in ['sg13g2_stdcell', master]:
            say(f'read_liberty {corner}$v/{cell}_typ_1p20V_25C.lib')
            say(f'read_lef $v/{cell}.lef')
        say('read_verilog pilot.v\nlink_design pilot')
        say(f'initialize_floorplan -die_area {{0 0 {W} {H}}} -core_area {{{margin} {margin} {W-margin} {H-margin}}} -site CoreSite')
        say('source $v/make_tracks.tcl\nset b [ord::get_db_block]\nset i [$b findInst ram]')
        say(f'$i setOrient {orient}\n$i setLocation [ord::microns_to_dbu {x/1000}] [ord::microns_to_dbu {y/1000}]\n$i setPlacementStatus FIRM')
        say('puts "ORIGIN [$i getLocation] [$i getOrient]"')
        say('set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2')
        prev = 0
        for xx, name in sorted(commands):
            xp = max(prev+480, round(xx/480)*480)
            prev = xp
            yp = 0.6 if orient=='R0' else H-0.6
            say(f'place_pin -pin_name {name} -layer Metal2 -location {{{xp/1000} {yp}}} -pin_size {{0.2 1.2}}')
        if trace:
            say('''set stage pdn
set expected 1
set w [pwd]
set srams MASTER
create_clock -name core -period 20 [get_ports CLOCK]
source $v/setRC.tcl
source $::env(SCRIPTS)/stages.tcl'''.replace('MASTER',master).replace('CLOCK',allpins['A_CLK'][0][1]))
        say('global_route -guide_file pilot.guide -congestion_iterations 12')
        say('detailed_route -output_drc pilot.rpt -droute_end_iter 8 -verbose 1')
        say('puts "PILOT_ROUTED [design_is_routed -verbose] [file size pilot.rpt]"')
        say('write_def pilot.def')
        if trace:
            say('''if {![design_is_routed -verbose] || [file size pilot.rpt]} {error "require clean DRT"}
define_process_corner -ext_model_index 0 rc_nominal
extract_parasitics -ext_model_file $v/IHP_rcx_patterns.rules
write_spef pilot.spef
read_spef -corner tt pilot.spef
report_parasitic_annotation -report_unannotated > annotation.rpt
source $::env(SCRIPTS)/power_reports.tcl
source $::env(SCRIPTS)/grid_eval.tcl
set_power_activity -input -activity 0.0 -duty 0
set f [open activity.tsv r]
set n 0
while {[gets $f row]>=0} {
    lassign [split $row "\\t"] pin rate duty
    set obj [sta::find_pin ram/$pin]
    if {$obj eq "NULL"} {error "missing pin $pin"}
    set_power_activity -pins [list $obj] -activity $rate -duty $duty
    incr n
}
close $f
puts "PILOT_ACTIVITY $n"
stories_power pilot tt 1
foreach net {VDD VSS} {stories_grid pilot $net}''')
        say('exit')
    print('PILOT_INPUT', kind, orient, dx, len(pins), len(misses(pins,orient,x,x+wid,0,480)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('views',type=Path)
    parser.add_argument('kind',choices=['narrow','wide'])
    parser.add_argument('orient',choices=['R0','R180'])
    parser.add_argument('dx',type=int)
    parser.add_argument('--trace',type=Path)
    parser.add_argument('--instance')
    build(**vars(parser.parse_args()))

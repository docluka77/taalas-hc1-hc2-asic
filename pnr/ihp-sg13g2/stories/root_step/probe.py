"""Compare complete mapped Stories tops with the same slow-corner constraints."""
import hashlib
import json
from pathlib import Path
import re
import sys

SS = 'slow_1p08V_125C'
TOP = 'taalas_stories260k_top.sv'


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def registers(net):
    pins = {}
    instance = None
    with net.open() as src:
        for line in src:
            if line.startswith('  sg13g2_'):
                instance = line.split()[1]
            if '.Q(' in line:
                m = re.match(r'\s*\.Q\((.+)\),?$',line)
                if m and instance:
                    pins[instance] = m[1]
    return pins


def prepare(out, maps):
    out.mkdir()
    constraints = None
    for label, root in maps.items():
        base = (root/(SS+'.tcl')).read_text().split('check_setup -verbose')[0]
        if constraints is not None:
            require(constraints == base, 'constraint or library mismatch')
        constraints = base
        for f in ('boundary.v','isolated.v'):
            base = base.replace('read_verilog '+f, 'read_verilog {'+str(root/f)+'}')
        names = registers(root/'mapped.v')
        for key in ('root','remainder'):
            cells = [k+'/D' for k,v in names.items() if v.startswith(key+'[')]
            require(len(cells)>=31, f'{label} {key} has {len(cells)} endpoints')
            base += f'puts BEGIN_{key}\nset ends [get_pins {{{" ".join(cells)}}}]\n'
            base += 'if {[llength $ends] != '+str(len(cells))+'} {error "missing pins"}\n'
            base += 'report_checks -path_delay max -to $ends -digits 5 -fields {slew capacitance}\n'
        base += 'puts BEGIN_top\nreport_checks -path_delay max -digits 5\nputs PROBE_OK\nexit\n'
        (out/(label+'.tcl')).write_text(base)


def collect(out, maps):
    results = {}
    specs = []
    for label,root in maps.items():
        info = json.loads((root/'ppa.json').read_text())
        require(hashlib.sha256((root/'mapped.v').read_bytes()).hexdigest()==info['netlist_sha256'],
                'mapped netlist differs from timing run')
        specs.append({k:info[k] for k in ('rows','bits','period_ns','output_load_ff','macro_counts')})
        specs[-1]['shared_inputs']={k:v for k,v in info['inputs'].items() if k!=TOP}
        text = (out/(label+'.log')).read_text()
        require('PROBE_OK' in text and 'Error:' not in text, 'incomplete STA')
        names = registers(root/'mapped.v')
        paths = {}
        for part in text.split('BEGIN_')[1:]:
            name = part.splitlines()[0].strip()
            start = re.search(r'Startpoint: (\S+)',part)[1]
            end = re.search(r'Endpoint: (\S+)',part)[1]
            slack = float(re.search(r'([-+.\d]+)\s+slack \(',part)[1])
            paths[name] = dict(start=names.get(start,start),end=names.get(end,end),slack_ns=slack)
        require(set(paths)=={'top','root','remainder'},'missing group')
        require(abs(paths['top']['slack_ns']-info['timing'][SS]['setup_ns'])<.00011,'top slack mismatch')
        results[label] = dict(top_sha256=info['inputs'][TOP], paths=paths,
            area_mm2={k:info[k] for k in ('logic_mm2','macro_mm2','total_mm2')},
            corners={k:{f:x[f] for f in ('setup_ns','hold_ns','setup_tns_ns',
                'slew_violations','capacitance_violations')} for k,x in info['timing'].items()})
    require(specs[0]==specs[1], 'map configuration changed')
    require(results['old']['top_sha256']!=results['new']['top_sha256'],'same design')
    print(json.dumps(results,indent=2))


if __name__=='__main__':
    op,work,old,new=sys.argv[1:]
    roots=dict(old=Path(old).resolve(),new=Path(new).resolve())
    {'prepare':prepare,'collect':collect}[op](Path(work),roots)

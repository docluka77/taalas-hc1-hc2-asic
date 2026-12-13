"""Run after legal_db or spread_db and before CTS. Use one fresh OpenROAD per design."""
from pathlib import Path
import json
import re
import sys
from probe import prepare, registers, require
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from verify import digest


def make_scripts(work,maps,routes,checkpoint):
    stages = ('floor','pdn','place','legal_db')
    if checkpoint == 'repair':
        stages += ('repair','spread_db')
    prepare(work,maps)
    manifest={}
    for name,m in maps.items():
        pd=routes[name]
        report=json.loads((pd/'floor.inputs.json').read_text())
        for filename,expected in report['mapped'].items():
            require(digest(m/filename)==expected,'floorplan and map inputs differ')
        for stage in stages:
            require('STORIES_STAGE_OK 10 '+stage in (pd/(stage+'.log')).read_text(),stage)
            require((pd/(stage+'.inputs.json')).read_bytes()==(pd/'floor.inputs.json').read_bytes(),
                    'stage inputs differ')
        db=pd/(checkpoint+'.odb')
        manifest[name]=dict(database=digest(db),inputs=report['mapped'])
        s=(work/(name+'.tcl')).read_text()
        commands=s[:s.index('read_verilog')]+f'read_db {{{db}}}\n'
        commands+=s[s.index('create_clock'):s.index('puts BEGIN_root')]
        commands+='''source $::env(VIEWS)/setRC.tcl
set_routing_layers -signal Metal2-Metal5 -clock Metal3-Metal5
check_placement
estimate_parasitics -placement
'''
        commands+=s[s.index('puts BEGIN_root'):s.index('puts PROBE_OK')]
        commands+='''puts BEGIN_hold
report_checks -path_delay min -digits 5
report_tns -digits 5
puts PLACED_OK
exit
'''
        (work/(name+'.placed.tcl')).write_text(commands)
    (work/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')


def read(work,maps,routes,checkpoint):
    manifest=json.loads((work/'manifest.json').read_text())
    result={}
    for name,m in maps.items():
        pd=routes[name]
        require(digest(pd/(checkpoint+'.odb'))==manifest[name]['database'],'database changed')
        require(digest(m/'inputs.json')==manifest[name]['inputs']['inputs.json'],'map changed')
        require(digest(m/'mapped.v')==json.loads((m/'ppa.json').read_text())['netlist_sha256'],
                'register map changed')
        log=(work/(name+'.placed.log')).read_text()
        require('PLACED_OK' in log and '[ERROR' not in log,'incomplete placement report')
        names=registers(m/'mapped.v')
        paths={}
        for part in log.split('BEGIN_')[1:]:
            key=part.splitlines()[0].strip()
            start=re.search(r'Startpoint: (\S+)',part)[1]
            end=re.search(r'Endpoint: (\S+)',part)[1]
            slack=float(re.search(r'([-+.\d]+)\s+slack \(',part)[1])
            paths[key]=dict(start=names.get(start,start),end=names.get(end,end),slack_ns=slack)
        require(set(paths)=={'top','root','remainder','hold'},'missing path group')
        stage='legal_db' if checkpoint=='legal' else 'spread_db'
        hpwl=float(re.search(r'legalized HPWL\s+([\d.]+)',(pd/(stage+'.log')).read_text())[1])
        tns=re.search(r'^tns(?: max)?\s+([-+.\d]+)',log,re.M | re.I)
        require(tns is not None,'no TNS')
        result[name]=dict(paths=paths,hpwl_um=hpwl,setup_tns_ns=float(tns[1]),
                          checkpoint=checkpoint,odb_sha256=manifest[name]['database'])
    print(json.dumps(result,indent=2))


if __name__=='__main__':
    op,work,old,new,oldpd,newpd,*extra=sys.argv[1:]
    checkpoint, = extra or ['legal']
    require(checkpoint in ('legal','repair'),'unknown checkpoint')
    maps=dict(old=Path(old).resolve(),new=Path(new).resolve())
    routes=dict(old=Path(oldpd).resolve(),new=Path(newpd).resolve())
    {'prepare':make_scripts,'collect':read}[op](Path(work),maps,routes,checkpoint)

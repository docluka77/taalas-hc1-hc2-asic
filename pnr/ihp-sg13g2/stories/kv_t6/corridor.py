"""Hold the two-bank test fixture still while importing 94 physical leaf cells."""
from pathlib import Path
import json,re,sys,argparse,hashlib
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from pair_access.generate import generate, X0, window
from pair_access.measure import (digest,require,connections,spef,arrivals,coverage,power,rail)
from kv_t6.plan import slots

def moves_by_instance(plan,origin=X0):
    require(digest(plan/'moves.tsv')==json.loads((plan/'plan.json').read_text())['plan_sha256'],'stale plan')
    result={}
    for line in (plan/'moves.tsv').read_text().splitlines():
        name,t,x,y,o,st,nx,ny,no,key=line.split()
        if key=='macro':bank=name.replace('\\','')
        require((bank,key) not in result,'duplicate move')
        result[bank,key]=(name,t,(int(x)-origin,int(y),o),(int(nx)-origin,int(ny),no))
    require(len(result)==3072,'need all 64 banks with 47 signal leaves each')
    return result

def build(views,floor,trace,plan,variant,hotspot=False):
    _,origin,_=window(hotspot)
    generate(views,floor,trace,False,4,variant in ('phase','t6'),hotspot=hotspot)
    moves=moves_by_instance(plan,origin)
    geo=json.loads(Path('geometry.json').read_text())
    v=Path('kv.v').read_text()
    tcl=Path('place.tcl').read_text()
    if variant in ('phase','t6'):
        for b in geo['macros']:
            bank=b['instance']
            old=b['x_nm']
            adjusted=moves[bank,'macro'][-1][0]+origin
            require(abs(adjusted-old)==480,'phase must be unchanged')
            initial=old-b['dx_nm']
            before=f"$i setLocation {old-origin} {b['y_nm']}"
            require(tcl.count(before)==1,'bad macro command')
            tcl=tcl.replace(before,f"$i setLocation {adjusted-origin} {b['y_nm']}")
            b.update(x_nm=adjusted,dx_nm=adjusted-initial)
    fixed={}
    sources={}
    for line in Path('trace.tsv').read_text().splitlines():
        pin,endpoint,_,_=line.split()
        tag,p=pin.split('/')
        i=int(tag[-1])
        bank=geo['macros'][i]
        name,t,before,after=moves[bank['instance'],p]
        require(t.startswith('sg13g2_buf_'),'unexpected master')
        cell=endpoint.split('/')[0]
        require(cell not in fixed,'duplicate direct leaf')
        fixed[cell]=(t,*(after if variant in ('rows','t6') else before))
        sources[cell]=dict(instance=name,pin=pin)
        v,count=re.subn(r'^sg13g2_buf_2 '+cell+r' ',t+' '+cell+' ',v,flags=re.M)
        require(count==1,'leaf name')
    require(len(fixed)==94,'lost live pins')
    # Test and clock loads keep a common, disjoint set of four rows per bank.
    # The fixture is intentionally synthetic beyond the first active leaf.
    rows={i:[3780*(242+k if i==0 else 301-k) for k in range(4)] for i in range(2)}
    occupied={y:set() for ys in rows.values() for y in ys}
    widths={n:round(float(w)*1000) for n,w in re.findall(r'(?ms)^MACRO (sg13g2_buf_\d+)\s+CLASS CORE ;.*?^  SIZE ([.\d]+) BY 3.78 ;', (views/'sg13g2_stdcell.lef').read_text())}
    require(widths['sg13g2_buf_2']==2400,'bad LEF')
    for bank in geo['macros']:
        for (name,pin),(_,master,old,new) in moves.items():
            if name!=bank['instance'] or pin=='macro':continue
            for x,y,_ in (old,new):
                if y in occupied:occupied[y].update(range(x,x+widths[master],480))
    def place(m):
        cell,i,num,x=m.groups()
        if cell not in fixed:
            y=rows[int(i)][int(num)%4]
            xx=slots(24960,579840,2400,occupied[y],int(x)+1200)
            require(xx is not None,'fixture row full')
            occupied[y].update(range(xx,xx+2400,480))
            fixed[cell]=('sg13g2_buf_2',xx,y,'R0' if (y//3780)%2 else 'MX')
        _,x,y,o=fixed[cell]
        return f'set c [$block findInst {cell}]\n$c setOrient {o}\n$c setLocation {x} {y}\n$c setPlacementStatus PLACED'
    tcl,n=re.subn(r'set c \[\$block findInst (b([01])_(\d+))\]\n\$c setLocation (\d+) \d+\n\$c setPlacementStatus PLACED',place,tcl)
    require(n==len(fixed)==228,'placement lost')
    Path('kv.v').write_text(v)
    Path('place.tcl').write_text(tcl)
    geo.update(variant=variant,netlist_sha256=digest(Path('kv.v')),plan_sha256=digest(plan/'moves.tsv'),
               fixture_sha256=hashlib.sha256(json.dumps({k:v for k,v in fixed.items() if k not in sources},sort_keys=True).encode()).hexdigest())
    Path('geometry.json').write_text(json.dumps(geo,indent=2))
    Path('targets.json').write_text(json.dumps(dict(cells=fixed,sources=sources),indent=2))

def read_case(root):
    g=json.loads((root/'geometry.json').read_text())
    group,origin,crop=window(g['macros'][0]['instance'].startswith('kv_group[1].'))
    require(len(g['macros'])==2,'expected two SRAMs')
    for bank,(idx,x,y,o) in zip(g['macros'],crop):
        name=f'kv_group[{group}].cache.depth[0].width_bank[{idx}].narrow.ram/ram'
        require(bank['instance']==name and (bank['x_nm']-bank['dx_nm'],bank['y_nm'],bank['orient'])==(x,y,o),
                'inconsistent crop')
    targets=json.loads((root/'targets.json').read_text())
    for key,file in [('netlist_sha256','kv.v'),('activity_sha256','trace.tsv')]:
        require(g[key]==digest(root/file),'fixture mismatch')
    raw=(root/'run.log').read_text()
    de=(root/'kv.def').read_text()
    require('UNITS DISTANCE MICRONS 1000' in de,'DEF units')
    mac=re.findall(r'(?m)^\s*- bank([01]) RM_IHPSG13_1P_4096x16_c3_bm_bist \+ FIXED \( (\d+) (\d+) \) ([SN]) ;$',de)
    require(len(mac)==2 and len(set(i for i,*_ in mac))==2,'macro pair')
    for i,x,y,o in mac:
        b=g['macros'][int(i)]
        require([int(x)+origin,int(y),{'N':'R0','S':'R180'}[o]]==[b['x_nm'],b['y_nm'],b['orient']],'macro moved')
    cells=re.findall(r'(?m)^\s*- (b[01]_\d+) (sg13g2_buf_\d+) \+ PLACED \( (\d+) (\d+) \) (\w+) ;$',de)
    got={n:[m,int(x),int(y),dict(N='R0',FS='MX')[orient]] for n,m,x,y,orient in cells}
    require(len(cells)==len(got)==228 and got==targets['cells'],'leaf displacement or master mismatch')
    v=(root/'kv.v').read_text()
    masters=re.findall(r'(?m)^(sg13g2_buf_\d+) (b[01]_\d+) ',v)
    require(len(masters)==228 and {n:m for m,n in masters}=={n:a[0] for n,a in got.items()},'netlist masters')
    # A/X connectivity is common to all sizes. Only normalize after checking masters.
    expected=connections(re.sub(r'(?m)^sg13g2_buf_\d+ ', 'sg13g2_buf_2 ',v))
    caps=spef((root/'kv.spef').read_text(),expected)
    coverage((root/'annotation.rpt').read_text())
    drc=[int(n) for n in re.findall(r'DRT-0199\]\s+Number of violations = (\d+)',raw)]
    require(drc and drc[-1]==0 and (root/'kv.drc').stat().st_size==0,'dirty detail')
    for stamp in ['KV_ROUTED','KV_PAIR_PASS','KV_ACTIVITY 94','KV_BUFFER_PG 456','STORIES_POWER_TERMS 6']:
        require(raw.splitlines().count(stamp)==1,stamp)
    require('[ERROR' not in raw and '[FATAL' not in raw,'OpenROAD failed')
    def wire(s):
        return int(re.findall('^Total wire length'+s+r' = (\d+) um',raw,re.M)[-1])
    direct=['n'+n[1:] for n in targets['sources']]
    require(len(direct)==94,'functional leaves')
    return dict(g,drc=drc,wire_um=wire(''),m2_um=wire(' on LAYER Metal2'),annotated=len(caps),
                active_net_pf=round(sum(caps[n] for n in direct),6),total_pf=round(sum(caps.values()),6),
                worst_bank_ns={c:max(arrivals(root/(c+'.'+b+'.rpt'),c,b) for b in '01') for c in ['ss','tt','ff']},
                power=power(root/'kv',2),rails={n:rail(root/'kv',n,raw,2) for n in ('VDD','VSS')})

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    for a in ('views','floor','trace','plan'):parser.add_argument(a,type=Path)
    parser.add_argument('variant',choices=('base','phase','rows','t6'))
    parser.add_argument('--hotspot',action='store_true',help='group 1 banks 1/9 instead of group 0 banks 0/8')
    build(**vars(parser.parse_args()))

"""Check a two-bank KV experiment from DEF, SPEF, STA and both rail reports."""
import argparse
from hashlib import sha256
import json
import math
from pathlib import Path
import re
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from check_power import coverage, power, rail


def require(ok, msg):
    if not ok:raise ValueError(msg)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def connections(netlist):
    """Derive the expected endpoint pairs from the generated Verilog."""
    banks={}
    for bank,body in re.findall(r'(?m)^RM_IHPSG13_1P_4096x16_c3_bm_bist (bank[01])\((.*)\);$',netlist):
        for bus,group in re.findall(r'\.(\w+)\(\{([^}]+)\}\)',body):
            bits=group.split(',')
            for bit,net in enumerate(reversed(bits)):
                pin=bus+('['+str(bit)+']' if len(bits)>1 else '')
                require(net not in banks,'duplicate SRAM net')
                banks[net]=bank+':'+pin
    result={}
    for cell,a,z in re.findall(r'(?m)^sg13g2_buf_2 (\w+) \(\.A\((\w+)\),\.X\((\w+)\)\);$',netlist):
        for name,pin in [(a,'A'),(z,'X')]:
            require(name not in result,'duplicate buffer connection')
            other=banks[name] if name.startswith('n') else name
            result[name]={other,cell+':'+pin}
    require(len(banks)==228 and len(result)==456 and set(banks)<=set(result),'incomplete bank pair')
    return result


def spef(text, expected):
    require('*C_UNIT 1 PF' in text and '*R_UNIT 1 OHM' in text,'unexpected RC units')
    table=re.findall(r'(?m)^\*(\d+) (\S+)$',text)
    names=dict(table)
    require(len(names)==len(table),'ambiguous name map')
    caps={}
    for num,cap,body in re.findall(r'(?ms)^\*D_NET \*(\d+) (\S+)\n(.*?)^\*END$',text):
        net=names[num]
        require(net in expected and net not in caps,'bad net')
        require(float(cap)>0 and math.isfinite(float(cap)) and '\n*CAP\n' in body and
                re.search(r'(?m)^\*RES\n\d+ ',body),'empty or invalid RC')
        terms=[names[i]+':'+port for i,port in re.findall(r'(?m)^\*I \*(\d+):(\S+) ',body)]
        terms.extend(re.findall(r'(?m)^\*P (\w+) ',body))
        require(len(terms)==2 and set(terms)==expected[net],'endpoint mismatch '+net)
        caps[net]=float(cap)
    require(set(caps)==set(expected) and text.count('*D_NET')==len(caps),'missing SPEF sections')
    return caps


def arrivals(path,corner,tag):
    paths=path.read_text().split('Startpoint: ')[1:]
    own=[row for row in paths if 'Path Group: core'+tag+'\n' in row]
    require(len(own)==1,'missing or duplicate same-bank output')
    t='Startpoint: '+own[0]
    require('Corner: '+corner in t and 'Path Type: max' in t and
            'Startpoint: bank'+tag+' ' in t and 'Endpoint: p'+tag+'_' in t and
            'clock network delay (propagated)' in t and 'bank'+tag+'/A_DOUT[' in t,
            'missing bank output at '+str(path))
    dt=re.findall(r'(?m)^\s*([0-9.]+)\s+data arrival time$',t)
    require(len(dt)==1 and float(dt[0])>0,'bad arrival time')
    return float(dt[0])


def floorplan(text, geometry):
    require('UNITS DISTANCE MICRONS 1000' in text,'wrong DBU')
    mac=re.findall(r'(?m)^\s*- bank([01]) RM_IHPSG13_1P_4096x16_c3_bm_bist \+ FIXED \( (\d+) (\d+) \) ([SN]) ;$',text)
    require(len(mac)==2 and {r[0] for r in mac}=={'0','1'},'missing fixed macro')
    for tag,x,y,o in mac:
        m=geometry['macros'][int(tag)]
        require([int(x)+151200,int(y),{'N':'R0','S':'R180'}[o]]==[m['x_nm'],m['y_nm'],m['orient']],
                'wrong legalized macro')
    cells=re.findall(r'(?m)^\s*- b([01])_(\d+) sg13g2_buf_2 \+ PLACED \( (\d+) (\d+) \) (\w+) ;$',text)
    require(len(cells)==228 and len({(i,n) for i,n,*_ in cells})==228,'missing placed buffers')
    rows=[len({y for i,_,_,y,_ in cells if i==k}) for k in '01']
    require(min(rows)>=2,'buffer rows collapsed')
    return rows


def measure(root):
    raw=(root/'run.log').read_text()
    geom=json.loads((root/'geometry.json').read_text())
    for field,file in [('netlist_sha256','kv.v'),('activity_sha256','trace.tsv')]:
        require(digest(root/file)==geom[field],'input hash mismatch')
    banks=floorplan((root/'kv.def').read_text(),geom)
    drc=[int(n) for n in re.findall(r'DRT-0199\]\s+Number of violations = (\d+)',raw)]
    require(drc and drc[-1]==0 and (root/'kv.drc').stat().st_size==0,'dirty route')
    for stamp in ['KV_ROUTED','KV_PAIR_PASS','KV_ACTIVITY 94','KV_BUFFER_PG 456','STORIES_POWER_TERMS 6']:
        require(raw.splitlines().count(stamp)==1,stamp)
    require('[ERROR' not in raw and '[FATAL' not in raw,'tool failure')
    coverage((root/'annotation.rpt').read_text())
    caps=spef((root/'kv.spef').read_text(),connections((root/'kv.v').read_text()))
    delays={c:[arrivals(root/(c+'.'+b+'.rpt'),c,b) for b in '01'] for c in ['ss','tt','ff']}
    top=power(root/'kv',2)
    rails={n:rail(root/'kv',n,raw,2) for n in ('VDD','VSS')}
    def length(label):
        return int(re.findall('^Total wire length'+label+r' = (\d+) um',raw,re.M)[-1])
    return dict(geom,legal_rows=banks,drc=drc,wire_um=length(''),m2_um=length(' on LAYER Metal2'),
                drt_0418=raw.count('DRT-0418'),skipped_enclosures=raw.count('DRT-0349'),
                annotated=len(caps),total_pf=round(sum(caps.values()),7),
                bank_worst_arrival_ns=delays,power=top,rails=rails,
                def_sha256=digest(root/'kv.def'))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('runs',nargs='+',type=Path)
    rows=[measure(r) for r in p.parse_args().runs]
    for key in ['netlist_sha256','activity_sha256']:
        require(len({r[key] for r in rows})==1,'non-comparable experiments')
    print(json.dumps(rows,indent=2))


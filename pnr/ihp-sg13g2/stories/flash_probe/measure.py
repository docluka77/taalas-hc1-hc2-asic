"""Require full signal coverage on the cropped Flash path, including all taps."""
from pathlib import Path
from hashlib import sha256
import argparse
import json
import re

MODES = dict(baseline=0,split=9,trunk=4,bend=1,pair=2,triple=3)
TAPS={'a':'_1326742_:B1','b':'_1326869_:A2','c':'_1327120_:A2','nearby':'_1286566_:A'}


def require(ok,msg):
    if not ok:
        raise ValueError(msg)


def parasitics(text,mode):
    require('*C_UNIT 1 PF' in text and text.count('*D_NET')==6+MODES[mode], 'wrong SPEF size')
    names=dict(re.findall(r'(?m)^\*(\d+) (\S+)$',text))
    nodes={}
    caps={}
    for number,cap,body in re.findall(r'(?ms)^\*D_NET \*(\d+) (\S+)\n(.*?)^\*END$',text):
        key=names[number]
        require(key not in nodes and float(cap)>0 and '*RES' in body and '*CAP' in body, 'missing RC')
        pins=[names[i]+':'+pin for i,pin in re.findall(r'(?m)^\*I \*(\d+):(\w+) ',body)]
        pins+=re.findall(r'(?m)^\*P (\w+) ',body)
        require(len(pins)==len(set(pins)), 'duplicate terminal')
        nodes[key]=set(pins)
        caps[key]=float(cap)
    expected={'src':{'src','wire58678:A'},'net58678':{'wire58678:X',TAPS['nearby']}}
    for out,inp in TAPS.items():
        expected[out]={out,inp.split(':')[0]+(':X' if out=='nearby' else ':Y')}
    def branch(start,prefix,base,n):
        for i in range(base,base+n):
            cell=f'{prefix}_leg_{i}'
            expected[start].add(cell+':A')
            start=cell+'_out'
            expected[start]={cell+':X'}
        return start
    if mode=='split':
        for j,port in enumerate('abc'):
            expected[branch('net58678','flash',1+3*j,3)].add(TAPS[port])
    else:
        expected[branch('net58678','common',1,MODES[mode])].update(TAPS[p] for p in 'abc')
    require(expected==nodes,'extracted terminal mismatch')
    return {k:v for k,v in caps.items() if k!='src' and k not in TAPS}


def measure(root,mode):
    log=(root/'run.log').read_text()
    require(log.rstrip().endswith('COUPON_DONE '+mode) and '[ERROR' not in log and
            '[FATAL' not in log and (root/'local.drc').stat().st_size==0, 'route failure')
    require(all('All shapes on net '+n+' are connected' in log for n in ('VDD','VSS')) and
            'STORIES_POWER_TERMS 9' in log,'supply check')
    coverage=(root/'coverage.rpt').read_text().splitlines()
    expect={f'm{x}/A_DOUT[{b}]' for x in (1320820,1860820,2400820) for b in range(16)}
    require(coverage[0]=='Found 48 unannotated drivers.' and
            coverage[-1]=='Found 0 partially unannotated drivers.' and len(coverage)==50 and
            set(s.strip() for s in coverage[1:-1])==expect,'signal missing or wrong dummy macro')
    nets=parasitics((root/'local.spef').read_text(),mode)
    rows={}
    for corner in ('ss','tt','ff'):
        row={}
        for port,tap in TAPS.items():
            path=(root/(corner+'.'+port+'.rpt')).read_text()
            require('Corner: '+corner in path and 'Endpoint: '+port+' ' in path and
                    'Startpoint: src ' in path and tap.replace(':','/')+' ' in path, 'missing target')
            delay=re.findall(r'(?m)^\s*([0-9.]+)\s+data arrival time$',path)
            require(len(delay)==1 and float(delay[0])>0,'bad path delay')
            row[port]=float(delay[0])
        rows[corner]=row
    drc=[int(x) for x in re.findall(r'DRT-0199\]\s+Number of violations = (\d+)',log)]
    require(drc and drc[-1]==0, 'nonzero route markers')
    return dict(mode=mode,buffers=MODES[mode],drc_by_iter=drc,wire_um=int(re.findall(
        r'^Total wire length = (\d+) um',log,re.M)[-1]),load_pf=nets,
        output_arrival_ns=rows,worst_remote_ns={k:max(v[p] for p in 'abc') for k,v in rows.items()},
        def_sha256=sha256((root/'local.def').read_bytes()).hexdigest())


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('root',type=Path)
    root=p.parse_args().root
    print(json.dumps({m:measure(root/m,m) for m in MODES},indent=2))

"""Rank normal-capacity, paired INT10 segment replays for the next T6 trial."""
import json,math,re,sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'eco_compare'))
from compare import NORMAL,compare,require,summarize,overflow
from verify import digest

def period(root,stage):
    for c in ('ss','tt','ff'):
        raw=(root/f'{stage}.{c}.max.rpt').read_text()
        paths=raw.split('Startpoint: ')[1:]
        require(paths,'missing setup paths')
        for p in paths:
            edge=[float(x) for x in re.findall(r'^\s*([\d.]+)\s+[\d.]+\s+clock core \(rise edge\)\s*$',p,re.M)]
            require(edge==[0,20] and 'clock network delay (propagated)' in p and
                    'Corner: '+c+'\n' in p and 'Path Type: max\n' in p,'wrong core clock or corner')

def status(r):
    loss=r['by_layer']
    require(loss.keys()==NORMAL.keys() and all(type(x)==int and x>=0 for x in loss.values())
            and sum(loss.values())==r['overflow'],'loss accounting')
    ep=r['endpoints']
    require(set(ep)=={'ss','tt','ff'} and all(set(e)=={'max','min'} for e in ep.values()),'missing checks')
    failed=0
    for mode,field in [('max','worst_setup_ns'),('min','worst_hold_ns')]:
        slacks=[]
        for e in ep.values():
            v=e[mode];s=v['slack_ns'];n=v['failing_pins']
            require(math.isfinite(s) and type(n)==int and n>=0 and ((s<0)==(n>0)),'bad slack or count')
            failed+=n;slacks.append(s)
        require(min(slacks)==r[field],'worst mismatch')
    require(r['global_wire_um']>0 and r['branch']['wire_um']>0 and r['branch']['layer_changes']>=0,'bad length')
    return 'congestion' if r['overflow'] else 'timing' if failed else 'clean'

def choose(data):
    pair=[data[n] for n in ('split','bend')]
    require([r['variant'] for r in pair]==['split','bend'],'variant labels')
    compare(*pair)
    outcome={r['variant']:status(r) for r in pair}
    def score(r):
        s,h=r['worst_setup_ns'],r['worst_hold_ns']
        return (r['overflow'],max(0,-s,-h),-s,-h,r['branch']['wire_um'],
                r['branch']['layer_changes'],r['global_wire_um'],r['variant'])
    best=min(pair,key=score)['variant']
    return dict(t6_parent=best,stage=outcome,diagnostic=outcome[best]!='clean',
                scope='Selection for a fresh T6 route only. No DRT authorization.')

def inspect(root,tag):
    period(root,'route_global')
    r=summarize(root,tag)
    s=status(r)
    text=(root/'route_global.export.log').read_text()
    require('KV_ORDER_SEED' not in text,'baseline order changed')
    require((root/'route_global.log').read_bytes()==(root/'route_global.export.log').read_bytes()+
            (root/'route_global.sta.log').read_bytes(),'unmatched STA log')
    if s!='congestion':
        check=json.loads((root/'global_check.json').read_text())['stages']['route_global']['timing_met']
        require(check is (s=='clean'),'stage mismatch')
        require(json.loads((root/'combined.json').read_text())['signal_graph']['match'] is True,'graph mismatch')
    require((root.parent/'grt.exit').exists()==(s=='clean'),'unexpected result stamp')
    if s=='clean':require((root.parent/'grt.exit').read_text().strip()=='0','GRT exit')
    r['pins']=digest(root/'handshake.pins.tsv')
    return r

if __name__=='__main__':
    a,b=map(Path,sys.argv[1:])
    d=compare(inspect(a,'split'),inspect(b,'bend'))
    d['decision']=choose(d)
    print(json.dumps(d,indent=2,allow_nan=False))

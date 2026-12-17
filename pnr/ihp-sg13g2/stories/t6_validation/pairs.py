"""Audit eight detailed routes with identical inputs except the declared site move."""
from pathlib import Path
import json,re,sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from kv_t6.corridor import read_case,require,digest
from route_progress import progress
from route_capacity import capacity
from clearance import check

def read(folder,seed):
    data=read_case(folder)
    text=(folder/'run.log').read_text()
    cap=capacity(text,True)
    require(len(cap)==7 and sum(cap.values())==981496,'wrong pair capacity')
    it=progress(text)['iterations']
    require([i['total'] for i in it]==data['drc'] and it[-1]['total']==0,'bad steps')
    shorts=[]
    hits=[]
    for n,i in enumerate(it):
        require(i['iteration']==n,'noncontiguous steps')
        shorts.append(i['metal2'].get('Short',0) if i['total'] else 0)
        if not n:continue
        drc=(folder/('kv.drc-%d.rpt'%n)).read_text()
        markers=re.findall(r'violation type: Short\n\s*srcs: (.*)\n\s*bbox = .* on Layer Metal2$',drc,re.M)
        require(len(markers)==shorts[-1],'marker mismatch')
        hits.append(sum(set(s.split())=={'net:n1_51','net:n1_52'} for s in markers))
    t=(folder/'check.tcl').read_text()
    seedline=f'set_global_routing_random -seed {seed} -capacities_perturbation_percentage 0\n'
    require(t.count('set_global_routing_random')==int(bool(seed)) and (not seed or seedline in t),'seed')
    keys=['wire_um','m2_um','worst_bank_ns','annotated','active_net_pf','total_pf','rails','power','drc']
    report={k:data[k] for k in keys}
    report.update(metal2_shorts=shorts,addr0_bist_en_after_repairs=hits)
    return (report,t.replace(seedline,''),cap)

def compare(root,info):
    base=root/'pair0'
    common={f:digest(base/f) for f in ('trace.tsv','kv.v','geometry.json')}
    records=[]
    ref=None
    for seed in (0,1701,1702,1703):
        for group in ('pair','move'):
            p=root/(group+str(seed))
            require(all(digest(p/f)==v for f,v in common.items()),'inputs differ')
            expected=json.loads((base/'targets.json').read_text())
            if group=='move':
                require(json.loads((p/'delta.json').read_text())==dict(info,dx_nm=-1920,bank=1,pin='A_ADDR[0]'),'wrong move')
                expected['cells']['b1_51'][1]-=1920
            require(expected==json.loads((p/'targets.json').read_text()),'unexpected movement')
            data,t,cap=read(p,seed)
            if ref is None:ref=(t,cap)
            require(ref==(t,cap),'changed route controls')
            records.append(dict(seed=seed,dx_nm=-1920 if group=='move' else 0,**data))
    return dict(scope='Two SRAMs, 94 real leaves and 134 fixture cells. Common RC, bank arrival times, TT static power.',inputs=common,capacity=ref[1],placement=info,runs=records)
if __name__=='__main__':
    root,cells,moves=map(Path,sys.argv[1:])
    print(json.dumps(compare(root,check(cells,moves)),indent=2,allow_nan=False))

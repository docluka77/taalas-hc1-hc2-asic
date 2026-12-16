"""Measure exported global segments for net58678 and the new branches."""
import hashlib, json, re, sys
from collections import Counter
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from endpoint_budget import audit
from route_capacity import capacity

LAYERS=[f'Metal{n}' for n in range(1,6)]+['TopMetal1','TopMetal2']
NAMES=dict(original=[],split=[f'flash_leg_{n}_out' for n in range(1,10)],bend=['common_leg_1_out'])

def read(stream, variant):
    required={'net58678',*NAMES[variant]}
    names={n.encode()+b'\n' for n in required}
    digest=hashlib.sha256()
    lengths={}
    active=None
    for line in stream:
        digest.update(line)
        if active is None:
            if line not in names:continue
            active=line.decode().strip()
            if active in lengths:raise ValueError('duplicate net')
            seen=False
            width=Counter()
            vias=0
            xs=[];ys=[]
        elif not seen:
            if line!=b'(\n':raise ValueError('missing open')
            seen=True
        elif line==b')\n':
            if not xs:raise ValueError('empty routing block')
            lengths[active]=dict(by_layer_dbu=dict(width),wire_dbu=sum(width.values()),layer_changes=vias,
                               bbox_dbu=[min(xs),min(ys),max(xs),max(ys)])
            active=None
        else:
            a,b,l,c,d,m=line.decode().split()
            x,y,u,v=map(int,[a,b,c,d])
            xs.extend((x,u));ys.extend((y,v))
            if l not in LAYERS or m not in LAYERS:raise ValueError('layer')
            if l==m:
                if (x==u)==(y==v):raise ValueError('nonrectilinear or zero-length')
                width[l]+=abs(x-u)+abs(y-v)
            else:
                if x!=u or y!=v or abs(LAYERS.index(l)-LAYERS.index(m))!=1:raise ValueError('layer transition')
                vias+=1
    if active or required!=set(lengths):raise ValueError('incomplete route')
    return dict(variant=variant,segments_sha256=digest.hexdigest(),by_net=lengths,
                wire_um=sum(v['wire_dbu'] for v in lengths.values())/1000,
                layer_changes=sum(v['layer_changes'] for v in lengths.values()))

def measure(folder, variant):
    log=(folder/'route_global.export.log').read_text()
    if log.splitlines().count('STORIES_ROUTE_EXPORTED')!=1:raise ValueError('incomplete export')
    manifest=(folder/'route_global.export.sha256').read_text()
    rels=['route.segments','route_global.export.log']
    hashed={x:re.findall(r'^([a-f0-9]{64})  '+re.escape(x)+'$',manifest,re.M) for x in rels}
    if [hashlib.sha256(log.encode()).hexdigest()]!=hashed[rels[1]]:raise ValueError('log digest')
    with (folder/rels[0]).open('rb') as f:result=read(f,variant)
    if [result['segments_sha256']]!=hashed[rels[0]]:raise ValueError('segments digest')
    result['scope']='Global segment sums across the entire tree, never a single path or detailed wire'
    result['dbu_per_um']=1000
    if variant!='original' and 'STORIES_STRICT_INT10 1' not in log.splitlines():raise ValueError('missing strict marker')
    try:capacity(log,True)
    except ValueError as exc:result['capacity_rejection']=str(exc)
    else:result['capacity_rejection']=None
    if (folder/'route_global.sta.log').is_file():
        sta=(folder/'route_global.sta.log').read_text()
        if sta.splitlines()[-1:]==['STORIES_STAGE_OK 10 route_global']:
            result['diagnostic_endpoint_slacks']=audit(folder,'route_global')
    return result

if __name__=='__main__':
    print(json.dumps(measure(Path(sys.argv[1]),sys.argv[2]),indent=2))

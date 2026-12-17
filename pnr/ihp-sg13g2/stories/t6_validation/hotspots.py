"""Correlate actual GRT markers with endpoints on the current pre-T6 placement."""
from pathlib import Path
from collections import Counter,defaultdict
import sys,json,re
def parse(path):
    text=path.read_text()
    lines=text.splitlines();r={}
    if len(lines)%4:raise ValueError('truncated report')
    for i in range(0,len(lines),4):
        t,src,n,b=lines[i:i+4]
        axis,=re.fullmatch(r'violation type: (Horizontal|Vertical) congestion',t).groups()
        cap,use,loss=map(int,re.fullmatch(r'\s*comment: capacity:(\d+) usage:(\d+) overflow:(\d+)',n).groups())
        if use-cap!=loss or loss<=0:raise ValueError('overflow accounting')
        coords=tuple(round(float(j)*1000) for j in re.findall(r'[\d.]+',b))
        nets=set(re.findall(r'net:(\S+)',src))
        key=(axis,*coords)
        if not nets or len(coords)!=4 or key in r:raise ValueError('bad marker')
        r[key]=loss,nets
    return r
def audit(root,cells):
    result={};prev=set()
    names={'net58678','common_leg_1_out',*['flash_leg_%d_out'%i for i in range(1,10)]}
    for fn in sorted(root.glob('congestion-*.rpt'),key=lambda p:int(p.stem.split('-')[-1])):
        g=parse(fn)
        cnt=Counter(v for _,nets in g.values() for v in nets)
        result[fn.name]=dict(markers=len(g),excess=sum(s for s,_ in g.values()),same_edge_as_previous=len(prev&set(g)),
                flash_tree=sum(bool(nets&names) for _,nets in g.values()),hot_nets=cnt.most_common(5))
        prev=set(g)
    end=defaultdict(set)
    for line in (root/'handshake.pins.tsv').open():
        f=line.split()
        if f[0]=='I':
            for net in f[4::2]:
                if net in cnt:end[net].add(f[1])
    need=set().union(*end.values())
    xy={};macro={}
    for line in cells.open():
        n,m,x,y,xh,yh,o,st=line.split()
        if n in need:xy[n]=(int(x),int(y),int(xh),int(yh))
        if st=='LOCKED' and m.startswith('RM_'):macro[n]=tuple(map(int,(x,y,xh,yh)))
    if need-set(xy) or len(macro)!=118:raise ValueError('missing geometry')
    def gap(a,b):
        return max(0,a[0]-b[2],b[0]-a[2])+max(0,a[1]-b[3],b[1]-a[3])
    near=Counter();hottest=Counter()
    for key,(s,nets) in g.items():
        axis=key[0];box=key[1:]
        dis,inst=min((gap(box,b),n) for n,b in macro.items())
        near['edges_within_50um_of_sram']+=int(dis<=50000)
        near['edges_within_50um_of_kv']+=int(dis<=50000 and inst.startswith('kv_group'))
        near['edges_with_direct_macro_net']+=any(i in macro for n in nets for i in end[n])
        near['edges_with_boundary_cell_net']+=any('boundary_' in i for n in nets for i in end[n])
        near['edges_with_local_pin_cell_within_50um']+=any(gap(box,xy[i])<=50000 for n in nets for i in end[n])
        near[axis]+=1
        hottest[box[0]//252000,box[1]//252000]+=s
    return dict(iterations=result,latest_endpoints=near,latest_252um_tiles=hottest.most_common(6),
          unresolved_net_names=len(cnt.keys()-end.keys()),latest_net_names=len(cnt),scope='Intermediate aggregate two-dimensional guides, no final layer attribution')
if __name__=='__main__':print(json.dumps(audit(*map(Path,sys.argv[1:])),indent=2))

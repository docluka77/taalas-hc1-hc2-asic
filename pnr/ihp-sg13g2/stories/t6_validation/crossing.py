"""Endpoint-based classification of grid demand near the KV macro edges."""
from pathlib import Path
from collections import Counter,defaultdict
import json,sys
from hotspots import parse
def measure(root,cells):
    g=parse(max(root.glob('congestion-*.rpt'),key=lambda p:int(p.stem.split('-')[-1])))
    cnt=Counter(n for loss,nets in g.values() for n in nets)
    end=defaultdict(set)
    for line in (root/'handshake.pins.tsv').open():
        f=line.split()
        if f[0]=='I':
            for n in f[4::2]:
                if n in cnt:end[n].add(f[1])
    need=set().union(*end.values())
    xy={};macro={}
    for line in cells.open():
        n,m,x,y,xh,yh,o,st=line.split()
        if n in need:xy[n]=(int(x),int(y),int(xh),int(yh))
        if st=='LOCKED' and m.startswith('RM_'):macro[n]=tuple(map(int,(x,y,xh,yh)))
    if set(cnt)!=set(end) or need-set(xy) or len(macro)!=118:raise ValueError('incomplete geometry')
    def gap(a,b):
        return max(0,a[0]-b[2],b[0]-a[2])+max(0,a[1]-b[3],b[1]-a[3])
    classes=Counter();edge=Counter();outer=Counter()
    for key,(s,nets) in g.items():
        side=key[0];box=key[1:]
        dis,inst=min((gap(box,b),n) for n,b in macro.items())
        if dis>50000 or not inst.startswith('kv_group'):continue
        a,b,c,d=macro[inst]
        pos=('over_macro' if dis==0 else 'north' if box[1]>d else 'south' if box[3]<b else 'side')
        edge[side+'/'+pos]+=1
        nonlocal_count=0
        for n in nets:
            ends=end[n]
            if any(i in macro for i in ends):classes['direct_sram']+=1;continue
            if any('boundary_' in i for i in ends):classes['boundary']+=1;continue
            if min(gap(box,xy[i]) for i in ends)<=50000:classes['local_cell']+=1;continue
            nonlocal_count+=1
            # Test endpoint centers against opposite sides along the indicated axis.
            k=0 if side=='Horizontal' else 1
            x=[(xy[i][k]+xy[i][k+2])/2 for i in ends]
            cls='spans' if min(x)<box[k] and max(x)>box[k+2] else 'other_remote'
            classes[cls]+=1
        outer['all_remote']+=int(nonlocal_count==len(nets))
        outer['majority_remote']+=int(2*nonlocal_count>len(nets))
    return dict(scope='Count net/marker incidences. Spans uses opposite endpoint centers, not an inferred wire path.',
                markers=sum(edge.values()),positions=edge,nets=classes,incidences=sum(classes.values()),remote=outer)
if __name__=='__main__':print(json.dumps(measure(*map(Path,sys.argv[1:])),indent=2))

"""Check the actual nearest macro-edge clearance, including untouched neighbors."""
from collections import defaultdict, Counter
import json
from pathlib import Path
import sys

def edge_audit(cells, table):
    changed={}
    windows=defaultdict(list)
    for n,t,x,y,o,s,nx,ny,no,p in table:
        if n in changed:raise ValueError('duplicate move '+n)
        changed[n]=(int(nx),int(ny))
        if p!='macro':continue
        nx=int(nx);ny=int(ny)
        for yy in range((ny-5000)//3780*3780,ny+618300+5000,3780):
            windows[yy].append(nx)
    cells_seen=0
    visited=0
    bad=Counter()
    smallest=10**9
    for line in cells.open():
        n,t,x,y,xh,yh,orient,status=line.split()
        cells_seen+=1
        if n in changed:
            visited+=1
            a,b=changed[n]
            xh=a+int(xh)-int(x);x,y=a,b
        else:
            y=int(y)
        if y not in windows or not t.startswith('sg13g2'):continue
        x=int(x);xh=int(xh)
        for mx in windows[y]:
            gap=max(x-mx-416640,mx-xh)
            smallest=min(smallest,gap)
            if gap<5000:bad[gap]+=1
    if visited!=len(changed) or cells_seen<1200000 or smallest==10**9:raise ValueError('incomplete geometry')
    return dict(instances=cells_seen,macro_halo_nm=5000,minimum_side_gap_nm=smallest,
                inside_halo=sum(bad.values()),violating_gaps_nm=dict(bad))

if __name__=='__main__':
    print(json.dumps(edge_audit(Path(sys.argv[1]),[row.split() for row in Path(sys.argv[2]).read_text().splitlines()])))

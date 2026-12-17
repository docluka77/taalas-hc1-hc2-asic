"""Measure legal left shifts of the 1.92 um address leaf at the observed bank."""
import json
from pathlib import Path

def check(cells,moves):
    plan={r[0]:r for r in (line.split() for line in moves.open())}
    if len(plan)!=3072:raise ValueError('wrong plan size')
    target,=[k for k,v in plan.items() if k.replace('\\','')=='kv_group[0].cache.depth[0].width_bank[8].narrow.ram/boundary_A_ADDR_0_2']
    t=plan[target]
    if t[1:]!=['sg13g2_buf_1','446880','1175580','R0','PLACED','444000','1175580','R0','A_ADDR[0]']:
        raise ValueError('wrong target')
    x,y=map(int,t[6:8])
    stops=set()
    seen=set()
    for line in cells.open():
        n,m,l,b,r,u,o,st=line.split()
        l,b,r,u=map(int,(l,b,r,u))
        if n in plan:
            p=plan[n]
            if [m,str(l),str(b),o,st]!=p[1:6] or n in seen:raise ValueError('wrong parent')
            seen.add(n)
            if n==target:
                if (r-l,u-b)!=(1920,3780):raise ValueError('wrong master')
                continue
            a,c=map(int,p[6:8])
            l,b,r,u=a,c,a+r-l,c+u-b
        if b>=y+3780 or u<=y:continue
        for sites in range(1,17):
            left=x-480*sites
            if left<r and left+1920>l:stops.add(sites)
    if set(plan)!=seen:raise ValueError('missing moves')
    return dict(target=target,legal_left_sites=sorted(set(range(1,17))-stops),site_nm=480)
if __name__=='__main__':
    import sys
    print(json.dumps(check(*map(Path,sys.argv[1:])),indent=2))

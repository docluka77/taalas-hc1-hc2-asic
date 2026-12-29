"""Aggregate an exported arch5b routing database. Only the coarse grids enter Git."""
import hashlib
import json
from collections import Counter
from pathlib import Path
import re
import sys

db = Path(sys.argv[1])
sha = hashlib.sha256(db.read_bytes()).hexdigest()
assert sha == '23ca36c8cc20d29778f48166b1011d496f64893572352ae77f5a89b67a2e3273'
N, step = 44, 35000
def grid():
    return [[0]*N for _ in range(N)]
def partition(a,b):
    lo,hi = sorted([a,b])
    assert 0<=lo<=hi<=N*step
    for i in range(lo//step, (hi-1)//step+1):
        yield i, min(hi,(i+1)*step)-max(lo,i*step)
area, wire = grid(), grid()
cells = area_sum = 0
for line in open('cells.tsv'):
    x,y,u,v = map(int,line.split('\t')[-4:])
    cells += 1
    area_sum += (u-x)*(v-y)
    for i,dx in partition(x,u):
        for j,dy in partition(y,v):
            area[j][i] += dx*dy
assert cells == 51270 and sum(map(sum,area))==area_sum
lengths = Counter()
nets=paths=vias=patches=0
pt = re.compile(r'\( (\d+|\*) (\d+|\*)(?: -?\d+)? \)')
with open('route.def') as f:
    for line in f:
        if line.startswith('NETS '):
            assert int(line.split()[1])==51490
            break
    for line in f:
        t=line.strip()
        if t.startswith('END NETS'):
            break
        if t.startswith('- '):
            nets+=1
        if not t.startswith(('NEW ', '+ ROUTED ')):
            assert not t.startswith(('+ FIXED','+ COVER')), t[:100]
            assert not re.match(r'^\( [-*0-9]+ [-*0-9]+ ',t),t
            continue
        paths+=1
        layer=t.split(' (')[0].split()[-1]
        if ' RECT ' in t:
            patches+=1
            continue
        points=pt.findall(t)
        if len(points)==1:
            assert 'Via' in t or 'via' in t,t
            vias+=1
            continue
        assert len(points)>=2,t
        x,y=map(int,points[0])
        for sx,sy in points[1:]:
            u,v=(x if sx=='*' else int(sx)),(y if sy=='*' else int(sy))
            assert x==u or y==v
            lengths[layer]+=abs(x-u)+abs(y-v)
            if x==u:
                for j,dy in partition(y,v):
                    wire[j][x//step]+=dy
            else:
                for i,dx in partition(x,u):
                    wire[y//step][i]+=dx
            x,y=u,v
assert nets==51490 and sum(map(sum,wire))==sum(lengths.values())
out=dict(design='arch5b_hc1_3b6b_cse',stage='IHP SG13G2 2026-12-18 routed before hardening',
    odb_sha256=sha,reader='OpenROAD v2.0-17598-ga008522d8',dbu_per_um=1000,die_um=[1540,1540],
    grid_pitch_um=35,order='rows increase north, columns east from lower left',
    instances=cells,ordinary_nets=nets,paths=paths,vias=vias,patches=patches,
    area_um2=area_sum/1e6,centerline_um_by_layer={k:v/1000 for k,v in sorted(lengths.items())},
    centerline_total_um=sum(lengths.values())/1000,
    scope='Instance box overlap and DEF NETS centerline lengths. Excludes SPECIALNETS, RECT patch areas, via heights and endcap extensions.',
    bbox_area_dbu2=area,wire_dbu=wire)
print({k:v for k,v in out.items() if k not in ('bbox_area_dbu2','wire_dbu')})
Path('grid.json').write_text(json.dumps(out,indent=1)+'\n')

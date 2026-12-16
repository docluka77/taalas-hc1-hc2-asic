"""Map the T6 control phase and four rows onto actual INT10 KV leaf cells."""
import argparse
from collections import Counter,defaultdict
import hashlib
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from kv_t6.halo import edge_audit
from pair_access.generate import candidate, MASTER, WIDTH, signals, misses

def need(ok,message):
    if not ok: raise ValueError(message)

def leaf_map(path, banks):
    nets={}
    for line in path.open():
        if not line.startswith('I\tkv_group'): continue
        _,name,master,*v=line.rstrip('\n').split('\t')
        if name not in banks:continue
        need(master==MASTER and len(v)==228,name)
        for pin,net in zip(v[::2],v[1::2]):
            if pin.partition('[')[0] not in ('A_CLK','A_MEN','A_REN','A_WEN','A_DIN','A_ADDR','A_DOUT'):continue
            need(net and net not in nets,net)
            nets[net]=(name,pin)
    need(len(nets)==64*48,'expected 3072 functional nets')
    result={}
    for line in path.open():
        if not line.startswith('I\t'):continue
        _,name,master,*v=line.rstrip('\n').split('\t')
        if name in banks:continue
        for port,net in zip(v[::2],v[1::2]):
            if net not in nets:continue
            k=nets[net]
            need(k not in result and port==('A' if k[1].startswith('A_DOUT') else 'X'),k)
            need(master.startswith(('sg13g2_buf_', 'sg13g2_dlygate')),name)
            result[k]=name
    need(len(result)==len(nets)==len(set(result.values())),'ambiguous leaves')
    return result

def slots(lo,hi,size,busy,target):
    center=round((target-size/2)/480)*480
    for i in range(0, min(855,(hi-lo)//480+1)):
        for x in ((center,) if i==0 else (center+480*i,center-480*i)):
            if lo<=x and x+size<=hi and not any(k in busy for k in range(x,x+size,480)):
                return x
    return None

def run(cells,rows,pins,views,out,scope):
    lef=signals((views/(MASTER+'.lef')).read_text())
    need(len(lef)==114 and 'make_tracks Metal2 -x_offset 0.0 -x_pitch 0.48 ' in (views/'make_tracks.tcl').read_text(),'wrong views')
    banks={}
    for line in cells.open():
        name,t,*v=line.split()
        if name.startswith('kv_group') and t==MASTER:
            need(name not in banks and name.endswith('.narrow.ram/ram'),name)
            banks[name]=tuple(map(int,v[:4]))+tuple(v[4:])
    need(len(banks)==64,'missing SRAM')
    leaves=leaf_map(pins,banks)
    grid=defaultdict(list)
    for line in rows.open():
        xl,y,xh,yh,o,step=line.split()
        need(int(step)==480 and int(yh)-int(y)==3780,'site pitch')
        grid[int(y)].append((int(xl),int(xh),o))
    plans={}; selected={}; stats=Counter()
    for name,(xl,yl,xh,yh,o,st) in sorted(banks.items()):
        need(st=='LOCKED' and xh-xl==WIDTH and yh-yl==618300 and o in ('R180','R0'),name)
        dx=candidate(lef,xl,o,True)
        need(dx==(-160 if o=='R180' else 160),'phase '+name)
        edge=yh if o=='R180' else yl
        ys=sorted((y for y in grid if (y-edge if o=='R180' else edge-y-3780)>=7500
                   and any(left<=xl and right>=xh for left,right,_ in grid[y])),key=lambda y:abs(y-edge))[:4]
        need(len(ys)==4 and max(ys)-min(ys)==11340 and abs(ys[0]-edge)<16000,'no four rows')
        for shift,label in ((0,'old'),(dx,'t6')):
            off=misses(lef,o,xl+shift,xh+shift,0,480)
            stats[label+'_off']+=len(off)
            stats[label+'_control_off']+=len(set(off)&{'A_MEN','A_REN','A_CLK','A_WEN'})
            stats[label+'_functional_off']+=sum((name,k) in leaves for k in off)
        plans[name]=(xl,yl,xh,yh,o,st,dx,ys)
        for k in lef:
            if k=='A_CLK' or (name,k) not in leaves:continue
            if scope=='input' and k.startswith('A_DOUT'):continue
            selected[leaves[name,k]]=(name,k)
    need(stats['t6_control_off']==0,'uncovered control')
    occupied={y:set() for p in plans.values() for y in p[-1]}
    old={}
    for line in cells.open():
        n,t,x,y,xh,yh,o,s=line.split()
        y=int(y)
        if n in selected:
            need(s=='PLACED' and int(yh)-y==3780,n)
            old[n]=(int(x),y,int(xh)-int(x),o,t)
        elif y in occupied:
            occupied[y].update(range(int(x),int(xh),480))
    need(len(old)==len(selected),('missing real boundary cells',len(old),len(selected),sorted(set(selected)-set(old))[:5]))
    commands=[]; cells_by_bank=defaultdict(list)
    for n,(name,k) in selected.items():
        xl,yl,xh,yh,o,st,dx,ys=plans[name]
        midpoint=sum(lef[k])//2
        target=xl+dx+midpoint if o=='R0' else xh+dx-midpoint
        cells_by_bank[name].append((target,k,n))
    for name,(xl,yl,xh,yh,o,st,dx,ys) in plans.items():
        commands.append([name,MASTER,xl,yl,o,st,xl+dx,yl,o,'macro'])
        used=Counter()
        for j,(target,k,n) in enumerate(sorted(cells_by_bank[name])):
            oldx,oldy,size,orient,t=old[n]
            need(size%480==0 and oldx%480==0,'off-grid cell')
            options=[]
            for i,y in enumerate(ys):
                for lo,hi,ro in grid[y]:
                    if not lo<=xl or not hi>=xh:continue
                    x=slots(max(lo,xl-5000),min(hi,xh+5000),size,occupied[y],target)
                    if x is not None:
                        distance=abs(x+size//2-target)
                        options.append((distance+abs(i-j%4)*2100+used[y]*240,x,y,ro))
            need(options,'no legal gap '+n)
            _,x,y,ro=min(options)
            used[y]+=1
            occupied[y].update(range(x,x+size,480))
            commands.append([n,t,oldx,oldy,orient,'PLACED',x,y,ro,k])
            stats['moved']+=int((x,y,ro)!=(oldx,oldy,orient))
            stats['request_x_miss_max_nm']=max(stats['request_x_miss_max_nm'],abs(x+size//2-target))
            for xx,yy,lab in ((oldx,oldy,'old'),(x,y,'t6')):
                dist=abs(xx+size//2-target+(dx if lab=='old' else 0))+abs(yy+1890-(yh if o=='R180' else yl))
                stats[lab+'_center_sum_nm']+=dist
        need(len(used)==4,'four distinct rows required')
    # Preserve the original four rows and all leaf coordinates. Move each
    # macro one whole M2 pitch away from the failing halo edge.
    initial=edge_audit(cells,commands)
    for row in commands:
        if row[-1]=='macro':
            row[6]+=480 if row[4]=='R180' else -480
    corrected=edge_audit(cells,commands)
    need(corrected['inside_halo']==0,'new side halo violation')
    out.mkdir(exist_ok=True)
    data=''.join('\t'.join(map(str,row))+'\n' for row in commands)
    with (out/'moves.tsv').open('x') as g:g.write(data)
    # Recompute center-distance sums for the final macro origin.
    total=0
    for row in commands:
        if row[-1]=='macro':
            pos=row[6];rot=row[4];edge=row[7]+(618300 if rot=='R180' else 0)
            continue
        mid=sum(lef[row[-1]])//2
        target=pos+(mid if rot=='R0' else WIDTH-mid)
        total+=abs(row[6]+old[row[0]][2]//2-target)+abs(row[7]+1890-edge)
    stats['t6_center_sum_nm']=total
    report=dict(stats,initial_160nm=initial,final_320nm=corrected,scope=scope,banks=len(banks),leaf_targets=len(selected),unchanged_clock_drivers=64,
                plan_sha256=hashlib.sha256(data.encode()).hexdigest())
    with (out/'plan.json').open('x') as g:json.dump(report,g,indent=2)
    print(json.dumps(report))
if __name__=='__main__':
    parser=argparse.ArgumentParser()
    for a in ('cells','rows','pins','views','out'):parser.add_argument(a,type=Path)
    parser.add_argument('--scope',choices=('all','input'),default='all')
    run(**vars(parser.parse_args()))

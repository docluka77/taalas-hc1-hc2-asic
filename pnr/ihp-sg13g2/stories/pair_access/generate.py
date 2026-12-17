"""Generate the facing KV bank access test for the 4-row INT10 floorplan."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from track_pins import signals, misses, nm
from check_power import activity

MASTER='RM_IHPSG13_1P_4096x16_c3_bm_bist'
WIDTH=416640
X0=151200
CROP=((0,240820,234910,'R180'),(8,240140,1192510,'R0'))


def window(hotspot=False):
    # The north-edge markers occurred over group 1 bank 9. Translate by
    # exactly 10,125 Metal2 pitches to retain the original track phase.
    if hotspot:
        dx=4860000
        return 1,X0+dx,tuple((i+1,x+dx,y,o) for i,x,y,o in CROP)
    return 0,X0,CROP


def candidate(pins, left, orient, controls=False):
    def rank(dx):
        bad=misses(pins,orient,left+dx,left+WIDTH+dx,0,480)
        misses_on_control=sum(k in bad for k in ('A_CLK','A_MEN','A_WEN','A_REN'))
        order=(int('A_CLK' in bad),misses_on_control,len(bad)) if controls else (len(bad),int('A_CLK' in bad))
        return order+(abs(dx),dx)
    return min(range(-240,241,5),key=rank)


def generate(views, floor, trace, align, rows, controls=False, inset=0, *, hotspot=False):
    if rows not in (2,4,6,8):
        raise ValueError('use 2, 4, 6 or 8 staggered buffer rows')
    if any(Path(x).exists() for x in ['kv.v','place.tcl','trace.tsv','geometry.json']):
        raise ValueError('fresh directory required')
    floortext=floor.read_text().replace('\\','')
    activity(trace)
    lef=(views/(MASTER+'.lef')).read_text()
    pins=signals(lef)
    if len(pins)!=114 or 'SIZE 416.64 BY 618.3 ;' not in lef:
        raise ValueError('unexpected memory LEF')
    track=(views/'make_tracks.tcl').read_text()
    if 'make_tracks Metal2 -x_offset 0.0 -x_pitch 0.48 ' not in track:
        raise ValueError('unexpected track phase')
    attrs=(trace/'activity.tsv').read_text().splitlines()
    ports=[];decl=[];gates=[];cmd=[];act=[];geometry=[]
    group,origin,crop=window(hotspot)
    for tag,(idx,x,y,orient) in enumerate(crop):
        original=f'kv_group[{group}].cache.depth[0].width_bank[{idx}].narrow.ram/ram'
        info=re.findall(r'Macro '+re.escape(original)+r' placed\. Bounding box '
                        r'\(([\d.]+)um, ([\d.]+)um\), \(([\d.]+)um, ([\d.]+)um\)\. Orientation (\w+)',floortext)
        if len(info)!=1 or tuple(map(nm,info[0][:4]))!=(x,y,x+WIDTH,y+618300) or info[0][-1]!=orient:
            raise ValueError('unexpected KV bank geometry')
        rates={}
        for line in attrs:
            if line.startswith(original+'/'):
                pin,rate,duty=line[len(original)+1:].split('\t')
                if pin not in pins or pin in rates:raise ValueError('invalid activity pin')
                rates[pin]=(rate,duty)
        if len(rates)!=47:raise ValueError('missing activity')
        left=x-origin
        dx=candidate(pins,left,orient,controls) if align or controls else 0
        bad=misses(pins,orient,left+dx,left+WIDTH+dx,0,480)
        geometry.append(dict(instance=original,x_nm=x+dx,y_nm=y,orient=orient,dx_nm=dx,
                             no_track_center=len(bad),functional_misses=sum(name in rates for name in bad),
                             control_misses=sorted(name for name in bad if name in ('A_CLK','A_MEN','A_WEN','A_REN')),
                             clock_off_center='A_CLK' in bad))
        ram=f'bank{tag}'
        cmd.extend([f'set i [$block findInst {ram}]',f'$i setOrient {orient}',
                    f'$i setLocation {left+dx} {y}','$i setPlacementStatus FIRM'])
        bits={}
        def midpoint(key):
            a,b=pins[key]
            return left+((a+b)//2 if orient=='R0' else WIDTH-(a+b)//2)
        for j,key in enumerate(sorted(pins,key=midpoint)):
            base=key.split('[')[0]
            bit=int(key.split('[')[1][:-1]) if '[' in key else 0
            signal=f'n{tag}_{j}';port=f'p{tag}_{j}';cell=f'b{tag}_{j}'
            direction=re.search('PIN '+re.escape(key)+r'\s+DIRECTION (\w+)',lef)[1].lower()
            if direction not in ['input','output']:raise ValueError(key)
            a,z=(port,signal) if direction=='input' else (signal,port)
            gates.append(f'sg13g2_buf_2 {cell} (.A({a}),.X({z}));')
            ports.append(port)
            decl.extend([f'{direction} {port};',f'wire {signal};'])
            bits.setdefault(base,[]).append((bit,signal))
            # Keep boundary IO and desired cell x fixed across phase shifts.
            # Even and odd terminals use opposite sides of the corridor.
            from_left=(j%2==0)
            xp=0.6 if from_left else 604.2
            yp=round((884000+tag*145000+(j//2)*2200)/420)*420
            cmd.append(f'place_pin -pin_name {port} -layer Metal3 -location {{{xp} {yp/1000}}} -pin_size {{1.2 0.2}}')
            yy=(870000+3780*(j%rows)) if not tag else (1170000-3780*(j%rows))
            yy+=3780*inset*(1 if not tag else -1)
            cmd.extend([f'set c [$block findInst {cell}]',f'$c setLocation {midpoint(key)-1200} {yy}',
                        '$c setPlacementStatus PLACED'])
            if key=='A_CLK':
                cmd.append(f'create_clock -name core{tag} -period 20 [get_ports {port}]')
            if key in rates:act.append('\t'.join([ram+'/'+key,cell+'/A',*rates[key]]))
        bindings=['.'+k+'({'+','.join(name for _,name in sorted(v,reverse=True))+'})' for k,v in bits.items()]
        gates.append(MASTER+' '+ram+'('+','.join(bindings)+');')
    Path('kv.v').write_text('module kv('+','.join(ports)+');\n'+'\n'.join(decl+gates)+'\nendmodule\n')
    Path('place.tcl').write_text('\n'.join(cmd)+'\n')
    Path('trace.tsv').write_text('\n'.join(act)+'\n')
    data=dict(align=align,controls=controls,rows=rows,macros=geometry,signals=len(ports),
              netlist_sha256=hashlib.sha256(Path('kv.v').read_bytes()).hexdigest(),
              activity_sha256=hashlib.sha256(Path('trace.tsv').read_bytes()).hexdigest())
    if inset:data["inset_rows"]=inset
    Path('geometry.json').write_text(json.dumps(data,indent=2)+'\n')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ['views','floor','trace']:p.add_argument(arg,type=Path)
    group=p.add_mutually_exclusive_group()
    group.add_argument('--align',action='store_true')
    group.add_argument('--controls',action='store_true')
    p.add_argument('--rows',type=int,default=2)
    p.add_argument("--inset",type=int,choices=(-1,0,1),default=0)
    generate(**vars(p.parse_args()))


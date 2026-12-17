"""Compare a complete or growing INT10 trace including timestamps, all lanes and KV counts."""
import argparse,hashlib,json
from pathlib import Path

def verify(live,golden,limit,final=False):
    if live.samefile(golden):raise ValueError('identical files')
    if live.stat().st_size>golden.stat().st_size:raise ValueError('extra bytes')
    work=0;last=0;cmd=0;answers=0;pending=None;op=0;count=0;size=0;t=0
    h=hashlib.sha256()
    with live.open('rb') as f,golden.open('rb') as g:
        while True:
            b=f.read(1048576)
            if not b:break
            want=g.read(len(b))
            if b!=want:
                off=next((i for i,(x,y) in enumerate(zip(b,want)) if x!=y),len(want))
                raise ValueError(f'mismatch byte {size+off}, starting at block offset {size}')
            size+=len(b);h.update(b)
        if final and g.read(1):raise ValueError('truncated trace')
        f.seek(0)
        walked=0
        for line in f:
            walked+=len(line)
            if walked>size or not line.endswith(b'\n'):break
            if line[:2]==b'B ':
                if pending is not None:raise ValueError('missing retirement')
                cmd+=1;op=0
            elif line[:2]==b'D ':
                if pending is not None or not cmd:raise ValueError('overlapping tokens')
                pending=int(line.split()[1]);count=0
                if pending!=op:raise ValueError('position order')
            elif line[:2]==b'L ':
                if pending is None or int(line.split()[1])!=count:raise ValueError('logit order')
                count+=1
            elif line[:2]==b'R ':
                stamp,pos,token,ans,end,kv=map(int,line.split()[1:])
                if pending!=pos or count!=512 or stamp<=last or kv!=10*(pos+1)*(pos+2) or not 0<=token<512:
                    raise ValueError('invalid retirement')
                last=stamp;work+=1;answers+=ans;op+=1;pending=None;t=end
    if work>limit or (final and (work!=limit or pending is not None or t!=1)):raise ValueError('incomplete run')
    return dict(bytes_checked=size,positions=work,logits=512*work,requests_seen=cmd,answers=answers,
                last_retirement_cycle=last,sha256=h.hexdigest(),complete=final)

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('trace',type=Path);p.add_argument('reference',type=Path)
    p.add_argument('positions',type=int);p.add_argument('--final',action='store_true')
    a=p.parse_args()
    print(json.dumps(verify(a.trace,a.reference,a.positions,a.final),indent=2))

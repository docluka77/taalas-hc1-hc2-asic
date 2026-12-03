"""Exercise consecutive sequences, bubbles, score saturation and long contexts."""
import sys
from pathlib import Path

import torch
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from torch_stage_reference import flash


LAST_TO_RESULT = 10


def packed(xs, bits=16):
    return sum((int(x) & ((1<<bits)-1)) << (bits*i) for i,x in enumerate(xs.flatten()))


def generate(path, seed):
    gen=torch.Generator().manual_seed(seed)
    def numbers(shape, lo, hi):
        return torch.randint(lo,hi,shape,generator=gen).double()
    rows=[]
    step={}
    final={}
    for index,length in enumerate([1,1,2,3,17,65,513,7,31,3]):
        scale=[92,369,0,512,92,92,92,4095,19,92][index]
        convert=index in [1,4,7]
        qs=[];ks=[];vs=[]; scores=[]
        query=numbers((4,16),-700,701)
        if index in [2,9]:
            query[:,0]=torch.tensor([32767,-32768,6000,-6000])
        if index in [5,6]:
            query.zero_()
        base=numbers((16,),-32768,32768)
        base[:2]=torch.tensor([-32768,32767])
        for t in range(length):
            if index in [4,7] and t%3==1:
                rows.append((0,0,0,scale,convert,0,0,0))
            k=numbers((16,),-200,201)
            if index in [2,9]:
                k.zero_(); k[0]=(29800+100*t) if index==9 else (30000 if t else -30000)
            v=base if index in [5,6] else numbers((16,),-2048,2049)
            rows.append((int(t==0),1,int(t==length-1),scale,convert,packed(query),packed(k),packed(v)))
            tick=len(rows)-1
            qs.append(query);ks.append(k);vs.append(v)
            score=torch.floor((query @ k)*(scale or 46)/65536*(369/256 if convert else 1)).clamp(-32767,32767)
            scores.append(score)
            step[tick+1]=(packed(torch.stack(scores).max(0).values),
                          min((t+1)*32768,0xffffff) if index in [5,6] else 0)
            if t==length-1:
                val,tol=flash(qs,ks,vs,scale,convert)
                final[tick+LAST_TO_RESULT]=(packed(val),packed(tol))
    rows.extend([(0,0,0,0,0,0,0,0)]*(LAST_TO_RESULT+1))
    with path.open('w') as f:
        for t,row in enumerate(rows):
            print(*(format(int(i),'x') for i in (*row,int(t in step),*step.get(t,(0,0)),
                        int(t in final),*final.get(t,(0,0)))),file=f)


for seed in [677,907]:
    generate(Path(sys.argv[1])/('flash_%d.hex'%seed),seed)

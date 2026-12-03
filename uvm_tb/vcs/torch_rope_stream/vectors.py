import sys
from pathlib import Path
import torch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from torch_stage_reference import rope


def pack(v):
    return sum((int(x)&65535)<<(16*i) for i,x in enumerate(v))


for seed in (1009,1877):
    rng=torch.Generator().manual_seed(seed)
    positions=[0,1,2,7,31,255,1023,4095,32767,65535,65536,65537,104729,131071]
    expected={}
    rows=[]
    for i in range(4*len(positions)*2):
        if i%9==3:
            rows.append([0]*7)
        pos=positions[(i//4)%len(positions)]
        chunk=i%4
        key=(i//4+i)%2
        head=(i*17)%64
        bypass=i%17==9
        v=torch.randint(-32768,32768,(16,),generator=rng).double()
        if i%5==0:
            v[:4]=torch.tensor([-32768,32767,32767,32767])
        tick=len(rows)
        rows.append([1,key,head,chunk,pos,int(bypass),pack(v)])
        y,tol=rope(pos,chunk,0,0,bypass,v)
        expected[tick+2]=[1,key,head,chunk,int(bypass or pos==0),pack(y),pack(tol)]
    rows.extend([[0]*7]*3)
    with (Path(sys.argv[1])/('rope_%d.hex'%seed)).open('w') as f:
        for i,row in enumerate(rows):
            print(*(format(x,'x') for x in row+expected.get(i,[0]*7)),file=f)

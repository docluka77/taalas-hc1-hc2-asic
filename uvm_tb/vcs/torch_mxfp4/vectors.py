"""Independent block-scaled matmul using PyTorch CPU float64 and binary32 casts."""
import json
import os
import sys
from pathlib import Path

import torch


def pack(values, width):
    return sum((int(x) & ((1<<width)-1)) << (i*width) for i,x in enumerate(values))


def generate(path, seed):
    rng = torch.Generator().manual_seed(seed)
    codes = torch.tensor([0,.5,1,1.5,2,3,4,6,-0.,-.5,-1,-1.5,-2,-3,-4,-6],dtype=torch.float64)
    idle = (0,0,0,0,0)
    pending = [idle,idle]
    with path.open("w") as out:
        def tick(inputs, reference):
            print(*(format(x,"x") for x in inputs+pending.pop(0)), file=out)
            pending.append(reference)
        for ea in range(256):
            a = torch.randint(16,(32,32),generator=rng)
            w = torch.randint(16,(32,8,32),generator=rng)
            # Include all-zero, negative, maximum and cancelling dot products at every input scale.
            a[0].fill_(7)
            w[0,0].zero_()
            w[0,1].fill_(15)
            w[0,2].fill_(7)
            w[0,3,::2]=7
            w[0,3,1::2]=15
            ew = torch.arange(256).reshape(32,8)
            sums = torch.bmm(codes[w],codes[a].unsqueeze(2)).squeeze(2)
            exps = ea+ew-254
            bits = torch.ldexp(sums,exps).float().contiguous().view(torch.int32)
            invalid = (ew==255) | (ea==255)
            bits.masked_fill_(invalid,0x7fc00000)
            for group in range(32):
                if group%11==0:
                    tick(idle,idle)
                inputs=(1,pack(a[group].tolist(),4),ea,pack(w[group].flatten().tolist(),4),
                        pack(ew[group].tolist(),8))
                reference=(1,pack((sums[group]*4).long().tolist(),16),pack((exps[group]-2).tolist(),10),
                           pack(bits[group].tolist(),32),pack(invalid[group].tolist(),1))
                tick(inputs,reference)
        tick(idle,idle)
        tick(idle,idle)


if __name__=="__main__":
    torch.set_num_threads(1)
    first=int(os.environ.get("OPLIB_SEED","41487"))
    build=Path(sys.argv[1])
    for i in range(2):
        generate(build/("mx%d.txt"%i),first+i)
    (build/"oracle.json").write_text(json.dumps(dict(torch=torch.__version__,device="cpu",
        seeds=[first,first+1],blocks_per_seed=8192,scale_pairs_per_seed=65536),indent=2)+"\n")

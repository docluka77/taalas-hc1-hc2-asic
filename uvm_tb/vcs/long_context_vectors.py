"""Compute all stage expectations from host input tokens before starting VCS."""
import math
import sys
from contextlib import ExitStack
from pathlib import Path

import numpy as np
import torch
from torch_stage_reference import rope
from hc1_layer_reference import exp2_q15, pack, rotate, write
from sample_reference import write_samples

COUNT = 513
EXP = np.array([exp2_q15(-d) for d in range(3842)], dtype=np.int64)


def weighted_integer_mean(scores, values):
    # Between increases of the running maximum alpha is exactly one. These
    # integer additions commute. Apply rounding at every actual rescale.
    maxima = np.maximum.accumulate(scores)
    starts = np.r_[0, np.flatnonzero(np.diff(maxima)) + 1]
    numerator = np.zeros(16, dtype=np.int64)
    denominator = 0
    for i, lo in enumerate(starts):
        hi = starts[i+1] if i+1 < len(starts) else len(scores)
        if i:
            alpha = int(EXP[min(3841, maxima[lo]-maxima[lo-1])])
            numerator = (numerator * alpha + 16384) >> 15
            denominator = (denominator * alpha + 16384) >> 15
        weights = EXP[np.minimum(maxima[lo]-scores[lo:hi],3841)]
        numerator += weights @ values[lo:hi]
        denominator += int(weights.sum())
    return np.clip((numerator+denominator//2)//denominator,-32768,32767)


def decompress(word):
    return [16*min(127,16*((word>>(4*i)) & 15)) for i in range(16)]


class LayerAttention:
    def __init__(self, stream, users):
        self.users = users
        self.stream = stream
        self.count = 0
        self.keys = np.empty((users,COUNT,16),dtype=np.int64)
        self.values = np.empty_like(self.keys)

    def __call__(self, qkv, _history):
        i, slot = divmod(self.count, self.users)
        q = rotate(qkv,i)
        ideal_rope, rope_tol = rope(i,0,0,0,0,torch.tensor(qkv,dtype=torch.float64))
        k, v = decompress(pack(q)), decompress(pack(qkv)>>64)
        self.keys[slot,i], self.values[slot,i] = k,v
        keys, values = self.keys[slot,:i+1], self.values[slot,:i+1]
        exact = weighted_integer_mean((keys @ np.asarray(q))*92//65536,values)
        # Physical HC1 broadcasts one rotated query to four heads. Use
        # unrounded floating logits from the host-derived quantized operands.
        logits = (torch.from_numpy(keys).double() @ torch.tensor(q,dtype=torch.float64)) * (92*math.log(2)/16777216)
        expected = torch.softmax(logits,dim=0) @ torch.from_numpy(values).double()
        ideal = torch.floor(expected+0.5+1e-9).long().tolist()
        tol = (np.zeros(16,dtype=np.int64) if bool(torch.all(logits==logits[0])) else
               np.ceil(np.ptp(values,axis=0)*(0.0012+(i+1)/32768)+1).astype(np.int64))
        words = [qkv,q,ideal_rope.tolist(),rope_tol.tolist(),k,v,exact.tolist(),ideal,tol.tolist()]
        print(self.count,*('%064x'%pack([int(x) for x in w]) for w in words),file=self.stream)
        self.count+=1
        return exact.tolist()


def main():
    out,depth = Path(sys.argv[1]),int(sys.argv[2])
    users = int(sys.argv[3]) if len(sys.argv)>3 else 1
    positions = int(sys.argv[4]) if len(sys.argv)>4 else COUNT
    if users not in (1,8) or not 1 <= positions <= COUNT:
        raise ValueError("expected 1 or 8 users and 1..513 positions")
    with ExitStack() as files:
        refs = [LayerAttention(files.enter_context((out/('layer_%02d.hex'%l)).open('w')), users) for l in range(depth)]
        write(out/'long.hex',depth,users*positions,warm=True,users=users,attention_models=refs,
              first_slot=7 if users==1 else 0,slot_feedback="feedback" in sys.argv[5:])
        assert all(ref.count==users*positions for ref in refs)
    write_samples(out/'long.hex',depth,depth==32,out/'samples.hex')


if __name__=='__main__':
    main()

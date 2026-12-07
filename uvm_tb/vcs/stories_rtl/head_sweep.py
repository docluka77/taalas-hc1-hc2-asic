"""Software sensitivity study on the final normalized vectors observed in RTL."""
import argparse
import json
import math
from pathlib import Path

import numpy as np
import torch

from check import require, same
from prepare import assets, load, requests, CHECKPOINT_SHA, TOKENIZER_SHA
from reference import checkpoint, Float, sat


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('build',type=Path)
    root=ap.parse_args().build
    receipt=json.loads((root/'verified.json').read_text())
    _,tok=load()
    cases,sha=requests(tok)
    require((receipt['checkpoint'],receipt['tokenizer'],receipt['corpus'])==
            (CHECKPOINT_SHA,TOKENIZER_SHA,sha),'input provenance')
    x,observed=[],[]
    with (root/'04_stories_test_8603/events.txt').open() as trace:
        for line in trace:
            if line.startswith('T 5 13 '):
                _,_,_,lane,value=line.split()
                require(int(lane)==len(x)%64,'final norm order')
                x.append(int(value))
            elif line.startswith('L '):
                _,lane,value=line.split()
                require(int(lane)==len(observed)%512,'logit order')
                observed.append(int(value))
    x=np.asarray(x,dtype=np.int64).reshape(1536,64)
    observed=np.asarray(observed,dtype=np.int64).reshape(1536,512)
    p=checkpoint(assets()/'stories260K.bin')
    ref,targets=[],[]
    for r in cases['quality']:
        fp=Float(p)
        ref.extend(fp.step(t)[1] for t in r['ids'])
        targets.extend(r['targets'])
    ref=np.asarray(ref,dtype=np.float64)
    target=np.asarray(targets)
    def score(y):
        logp=torch.from_numpy(y).log_softmax(-1).numpy()
        return dict(fp32_matches=int((y.argmax(1)==ref.argmax(1)).sum()),
                    correct=int((y.argmax(1)==target).sum()),
                    ppl=math.exp(-logp[np.arange(len(target)),target].mean()),
                    rmse=float(np.mean((y-ref)**2)**0.5))
    table={}
    for bits in (8,9,10,12,16):
        w=p['emb']
        step=np.maximum(np.max(np.abs(w),axis=1,keepdims=True),np.float32(1e-12))/np.float32(2**(bits-1)-1)
        q=np.rint(w/step).astype(np.int64)
        scale=np.rint(step[:,0]*2**24).astype(np.int64)
        dots=x@q.T
        require(int(np.abs(dots).max())*int(scale.max())+2**23<2**63,'overflow')
        logits=sat((dots*scale+2**23)//2**24)
        if bits==receipt.get('hardware',{}).get('head_bits',8):
            same(logits.ravel(),observed.ravel(),'reconstructed baseline head')
        table[str(bits)]=score(logits/65536.)
    table['floating_head']=score((x/65536.)@p['emb'].T)
    text=json.dumps(table,indent=2,allow_nan=False)+'\n'
    (root/'head_sweep.json').write_text(text)
    print(text,end='')


if __name__=='__main__':
    main()

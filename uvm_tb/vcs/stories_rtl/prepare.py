"""Build only the static model image and requests. No expected outputs enter the DUT."""
from pathlib import Path
import hashlib
import json
import math
import os
import sys

import sentencepiece as sp
import torch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from model_int8.run_model import read_checkpoint, TOKENIZER_SHA, CHECKPOINT_SHA, quantize

PROMPTS = ['Once upon a time, there was a little girl named Lily.',
           'The dog looked up at the moon and smiled.']


def assets():
    return Path(os.environ['STORIES_MODEL']).resolve()


def load():
    root = assets()
    model = root/'tok512.model'
    if hashlib.sha256(model.read_bytes()).hexdigest()!=TOKENIZER_SHA:
        raise ValueError('tokenizer checksum')
    return read_checkpoint(root/'stories260K.bin'), sp.SentencePieceProcessor(model_file=str(model))


def hardware(root):
    return json.loads((root/'hardware.json').read_text())


def image(p, out, bits=8):
    words,scales,high = [],[],[]
    matrices = [p[k][l] for l in range(5) for k in ('q','k','v','o','gate','up','down')]
    for i,m in enumerate(matrices+[p['emb']]):
        if i==len(matrices) and bits==10:
            scale=m.abs().amax(dim=1,keepdim=True).clamp_min(1e-12)/511
            wide=(m/scale).round().clamp(-511,511).to(torch.int32)
            for word in wide.reshape(-1,16).tolist():
                high.append(sum(((v>>8)&3)<<(2*j) for j,v in enumerate(word)))
            q=wide.to(torch.int8)
        else:
            q,scale = quantize(m)
        q = torch.nn.functional.pad(q,(0,(-q.shape[1])%16))
        words.extend(int.from_bytes(v.tobytes(),'little') for v in q.numpy().reshape(-1,16))
        scales.extend(torch.round(scale.flatten()*2**24).int().tolist())
    def fixed(t):
        return torch.round(t.flatten()*65536).long().tolist()
    norm = [p[k][l] for l in range(5) for k in ('attnorm','ffnnorm')]+[p['norm']]
    phase = []
    for pos in range(512):
        for pair in range(4):
            a = pos*10000.0**(-pair/4)
            phase.append((round(math.cos(a)*65536)&0xffffffff) |
                         ((round(math.sin(a)*65536)&0xffffffff)<<32))
    lut = [round(65536/(1+math.exp(-i/64))) for i in range(-768,769)]
    spaces = [words,scales,fixed(p['emb']),fixed(torch.cat(norm)),phase,lut]
    assert list(map(len,spaces))==[16288,3512,32768,704,2048,1537]
    if bits==10:
        assert len(high)==2048
        spaces.append(high)
    with (out/'image.txt').open('w') as f:
        for bank,values in enumerate(spaces):
            for i,v in enumerate(values):
                print(bank,i,format(v & ((1<<128)-1),'032x'),file=f)


def requests(tok):
    raw = (assets()/'TinyStories-valid.txt').read_bytes()
    records = [s.strip() for s in raw.decode().split('<|endoftext|>') if s.strip()]
    bos = tok.bos_id()
    result = {}
    def add(case,name,ids,n=1,stop=False,stall=False,targets=None):
        result.setdefault(case,[]).append(dict(name=name,ids=ids,outputs=n,stop=stop,
                                              stall=stall,targets=targets or []))
    add('smoke','low',[53,17,42],5)
    add('smoke','high',[309,17,42],5)
    add('smoke','stalled',[309,17,42],5,stall=True)
    add('smoke','forced_eos',[53,17,42],8,True)
    result['smoke'][-1]['eos']=419
    add('smoke','edges',[0,255,256,511],3)
    for i,text in enumerate(PROMPTS):
        add('greedy',f'prompt{i}',[bos,*tok.encode(text)],64,True)
    for i in range(32):
        tokens = [bos,*tok.encode(records[i*len(records)//32])[:48]]
        assert len(tokens)==49
        add('quality',f'story{i}',tokens[:-1],targets=tokens[1:])
    add('long','last_position',[bos,*[(73*i+309)%512 for i in range(255)]],257)
    return result,hashlib.sha256(raw).hexdigest()


if __name__=='__main__':
    out = Path(sys.argv[1])
    params,tok = load()
    image(params,out,hardware(out)["head_bits"])
    cases,sha = requests(tok)
    for case,items in cases.items():
        with (out/(case+'.txt')).open('w') as f:
            for r in items:
                print(len(r['ids']),r['outputs'],int(r['stop']),r.get('eos',tok.eos_id()),int(r['stall']),*r['ids'],file=f)
    (out/'requests.json').write_text(json.dumps(dict(checkpoint=CHECKPOINT_SHA,tokenizer=TOKENIZER_SHA,
        corpus=sha,image=hashlib.sha256((out/'image.txt').read_bytes()).hexdigest(),cases=cases)))

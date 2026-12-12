"""Generate a deep slot snapshot and the expected 64-user recovery trace."""
from pathlib import Path
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
sys.path.insert(0,str(Path(__file__).resolve().parents[3]/"golden_model"))
from partition8_vectors import Attention, flit
from hc1_layer_reference import layer, rom, sample_token


def generate(out,live=0):
    refs = [Attention(702) for _ in range(32)]
    def compute(user,pos,token):
        payload=rom(0x5441e000,token//64,token%64) & ((1<<96)-1)
        words=[]
        history=[]
        for l,ref in enumerate(refs):
            stages=layer(payload,l,attention_fn=lambda q,_:ref.evaluate(q,user,pos))
            history.append(((stages[2]>>64)&((1<<64)-1))<<64 | (ref.words[0]&((1<<64)-1)))
            result=stages[-1]
            payload=result&((1<<96)-1)
            words.extend([f"{result:064x}",f"{flit(l,l+1,user,payload):032x}"])
        return sample_token(result,user&7),words,history

    def token(user,pos):
        return (53+73*user+31*pos+(pos>>4))%256

    if live:
        if live not in (20,700):
            raise ValueError("Unsupported live depth")
        req=[(63,pos,0) for pos in range(live)]+[(s,0,0) for s in range(63)]
    else:
        with (out/"history.hex").open("w") as f:
            for pos in range(699):
                _,_,history=compute(63,pos,token(63,pos))
                for kv in history:
                    print(f"{kv:032x}",file=f)
        req=[(63,699,0)]+[(s,0,0) for s in range(63)]
    pos=live or 700
    req.extend([(63,pos,1),(0,1,0),(63,pos+1,2),(1,1,0),(63,0,0)])
    req.extend((s,1+int(s<2),0) for s in range(63))
    req.append((63,1,0))
    assert len(req)==132+(live or 1)
    with (out/"ded.hex").open("w") as f:
        for s,p,fault in req:
            word=token(s,p)
            sample,words,_=compute(s,p,word)
            print(s,p,f"{word:x}",f"{sample:x}",fault,*words,file=f)
    print(f"KV live={live} snapshot={0 if live else 699} layers=32 requests={len(req)} users=64",flush=True)


if __name__=="__main__":
    generate(Path(sys.argv[1]),int(sys.argv[2]) if len(sys.argv)>2 else 0)

"""Replay the observed RTL stream with independent integer and PyTorch decoders."""
import argparse
from collections import defaultdict
import hashlib
import json
import math
import re
from pathlib import Path

import numpy as np
import torch

from prepare import hardware, assets, load, requests, CHECKPOINT_SHA, TOKENIZER_SHA
from reference import checkpoint, Fixed, Float

NAMES={0:'embedding',1:'attention_norm',2:'q',3:'k',4:'v',5:'output_projection',6:'attention_residual',
       7:'ffn_norm',8:'gate',9:'up',10:'swiglu',11:'layer_output',12:'down',13:'final_norm'}
CASES=['smoke','greedy','long','quality']


def require(ok,message):
    if not ok:
        raise ValueError(message)


def same(a,b,where):
    a,b=np.asarray(a),np.asarray(b)
    require(a.shape==b.shape,f'{where} shape {a.shape} vs {b.shape}')
    bad=np.flatnonzero(a!=b)
    if len(bad):
        i=bad[0]
        raise ValueError(f'{where} lane {i} got {a[i]} expected {b[i]}')


def unpack(word):
    require(len(word)==64,'truncated vector')
    return np.frombuffer(bytes.fromhex(word)[::-1],dtype='<i2').astype(np.int64).tolist()


def fields(lines,kind,n):
    f=next(lines).split()
    require(len(f)==n+1 and f[0]==kind,f'expected {kind}, got {f[:4]}')
    return list(map(int,f[1:]))


def free_run(p,r,eos):
    model=Float(p)
    for t in r['ids']:
        _,logits=model.step(t)
    ids=[]
    for _ in range(r['outputs']):
        t=int(logits.argmax())
        ids.append(t)
        if r['stop'] and t==eos:
            break
        if len(ids)<r['outputs']:
            _,logits=model.step(t)
    return ids


class Errors:
    def __init__(self):
        self.data=defaultdict(lambda:[0,0.,0.,0.])
    def add(self,name,x,y):
        x,y=np.asarray(x,dtype=np.float64),np.asarray(y,dtype=np.float64)
        diff=x-y
        d=self.data[name]
        d[0]+=diff.size
        d[1]+=float(diff@diff)
        d[2]+=float(y@y)
        d[3]=max(d[3],float(np.abs(diff).max()))
    def finish(self):
        return {k:dict(lanes=n,rmse=math.sqrt(ss/n),relative_l2=math.sqrt(ss/max(ref,1e-30)),
                       max_abs_error=mx) for k,(n,ss,ref,mx) in self.data.items()}


def position(lines,pos):
    stages=defaultdict(list)
    logits=[]
    groups=0
    pending=False
    for line in lines:
        f=line.split()
        if f[0]=='T':
            l,k,i,v=map(int,f[1:])
            target=stages[l,k]
            require(i==len(target) and -2**31<=v<2**31,'intermediate lane order or width')
            target.append(v)
        elif f[0]=='S':
            l,h,p=map(int,f[1:4])
            require(len(f)==6 and (l,h)==divmod(groups,4) and p==pos and not pending,'KV write order')
            stages[l,'qrot'].extend(unpack(f[4]))
            kv=unpack(f[5])
            stages[l,'key'].extend(kv[:8])
            stages[l,'value'].extend(kv[8:])
            pending=True
        elif f[0]=='F':
            l,h=map(int,f[1:3])
            require(len(f)==4 and pending and (l,h)==divmod(groups,4),'attention order')
            stages[l,'attention'].extend(unpack(f[3]))
            groups+=1
            pending=False
        elif f[0]=='L':
            i,v=map(int,f[1:])
            require(i==len(logits) and -2**31<=v<2**31,'logit order or width')
            logits.append(v)
        elif f[0]=='R':
            require(groups==20 and not pending and len(logits)==512,'incomplete position')
            return stages,np.array(logits,dtype=np.int64),list(map(int,f[1:]))
        else:
            raise ValueError(f'unexpected event {f[:3]}')
    raise ValueError('missing retirement')


def check_case(path,case,items,p,tok,bits=8):
    errors=Errors()
    results=[]
    total=correct=agree=overlap=fp_correct=targets=reads=stage_lanes=stage_bits=0
    nll=np.zeros(2)
    kl=0.
    signatures={}
    with path.open() as lines:
        if case=='smoke':
            embeddings=Fixed(p,bits).emb
            for i in range(512):
                for j in range(64):
                    require(fields(lines,'E',3)==[i,j,int(embeddings[i,j])],f'embedding {i}/{j}')
            require(next(lines).strip()=='BOUNDARIES','missing boundary checks')
            require(np.unique(embeddings,axis=0).shape[0]==512,'embedding collision')
        previous=0
        for r in items:
            tag=r['name']
            eos=r.get('eos',tok.eos_id())
            start,=fields(lines,'B',1)
            require(start>previous,'command order')
            fixed,fp=Fixed(p,bits),Float(p)
            split=None
            answer_times=[]
            answer_ids=[]
            digest=hashlib.sha256()
            prompt=len(r['ids'])
            first_input=None
            for pos in range(prompt+r['outputs']-1):
                if pos<prompt:
                    stamp,t=fields(lines,'I',2)
                    require(t==r['ids'][pos] and stamp>max(previous,start),'prompt handshake')
                    if not pos:
                        first_input=stamp
                else:
                    t=answer_ids[-1]
                require(fields(lines,'D',2)==[pos,t],f'{tag} wrong internal embedding ID at {pos}')
                observed,logits,retire=position(lines,pos)
                expected,want=fixed.step(t)
                reference,ref_logits=fp.step(t)
                context=f'{tag} position={pos}'
                require(observed.keys()==expected.keys()==reference.keys(),context+' stage set')
                for key,x in expected.items():
                    l,k=key
                    same(observed[key],x,f'{context} layer={l} stage={k}')
                    frac=8 if isinstance(k,str) else 16
                    stage_lanes+=len(x)
                    stage_bits+=len(x)*(16 if frac==8 else 32)
                    errors.add(f'{l}/{NAMES.get(k,k)}',x/(1<<frac),reference[key])
                same(logits,want,context+' logits')
                digest.update(logits.astype('<i4').tobytes())
                actual=logits/65536.
                errors.add('logits',actual,ref_logits)
                winner=int(np.argmax(want))
                stamp,reported,token,answer,last,pairs=retire
                is_answer=pos>=prompt-1
                end=pos==prompt+r['outputs']-2 or (is_answer and r['stop'] and winner==eos)
                require(stamp>previous and reported==pos and token==winner and
                        answer==is_answer and last==end and pairs==10*(pos+1)*(pos+2),
                        f'{context} retirement {retire}')
                previous=stamp
                total+=1
                reads+=20*(pos+1)
                agree+=int(token==ref_logits.argmax())
                overlap+=len(set(np.argsort(actual)[-5:]) & set(np.argsort(ref_logits)[-5:]))
                logp=torch.tensor(np.stack([ref_logits,actual]),dtype=torch.float64).log_softmax(-1).numpy()
                kl+=float(np.exp(logp[0])@(logp[0]-logp[1]))
                if r['targets']:
                    target=r['targets'][pos]
                    targets+=1
                    nll-=logp[:,target]
                    correct+=int(token==target)
                    fp_correct+=int(ref_logits.argmax()==target)
                if is_answer:
                    if split is None and winner!=int(ref_logits.argmax()):
                        other=int(ref_logits.argmax())
                        split=dict(answer_number=len(answer_ids)+1,position=pos,rtl_winner=winner,
                                   fp32_winner=other,rtl_margin=float(actual[winner]-actual[other]),
                                   fp32_margin=float(ref_logits[other]-ref_logits[winner]))
                    answer_times.append(stamp)
                    answer_ids.append(token)
                if end:
                    break
            require(answer_ids and end,tag+' incomplete')
            signatures[tag]=digest.hexdigest()
            gaps=np.diff(answer_times)
            metrics=dict(name=tag,prompt=prompt,answers=len(answer_ids),positions=pos+1,
                         stalled=r['stall'],logits_sha256=signatures[tag],
                         ttft_cycles=answer_times[0]-first_input,
                         command_to_final_cycles=stamp-start,decode_intervals=len(gaps))
            if len(gaps):
                metrics.update(first_gap_cycles=int(gaps[0]),last_gap_cycles=int(gaps[-1]),
                               mean_gap_cycles=float(gaps.mean()),min_gap_cycles=int(gaps.min()),
                               max_gap_cycles=int(gaps.max()),p95_gap_cycles=float(np.percentile(gaps,95)),
                               decode_tokens_per_cycle=float(1/gaps.mean()))
            if case=='greedy':
                fp_ids=free_run(p,r,eos)
                prefix=next((i for i,(a,b) in enumerate(zip(fp_ids,answer_ids)) if a!=b),
                            min(len(fp_ids),len(answer_ids)))
                if prefix<min(len(fp_ids),len(answer_ids)):
                    require(split and split['answer_number']==prefix+1 and
                            split['fp32_winner']==fp_ids[prefix],'inconsistent first divergence')
                metrics.update(first_difference=split,rtl_ids=answer_ids,fp32_ids=fp_ids,common_prefix=prefix,
                               rtl_text=tok.decode(answer_ids),fp32_text=tok.decode(fp_ids))
            results.append(metrics)
        require(not lines.readline(),'unexpected trailing transactions')
    if case=='smoke':
        require(signatures['low']!=signatures['high'],'IDs 53 and 309 alias')
        require(signatures['stalled']==signatures['high'],'stalls changed logits')
        require(results[2]['command_to_final_cycles']>results[1]['command_to_final_cycles'],'no stalls')
        require(results[3]['answers']==1,'configured EOS did not stop feedback')
    if case=='long':
        require(total==512 and results[0]['answers']==257,'context depth')
    summary=dict(case=case,positions=total,layer_outputs=5*total,stage_lanes=stage_lanes,
                 stage_bits=stage_bits,logits_checked=512*total,logit_bits=16384*total,
                 kv_group_reads=reads,kv_group_writes=20*total,fp32_top1_matches=agree,
                 fp32_top5_overlap=overlap/(5*total),mean_kl_nats=kl/total,
                 errors_vs_fp32=errors.finish(),requests=results)
    if targets:
        require(targets==1536,'validation sample size')
        summary.update(targets=targets,rtl_next_correct=correct,fp32_next_correct=fp_correct,
                       fp32_ppl=math.exp(nll[0]/targets),rtl_ppl=math.exp(nll[1]/targets))
    return summary


def check_uvm(log,row):
    for kind in ('ERROR','FATAL'):
        counts=re.findall(r'^UVM_'+kind+r'\s*:\s*(\d+)\s*$',log,re.M)
        require(counts==['0'],f'UVM {kind} summary {counts}')
    found=re.findall(r'\[STORIES_SCOREBOARD\] requests=(\d+) positions=(\d+)',log)
    require(found==[(str(len(row['requests'])),str(row['positions']))],
            f'UVM scoreboard totals disagree with replay {found}')
    require('[NEW_UVM_PASS]' in log,'missing test completion')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build',type=Path)
    parser.add_argument('--case',choices=CASES,help='diagnostic replay of one completed case')
    a=parser.parse_args()
    root=a.build
    hw=hardware(root)
    _,tok=load()
    cases,sha=requests(tok)
    spec=json.loads((root/'requests.json').read_text())
    require(spec==dict(checkpoint=CHECKPOINT_SHA,tokenizer=TOKENIZER_SHA,corpus=sha,
                       image=hashlib.sha256((root/'image.txt').read_bytes()).hexdigest(),cases=cases),
            'image or workload provenance')
    p=checkpoint(assets()/'stories260K.bin')
    rows=[]
    for i,case in enumerate(CASES):
        if a.case and case!=a.case:
            continue
        path=root/f'{i+1:02d}_stories_test_{8600+i}'
        log=(path/'sim.log').read_text()
        require(f"STORIES_CONFIG rows={hw['rows']} bits={hw['head_bits']}" in log,'simulator configuration')
        row=check_case(path/'events.txt',case,cases[case],p,tok,hw['head_bits'])
        check_uvm(log,row)
        rows.append(row)
        (path/'metrics.json').write_text(json.dumps(row,indent=2,allow_nan=False)+'\n')
        print(case,'PASS',row['positions'],'positions',row['logits_checked'],'logits',flush=True)
    if not a.case:
        require(len(rows)==4,'missing case')
        spec.pop('cases')
        (root/'verified.json').write_text(json.dumps(dict(spec,hardware=hw,results=rows),indent=2,allow_nan=False)+'\n')


if __name__=='__main__':
    main()

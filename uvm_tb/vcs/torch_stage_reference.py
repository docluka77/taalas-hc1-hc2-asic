"""CPU float64 stage oracle. Inputs are transactions at the actual tile ports."""
import json
import math
import re
import shlex
import subprocess
import sys
from collections import deque
from pathlib import Path

import torch

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"golden_model"))
from hc1_layer_reference import rotate, exp2_q15

torch.set_num_threads(1)
F64 = torch.float64


def lanes(word, width):
    number = int(word, 16)
    return torch.tensor([((number >> (16*i) & 65535) ^ 32768) - 32768
                         for i in range(width)], dtype=F64)


def rope(position, chunk, ntk, mode, bypass, vector):
    if ntk or chunk not in range(4) or mode:
        raise ValueError("unexpected HC1 tile frequency configuration")
    if position == 0 or bypass:
        return vector.long(), torch.zeros(16, dtype=torch.long)
    pairs = vector.reshape(-1, 2)
    angle = position * 500000.0 ** (-(8*chunk+torch.arange(8, dtype=F64)) / 32)
    rotated = torch.view_as_real(torch.view_as_complex(pairs) * torch.polar(torch.ones_like(angle), angle))
    # Linear interpolation across a pi/32 LUT interval, plus phase and Q15 rounding.
    allowance = torch.ceil(torch.linalg.vector_norm(pairs, dim=1) *
                           ((math.pi/32)**2 / 8 + 0.00013) + 1).long()
    return rotated.round().clamp(-32768,32767).flatten().long(), allowance.repeat_interleave(2)


def flash(queries, keys, values, scale, convert):
    q, k, v = torch.stack(queries), torch.stack(keys), torch.stack(values)
    dots = torch.einsum('thd,td->ht', q, k)
    factor = (scale or 46) / 65536
    if convert:
        factor *= 369/256
    logits = (dots * factor) * (math.log(2)/256)
    expected = torch.softmax(logits, dim=1) @ v
    # Exact for a single value/equal scores. Otherwise bound the deployed exp2 approximation.
    constant = (v == v[0]).all(0).expand_as(expected)
    equal = (logits == logits[:, :1]).all(1, keepdim=True).expand_as(expected)
    span = (v.max(0).values-v.min(0).values).expand_as(expected)
    tol = torch.where(equal, 0, torch.ceil(span * (0.0012+len(v)/32768.)+1))
    tol = torch.where(constant & equal, 0, tol)
    return torch.floor(expected+0.5+1e-9).flatten().long(), tol.flatten().long()


def native_flash(q, k, v, scale, convert):
    # Integer operator contract. Divide by the final denominator directly,
    # independently of the reciprocal and quotient correction in the DUT.
    qs,ks,vs=(torch.stack(x).long() for x in (q,k,v))
    raw=(qs*ks[:, None, :]).sum(-1) * (scale or 46)
    scores=(raw*369 >> 24) if convert else (raw >> 16)
    maxima=scores[0]
    den=torch.full((4,),32768,dtype=torch.int64)
    acc=vs[0].repeat(4,1)*32768
    for i in range(1,len(v)):
        m=torch.maximum(maxima,scores[i])
        alpha=torch.tensor([exp2_q15(int(x)) for x in maxima-m])
        beta=torch.tensor([exp2_q15(int(x)) for x in scores[i]-m])
        den=((den*alpha+16384)>>15)+beta
        acc=((acc*alpha[:,None]+16384)>>15)+vs[i]*beta[:,None]
        maxima=m
    return ((acc+den[:,None]//2)//den[:,None]).clamp(-32768,32767).flatten()


def reference(trace, expected, count):
    queue = (deque(), deque())
    seen = [0, 0]
    peak = [0, 0]
    outside = [0, 0]
    bit_mismatches = [0, 0]
    q,k,v = [],[],[]
    max_context = 0
    with expected.open("w") as out, expected.with_name(expected.name.replace("expected_", "fixed_")).open("w") as exact:
        for line in trace.read_text().splitlines():
            kind,*a = line.split()
            if kind == "R":
                position,chunk,ntk,mode,bypass=map(int,a[:5])
                vector=lanes(a[5],16)
                if chunk or bypass or ntk or mode:
                    raise ValueError("unexpected integrated HC1 RoPE configuration")
                native=torch.tensor(rotate(vector.long().tolist(),position))
                queue[0].append((*rope(position,chunk,ntk,mode,bypass,vector),native))
            elif kind == "F":
                last, scale, convert = map(int,a[:3])
                q.append(lanes(a[3],64).reshape(4,16))
                k.append(lanes(a[4],16))
                v.append(lanes(a[5],16))
                if last:
                    max_context=max(max_context,len(v))
                    queue[1].append((*flash(q,k,v,scale,convert),native_flash(q,k,v,scale,convert)))
                    q,k,v=[],[],[]
            elif kind == "O":
                op, ordinal = map(int,a[:2])
                if ordinal != seen[op]:
                    raise ValueError((trace,op,ordinal,seen))
                target,tol,native=queue[op].popleft()
                actual=lanes(a[2],len(target)).long()
                error=(actual-target).abs()
                bit_mismatches[op]+=int((actual!=native).sum())
                print(*native.tolist(),file=exact)
                peak[op]=max(peak[op],int(error.max()))
                outside[op]+=int((error>tol).sum())
                seen[op]+=1
                print(op,ordinal,*torch.stack([target,tol],1).flatten().tolist(),file=out)
            else:
                raise ValueError(line)
    if seen != [count,count] or q or any(queue) or max_context < 2:
        raise ValueError((trace,seen,max_context))
    return dict(events=seen,peak_codes=peak,outside=outside,max_context=max_context,native_mismatches=bit_mismatches)


def check_suite(build, depth):
    receipts=[]
    cases=sorted(build.glob('*_layer_test_*'))
    if len(cases)!=2:
        raise ValueError("missing stage test cases")
    for case in cases:
        cmd=shlex.split((case/'sim.log').read_text().splitlines()[0])
        count=next((int(a[8:]) for a in cmd if a.startswith('+TRIALS=')),16)
        stats={l:reference(case/('stage_%02d.txt'%l),case/('expected_%02d.txt'%l),count)
               for l in range(depth)}
        (case/'torch-lanes.json').write_text(json.dumps(stats,indent=2))
        runs=[('torch-replay',[],None),('torch-mutation',['+TORCH_MUTATE'],(1,63)),
              ('rope-mutation',['+ROPE_MUTATE'],(0,15))]
        for name,opts,mutation in runs:
            log=case/(name+'.log')
            with log.open('w') as f:
                status=subprocess.run(cmd+['+TORCH_REPLAY']+opts,cwd=case,stdout=f,
                                      stderr=subprocess.STDOUT,timeout=300).returncode
            s=log.read_text()
            if opts:
                ok=status in (0,1) and re.search(r'^UVM_FATAL .*\[TORCH_LANE\] layer=%d kind=%d event=0 lane=%d '%(depth-1,*mutation),s,re.M)
            else:
                ok=(status==0 and '[NEW_UVM_PASS]' in s and
                    all(re.search(r'^UVM_%s\s*:\s*0\s*$'%level,s,re.M) for level in ['ERROR','FATAL'])
                    and not re.search(r'^(Error-|Fatal-|Assertion .*?failed)',s,re.M|re.I)
                    and sorted(tuple(map(int,m)) for m in re.findall(r'^TORCH_COUNTS (\d+) (\d+) (\d+)$',s,re.M))
                    == [(layer,count,count) for layer in range(depth)]
                    and not any(any(r['native_mismatches']) for r in stats.values())
                    and not any(any(r['outside']) for r in stats.values()))
            receipts.append((case.name,name,('EXPECTED_FAIL' if opts else 'PASS') if ok else 'FAIL'))
            (build/'torch-results.tsv').write_text('case\trun\tverdict\n'+''.join(
                '%s\t%s\t%s\n'%row for row in receipts))
            if not ok:
                raise RuntimeError("stage oracle failed: "+str(log))

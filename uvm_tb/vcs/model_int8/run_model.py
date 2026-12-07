"""Run the complete Stories260K model with VCS INT8 dense projections."""
import argparse
import hashlib
import json
import os
import signal
from pathlib import Path
import subprocess
import sys
from contextlib import ExitStack

import numpy as np
import sentencepiece as sp
import torch

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0,str(ROOT/'golden_model'))
from hc1_layer_reference import exp2_q15

torch.set_num_threads(1)
torch.set_num_interop_threads(1)
D, H, L, Q, K, V, T = 64,172,5,8,4,512,512
CHECKPOINT_SHA = 'b0a507e7ad0f626624f17112325e66691f9076d622e1d3274d103d00299f2696'
TOKENIZER_SHA = 'dfff07d929db979913f166ec94a6f5ecad4c70cfed8eb5c9cbe7e464455e46f5'


def read_checkpoint(path):
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != CHECKPOINT_SHA:
        raise ValueError('unexpected checkpoint hash')
    if tuple(np.frombuffer(raw[:28],dtype='<i4')) != (D,H,L,Q,K,V,T):
        raise ValueError('unexpected checkpoint geometry')
    words = np.frombuffer(raw[28:],dtype='<f4')
    start = 0
    def take(*shape):
        nonlocal start
        end = start + int(np.prod(shape))
        tensor = torch.from_numpy(words[start:end].copy().reshape(shape))
        start = end
        return tensor
    params = dict(emb=take(V,D),attnorm=take(L,D),q=take(L,D,D),
                  k=take(L,D//2,D),v=take(L,D//2,D),o=take(L,D,D),
                  ffnnorm=take(L,D),gate=take(L,H,D),down=take(L,D,H),
                  up=take(L,H,D),norm=take(D))
    # The v0 checkpoint stores the legacy RoPE tables after the model.
    # It ties the classifier to the token embedding matrix.
    if start+T*D//Q != len(words):
        raise ValueError('unexpected checkpoint tail')
    return params


def quantize(x, limit=127):
    step = x.abs().amax(dim=-1,keepdim=True).clamp_min(1e-12)/limit
    return (x/step).round().clamp(-limit,limit).to(torch.int8),step


def error_split(matrix):
    """Fit scales per row using weights alone, with the same exception budget."""
    count = (matrix.shape[1]+15)//16
    # Include the magnitude baseline in the search so row SSE cannot regress.
    baseline = weight_planes(matrix, "mixed36")
    best = ((matrix-sum(q*step for q,step in baseline))**2).sum(1,keepdim=True)
    peak = matrix.abs().amax(dim=1, keepdim=True).clamp_min(1e-12)
    for i in range(1, 41):
        step = peak*(i/40)/3
        coarse = (matrix/step).round().clamp(-3,3).to(torch.int8)
        error = (matrix-coarse*step).abs()
        select = error.argsort(dim=1, descending=True, stable=True)[:, :count]
        mask = torch.zeros_like(matrix, dtype=torch.bool).scatter_(1, select, True)
        coarse = coarse.masked_fill(mask, 0)
        fine, scale = quantize(matrix.masked_fill(~mask, 0), 31)
        loss = (matrix-coarse*step-fine*scale).square().sum(1,keepdim=True)
        take = loss < best
        baseline = [(torch.where(take,q,old),torch.where(take,sc,old_sc))
                    for (old,old_sc),(q,sc) in zip(baseline,[(coarse,step),(fine,scale)])]
        best = torch.minimum(best, loss)
    return baseline


def weight_planes(matrix, mode):
    if mode == "mixed36_mse":
        return error_split(matrix)
    if mode != "mixed36":
        return [quantize(matrix, {"int8":127, "int6":31, "int3":3}[mode])]
    # Experimental split. Keep the largest 1/16 of each row in a separate
    # signed six-bit plane with its own scale. Both planes use real RTL dots.
    count = (matrix.shape[1]+15)//16
    indices = matrix.abs().argsort(dim=1, descending=True, stable=True)[:, :count]
    outliers = torch.zeros_like(matrix, dtype=torch.bool)
    outliers.scatter_(1, indices, True)
    return [quantize(matrix.masked_fill(outliers, 0), 3),
            quantize(matrix.masked_fill(~outliers, 0), 31)]


def words(array):
    for group in array.reshape(-1,16):
        yield group.tobytes()[::-1].hex()


class MatrixBinding:
    def __init__(self, params, image, mode="int8", rtl_head=False):
        self.rtl_head = rtl_head
        self.ranked = self.rank_changes = self.classifier_calls = 0
        self.last_token = None
        self.table = {}
        self.requests = self.dots = self.attentions = 0
        data = []
        matrices = [((name,l),params[name][l]) for name in ('q','k','v','o','gate','up','down')
                    for l in range(L)]
        for key, matrix in matrices+[(('emb',0),params['emb'])]:
            self.table[key] = []
            encoding = mode
            if mode=="mixed36_head6":
                encoding = "int6" if key==("emb",0) else "mixed36_mse"
            for q,step in weight_planes(matrix, encoding):
                padded = np.pad(q.numpy(),((0,0),(0,(-matrix.shape[1])%16)))
                self.table[key].append((len(data),padded,step.flatten()))
                data.extend(words(padded))
        capacity = 40000
        if len(data)>capacity:
            raise ValueError('ROM image exceeds programmed depth')
        image.write_text('\n'.join(data+['0']*(capacity-len(data)))+'\n')

    def __call__(self, key, x):
        self.classifier_calls += int(key==("emb",0))
        q,step = quantize(x)
        values = [self.project_plane(key, plane, q, step) for plane in self.table[key]]
        return sum(values)

    def project_plane(self, key, plane, q, step):
        offset, matrix, scale = plane
        padded = np.pad(q.numpy(),(0,matrix.shape[1]-len(q)))
        rows,width = matrix.shape
        request = [f'{offset} {rows} {width//16}',*words(padded)]
        rank = self.rtl_head and key==("emb",0)
        if rank:
            scales = (scale.double()/scale.max()*65535).round().to(torch.int64).numpy()
            request[0] = f'{-3-offset} {rows} {width//16}'
            request.extend(map(str, scales))
        self.request.write('\n'.join(request)+'\n')
        self.request.flush()
        result = np.array([int(self.response.readline()) for _ in range(rows)],dtype=np.int32)
        expected = matrix.astype(np.int32) @ padded.astype(np.int32)
        np.testing.assert_array_equal(result,expected,err_msg=str(key))
        self.requests+=1
        self.dots+=rows
        logits = torch.from_numpy(result).float()*step*scale
        if rank:
            token,score = map(int,self.response.readline().split())
            scores = expected.astype(np.int64)*scales
            if token!=int(scores.argmax()) or score!=int(scores.max()):
                raise ValueError("RTL vocabulary decision mismatch")
            self.last_token = token
            self.ranked += 1
            self.rank_changes += int(token!=int(logits.argmax()))
        return logits


    def attention(self, q, keys, values):
        def q88(x):
            return (x*256).round().clamp(-32768,32767).numpy().astype('<i2')
        def word(x):
            return x.tobytes()[::-1].hex()
        scale = 131  # round(256 * log2(e) / sqrt(8))
        queries, k, v = [q88(x) for x in (q,keys,values)]
        result=[]
        for h in range(K):
            pair = queries[h*2:h*2+2]
            self.request.write(f'-2 {len(k)} {scale}\n'+word(pair)+'\n')
            self.request.writelines(word(key[h])+' '+word(value[h])+'\n'
                                    for key,value in zip(k,v))
            self.request.flush()
            value = int(self.response.readline(),16)
            actual = np.frombuffer(value.to_bytes(32,'little'),dtype='<i2')
            expected=[]
            for head in pair:
                scores=(k[:,h].astype(np.int64) @ head.astype(np.int64))*scale//65536
                denominator=0
                maximum=int(scores[0])
                accumulator=np.zeros(D//Q,dtype=np.int64)
                for score,vec in zip(scores,v[:,h]):
                    next_max=max(maximum,int(score))
                    alpha=exp2_q15(maximum-next_max)
                    beta=exp2_q15(int(score)-next_max)
                    accumulator=(alpha*accumulator+16384)//32768+beta*vec.astype(np.int64)
                    denominator=(alpha*denominator+16384)//32768+beta
                    maximum=next_max
                expected.extend(np.clip((accumulator+denominator//2)//denominator,-32768,32767))
            np.testing.assert_array_equal(actual,expected)
            result.extend(actual.tolist())
            self.attentions+=1
        return torch.tensor(result,dtype=torch.float32)/256


class Decoder:
    def __init__(self, p, mat):
        self.p,self.mat = p,mat
        self.cache = torch.empty(2,L,T,K,D//Q)
        self.pos = 0

    @staticmethod
    def norm(x,weight):
        return x*torch.rsqrt(x.square().mean()+1e-5)*weight

    def step(self, token):
        p,mat,pos = self.p,self.mat,self.pos
        x = p['emb'][token]
        angle = pos*10000.0**(-torch.arange(0,D//Q,2)/(D//Q))
        phases = torch.polar(torch.ones_like(angle),angle)
        def rotate(x,heads):
            pairs = x.reshape(heads,-1,2)
            return torch.view_as_real(torch.view_as_complex(pairs)*phases).flatten(-2)
        for l in range(L):
            y = self.norm(x,p['attnorm'][l])
            q = rotate(mat(('q',l),y),Q)
            k = rotate(mat(('k',l),y),K)
            v = mat(('v',l),y).reshape(K,-1)
            self.cache[:,l,pos] = torch.stack([k,v])
            keys,values = self.cache[:,l,:pos+1]
            if isinstance(mat,MatrixBinding):
                attention=mat.attention(q,keys,values)
            else:
                keys=keys.repeat_interleave(Q//K,dim=1)
                values=values.repeat_interleave(Q//K,dim=1)
                score = torch.einsum('hd,thd->ht',q,keys)/(D//Q)**0.5
                attention = torch.einsum('ht,thd->hd',score.softmax(-1),values)
            x = x+mat(('o',l),attention.flatten())
            y = self.norm(x,p['ffnnorm'][l])
            x = x+mat(('down',l),torch.nn.functional.silu(mat(('gate',l),y))*mat(('up',l),y))
        self.pos+=1
        return mat(('emb',0),self.norm(x,p['norm']))


def evaluate_validation(params,binding,tokenizer,float_projection,path,stories):
    raw=path.read_bytes()
    records=[s.strip() for s in raw.decode('utf-8').split('<|endoftext|>') if s.strip()]
    if len(records)<stories:
        raise ValueError('insufficient records in validation text')
    sums=[0.,0.]
    positions=top1=top5=0
    squared=max_error=kl_sum=0.
    correct=[0,0]
    paired_nll=[]
    for index in range(stories):
        # Spread the deterministic sample across the file.
        before=sums.copy()
        text=records[index*len(records)//stories]
        tokens=[tokenizer.bos_id(),*tokenizer.encode(text)[:48]]
        ref,rtl=Decoder(params,float_projection),Decoder(params,binding)
        for token,target in zip(tokens,tokens[1:]):
            a,b=ref.step(token),rtl.step(token)
            positions+=1
            top1+=int(a.argmax()==b.argmax())
            top5+=len(set(a.topk(5).indices.tolist()) & set(b.topk(5).indices.tolist()))
            delta=a-b
            squared+=float(delta.square().sum())
            max_error=max(max_error,float(delta.abs().max()))
            log_ref,log_rtl=a.log_softmax(0),b.log_softmax(0)
            kl_sum+=float((log_ref.exp()*(log_ref-log_rtl)).sum())
            correct[0]+=int(a.argmax()==target)
            correct[1]+=int(b.argmax()==target)
            sums[0]-=float(log_ref[target])
            sums[1]-=float(log_rtl[target])
        paired_nll.append((sums[1]-before[1])-(sums[0]-before[0]))
    return dict(file_sha256=hashlib.sha256(raw).hexdigest(),stories=stories,positions=positions,
                float_next_token_correct=correct[0],rtl_next_token_correct=correct[1],
                mean_kl_nats=kl_sum/positions,story_delta_nll=paired_nll,
                top1_match=top1,mean_top5_overlap=top5/(5*positions),
                max_abs_error=max_error,logits_rmse=(squared/(V*positions))**0.5,
                float_perplexity=float(np.exp(sums[0]/positions)),
                rtl_perplexity=float(np.exp(sums[1]/positions)))


def evaluate(params, binding, tokenizer, decode_steps, validation=None, stories=8):
    def float_projection(key,x):
        name,l = key
        return (params[name] if name=='emb' else params[name][l]) @ x

    aggregate = dict(positions=0,top1_match=0,squared_error=0,max_abs_error=0.)
    outputs = []
    texts = ['Once upon a time, there was a little girl named Lily.',
             'The dog looked up at the moon and smiled.']
    for text in texts:
        tokens = [tokenizer.bos_id(),*tokenizer.encode(text)]
        ref,rtl = Decoder(params,float_projection),Decoder(params,binding)
        nll = [0.,0.]
        for i,token in enumerate(tokens):
            a,b = ref.step(token),rtl.step(token)
            error = a-b
            aggregate['positions']+=1
            aggregate['top1_match']+=int(a.argmax()==b.argmax())
            aggregate['squared_error']+=float(error.square().sum())
            aggregate['max_abs_error']=max(aggregate['max_abs_error'],float(error.abs().max()))
            if i+1<len(tokens):
                for j,logits in enumerate((a,b)):
                    nll[j]-=float(logits.log_softmax(0)[tokens[i+1]])
        sequences=[]
        for decoder, logits in [(ref,a),(rtl,b)]:
            seq=[]
            for _ in range(decode_steps):
                token=(binding.last_token if decoder is rtl and binding.rtl_head
                       else int(logits.argmax()))
                seq.append(token)
                if token==tokenizer.eos_id(): break
                logits=decoder.step(token)
            sequences.append(seq)
        outputs.append(dict(prompt=text,positions=len(tokens),float_ids=sequences[0],rtl_ids=sequences[1],
                          float_text=tokenizer.decode(sequences[0]),rtl_text=tokenizer.decode(sequences[1]),
                          float_perplexity=np.exp(nll[0]/(len(tokens)-1)),
                          rtl_perplexity=np.exp(nll[1]/(len(tokens)-1))))
    aggregate['logits_rmse']=(aggregate.pop('squared_error')/(V*aggregate['positions']))**0.5
    metrics=dict(aggregate=aggregate,generation=outputs)
    if validation is not None:
        metrics['validation']=evaluate_validation(params,binding,tokenizer,float_projection,validation,stories)
    return dict(metrics,matrices=binding.requests,dots=binding.dots,attention_groups=binding.attentions)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkpoint',type=Path,required=True)
    parser.add_argument('--tokenizer',type=Path,required=True)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--validation-text',type=Path)
    parser.add_argument('--stories',type=int,default=8,choices=range(1,33))
    parser.add_argument('--timeout',type=int,default=300,help='maximum live VCS session seconds')
    parser.add_argument('--decode',type=int,default=16,choices=range(1,65))
    parser.add_argument('--weights',choices=('int8','int6','int3','mixed36','mixed36_mse','mixed36_head6'),default='int8')
    parser.add_argument('--rtl-head',action='store_true',
                        help='use hardware row scaling and greedy selection for single-plane weights')
    args=parser.parse_args()
    if args.rtl_head and args.weights in ("mixed36","mixed36_mse"):
        parser.error("--rtl-head requires a single classifier weight plane")
    if hashlib.sha256(args.tokenizer.read_bytes()).hexdigest()!=TOKENIZER_SHA:
        raise ValueError('unexpected tokenizer hash')
    tokenizer=sp.SentencePieceProcessor(model_file=str(args.tokenizer))
    if tokenizer.vocab_size()!=V:
        raise ValueError('tokenizer vocabulary mismatch')
    out=args.out.resolve()
    out.mkdir(parents=True,exist_ok=False)
    env=dict(os.environ,TMPDIR=str(out),TMP=str(out),TEMP=str(out))
    params=read_checkpoint(args.checkpoint)
    binding=MatrixBinding(params,out/'weights.hex',args.weights,args.rtl_head)
    with (out/'compile.log').open('w') as log:
        subprocess.run(['vcs','-full64','-sverilog','-timescale=1ns/1ps','-ntb_opts','uvm-1.2','-top','tb_model_int8',
                        '-cc',env.get('VCS_CC','gcc'),'-cpp',env.get('VCS_CXX','g++'),
                        str(ROOT/'rtl_v3/taalas_int8_dot.sv'),str(ROOT/'rtl_v3/taalas_scaled_argmax.sv'),
                        str(ROOT/'rtl_v3/taalas_vocab_projection.sv'),str(ROOT/'rtl_v3/taalas_flash_decode_attention.sv'),str(HERE/'tb.sv'),'-o','simv'],
                       cwd=out,env=env,stdout=log,stderr=subprocess.STDOUT,check=True,timeout=360)
    for name in ('request','response'):
        os.mkfifo(out/name)
    if args.timeout<1:
        parser.error('timeout must be positive')
    def timed_out(signum,frame):
        raise TimeoutError('VCS session exceeded the requested deadline')

    signal.signal(signal.SIGALRM,timed_out)
    with ExitStack() as stack:
        log=stack.enter_context((out/'sim.log').open('w'))
        sim=subprocess.Popen(['./simv','+UVM_TESTNAME=model_test','+ROM=weights.hex',
                              '+REQUEST=request','+RESPONSE=response'],
                             cwd=out,env=env,stdout=log,stderr=subprocess.STDOUT)
        signal.alarm(args.timeout)
        try:
            binding.request=stack.enter_context((out/'request').open('w'))
            binding.response=stack.enter_context((out/'response').open())
            result=evaluate(params,binding,tokenizer,args.decode,args.validation_text,args.stories)
            binding.request.write('-1 0 0\n')
            binding.request.flush()
            if sim.wait(timeout=30):
                raise ValueError('simulation failed')
        finally:
            signal.alarm(0)
            if sim.poll() is None:
                sim.kill()
                sim.wait()
    transcript=(out/'sim.log').read_text()
    if any('UVM_'+level+' :    0' not in transcript for level in ('ERROR','FATAL')):
        raise ValueError('UVM raised errors')
    if '[NEW_UVM_PASS]' not in transcript or f'outputs={binding.dots} attention={binding.attentions}' not in transcript:
        raise ValueError('incomplete simulation')
    if args.rtl_head:
        if binding.ranked!=binding.classifier_calls:
            raise ValueError("incomplete classifier coverage")
        result.update(rtl_head_decisions=binding.ranked,scale_rounding_changes=binding.rank_changes)
    result.update(weight_mode=args.weights,checkpoint_sha=CHECKPOINT_SHA,tokenizer_sha=TOKENIZER_SHA)
    (out/'result.json').write_text(json.dumps(result,indent=2)+'\n')
    print(result['aggregate'],result['matrices'],result['dots'])
    if 'validation' in result: print(result['validation'])


if __name__=='__main__':
    main()

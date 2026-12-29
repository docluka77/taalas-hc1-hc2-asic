"""Generate external-only projection fixtures. Run as described in README.md."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import sys
import numpy as np
import torch

repo = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(repo / 'experiments/weight_arch_compare'))
import gen_architectures as gen
import reference

torch.set_num_threads(1)
torch.set_num_interop_threads(1)
ap = argparse.ArgumentParser()
ap.add_argument('--checkpoint', type=Path, required=True)
ap.add_argument('--work', type=Path, required=True)
args = ap.parse_args()
work = args.work.resolve()
if work == repo or repo in work.parents:
    raise ValueError('Keep all generated RTL, vectors and simulator outputs outside the repository')
work.mkdir(exist_ok=False, parents=True)
def digest(p):
    return sha256(p.read_bytes()).hexdigest()
check = digest(args.checkpoint)
assert check == json.loads((repo/'results/taalas_20261218_stories260k_int8_int10.json').read_text())['checkpoint_sha256']
model = reference.checkpoint(args.checkpoint)
rec = dict(checkpoint_sha256=check, generator_sha256=digest(Path(gen.__file__)),
           reference_sha256=digest(Path(reference.__file__)), stimulus={}, projections={}, blocks=[])
# Reference traces only supply inputs. No testbench output goes back into the model.
ref = reference.Fixed(model, 10)
token = 1
xs, osrc, tokens = [], [], []
def act(a):
    return np.rint(127 * a.astype(np.float64) / max(1, int(np.max(np.abs(a))))).astype(np.int64)
for i in range(8):
    tokens.append(token)
    states, logits = ref.step(token)
    xs.append(act(states[0,1]))
    osrc.append(act(states[0,'attention']))
    token = int(np.argmax(logits))
prng = np.random.default_rng(260)
stress = np.vstack([np.zeros(64), np.full(64,127), np.full(64,-128), np.tile([127,-128],32),
                    np.eye(64,dtype=int), prng.integers(-128,128,size=(256,64))]).astype(np.int64)
xq, xo = [np.vstack([a,stress]) for a in (xs,osrc)]
rec['stimulus'] = dict(token_inputs=tokens, per_block=len(xq), reference_inputs=8, directed=4,
                       basis=64, random=256, pcg64_seed=260,
                       activation_rule="rint(127 * a / max(1, max(abs(a)))) on each signed reference vector",
                       qkv_source="layer 0 attention RMSNorm", o_source="layer 0 attention output before O",
                       feedback="INT10 head fixed-point reference, greedy from BOS 1")
assert len(xq)==332 and np.max(np.abs(xq))<=128
def encode(a, bits):
    return ''.join(f'{int(n)&((1<<bits)-1):0{bits//4}x}' for n in np.asarray(a).flatten()[::-1])
def emit(name, values, bits):
    (work/name).write_text(''.join(encode(row,bits)+'\n' for row in values))

def check_codes(rows):
    """Independent order-statistic check for the selected checkpoint."""
    eff = []
    for v in rows:
        scale = max(sorted(abs(float(a)) for a in v)[-5]/3,1e-8)
        idx = sorted(range(64),key=lambda k:abs(float(v[k])),reverse=True)
        assert abs(v[idx[3]]) != abs(v[idx[4]])
        eff.append([max(-32,min(31,round(float(a)/(scale/4)))) if k in idx[:4]
                    else max(-4,min(3,round(float(a)/scale))) for k,a in enumerate(v)])
    return np.array(eff,dtype=np.int64)

def composition(matrix):
    odd = Counter()
    terms = Counter()
    digits = Counter()
    for row in matrix:
        for c,v in enumerate(row):
            cs = gen.to_csd(int(v))
            dec = gen.decompose_odd_multiples(int(v))
            assert int(v)==sum(s*(b<<k) for s,b,k in dec)==sum(s*(1<<k) for s,k in cs)
            assert all(b[1]>a[1]+1 for a,b in zip(cs,cs[1:]))
            for s,b,k in dec:
                odd[c,b]+=1
            terms[len(dec)]+=1
            digits[len(cs)]+=1
    return dict(zero=terms[0],single=terms[1],double=terms[2],csd_terms=sum(n*c for n,c in digits.items()),
                cse_terms=terms[1]+2*terms[2],lane_generators={str(b):sum(k==b for c,k in odd) for b in (1,3,5,7)},
                uses={str(b):sum(n for (c,k),n in odd.items() if k==b) for b in (1,3,5,7)})
def record(key,mat,src,sv,top,kind):
    # Compare RTL against plain signed multiplication, with no CSD or CSE in the oracle.
    products = src[:,None,:]*mat[None,:,:]
    group = products.reshape(len(src),16,4,16).sum(axis=-1)
    out = src@mat.T
    assert (group.sum(axis=-1)==out).all()
    assert np.max(np.abs(group)) < 2**19 and np.max(np.abs(out)) < 2**23
    target=work/(top+'.sv')
    target.write_text(sv)
    emit(key+'.part',group,20)
    emit(key+'.dot',out,24)
    rec['blocks'].append(dict(key=key,encoding=kind,top=top,source='o' if src is xo else 'qkv',
           rtl_sha256=digest(target),oracle_sha256=digest(work/(key+'.dot')),**composition(mat)))
    return group,out
emit('qkv.stim',xq,8)
emit('o.stim',xo,8)
for name in 'qkvo':
    rows=model[name][0]
    base,outs,mixed=gen.quantize_hc1_3b6b(rows,num_outliers=4)
    assert np.array_equal(mixed,check_codes(rows)) and np.array_equal(mixed,base+outs)
    assert np.all((outs!=0).sum(axis=1)==4)
    src=xo if name=='o' else xq
    rec['projections'][name]=dict(shape=list(rows.shape),slices=len(rows)//16,
        slots=int(rows.size),outliers=int((outs!=0).sum()),zero=int((mixed==0).sum()),
        terms=sum(composition(block)['cse_terms'] for block in np.split(mixed,len(rows)//16)))
    for b in range(len(rows)//16):
        block=mixed[b*16:b*16+16]
        key=name+str(b)
        top='block_'+key
        comment='Independent projection fixture '+key
        if key=='q0':
            top='arch5b_hc1_3b6b_cse'
            comment='Arch 5b: Taalas HC1 3-bit Base + 6-bit Outlier Hardwired Fused Fabric'
        group,out=record(key,block,src,gen.gen_arch5_hardwired_cse(block,top,comment),top,'3b6b')
        if key=='q0':
            q0=block.copy()
            sample=(group[0],out[0],base[:16],outs[:16])
fp=model['q'][0,:16]
wi,_=gen.weights(fp,8)
record('csd',wi,xq,gen.gen_arch4_hardwired_csd(wi),'arch4_hardwired_csd','int8')
record('cse',wi,xq,gen.gen_arch5_hardwired_cse(wi,'arch5_hardwired_cse',
       'Arch 5: Hardwired Fused Compute Fabric (INT8 CSE)'),'arch5_hardwired_cse','int8')
assert (wi==0).sum()==11 and (q0==0).sum()==264
# Select a genuine signed outlier using two terms and a shared nontrivial multiple.
candidates=[]
for c in range(64):
    for r in range(16):
        val=int(q0[r,c])
        dec=gen.decompose_odd_multiples(val)
        if len(dec)!=2 or abs(val)<8 or abs(xs[0][c])<3:
            continue
        for _,odd,_ in dec:
            if odd==1: continue
            share=[i for i in range(16) if i!=r and any(b==odd for s,b,k in gen.decompose_odd_multiples(int(q0[i,c])))]
            if share:
                candidates.append((len(share),len(gen.to_csd(int(wi[r,c]))),abs(int(xs[0][c])),r,c,odd,share))
_,_,_,r,c,odd,share=max(candidates)
g,y,base,outs=sample
s=float(np.sort(np.abs(fp[r]))[-5])/3
a=int(xs[0][c])
def trace(v):
    terms=gen.decompose_odd_multiples(int(v))
    ds=gen.to_csd(int(v))
    return dict(coefficient=int(v),product=int(v)*a,csd=ds,csd_products=[sign*(a<<shift) for sign,shift in ds],
                cse=terms,cse_products=[sign*((a*b)<<sh) for sign,b,sh in terms])
u=int(base[r]@xs[0])
z=int(outs[r]@xs[0])
assert u+z==y[r] and outs[r,c]!=0
rec['example']=dict(input_index=0,row=r,column=c,activation=a,activation_bits=format(a&255,'08b'),
    fp32=float(fp[r,c]),base_scale=s,outlier_scale=s/4,base_peak=float(np.sort(np.abs(fp[r]))[-5]),
    int8_step=float(np.max(np.abs(fp[r]))/127),int8=trace(wi[r,c]),mixed=trace(q0[r,c]),
    shared_multiple=odd,other_rows=[dict(row=i,**trace(q0[i,c])) for i in share],
    groups=g[r].tolist(),group_hex=[encode([v],20) for v in g[r]],sum=int(y[r]),sum_hex=encode([y[r]],24),
    base_dot=u,outlier_dot=z,aligned_quarter_units=4*u+z,
    example_onehot_result=int(q0[r,c]),selected_outputs=[int(out) for out in y[:4]])
(work/'summary.json').write_text(json.dumps(rec,indent=2)+'\n')

# One instance per independent row group. No model integration, scaling or cross-block feedback.
sv = ["""\x60timescale 1ns/1ps
module tb;
    localparam N=332;
    reg clk=0, rst_n=0, valid_i=0;
    always #10 clk=~clk;
    reg [511:0] qkv[0:N-1], o[0:N-1];
    reg [511:0] aq,ao;
    integer id0=-1,id1=-1,id2=-1,n=0,cycles=0;
    integer count=0,partial=0,completed=0;
    initial begin
      $readmemh("qkv.stim",qkv);
      $readmemh("o.stim",o);
    end
"""]
checks=[]
for m in rec['blocks']:
    key=m['key']
    bus='ao' if m['source']=='o' else 'aq'
    sv.append(f"""
    wire [383:0] y_{key};
    wire v_{key};
    reg [383:0] dot_{key}[0:N-1];
    reg [1279:0] part_{key}[0:N-1];
    initial begin
      $readmemh("{key}.dot",dot_{key});
      $readmemh("{key}.part",part_{key});
    end
    {m['top']} u_{key}(.clk(clk),.rst_n(rst_n),.valid_i(valid_i),
      .act_vec_i({bus}),.valid_o(v_{key}),.out_vec_o(y_{key}));""")
    checks.append(f"""
      if (v_{key} !== (id2>=0)) $fatal(1,"{key} valid edge %0d",cycles);
      if (id1>=0) begin
        for (int r=0;r<16;r++) for (int g=0;g<4;g++) begin
          if (u_{key}.sub_s2_q[r][g] !== part_{key}[id1][(4*r+g)*20+:20])
            $fatal(1,"{key} partial %0d %0d %0d",id1,r,g);
          partial++;
        end
      end
      if (id2>=0) begin
        if (y_{key} !== dot_{key}[id2]) $fatal(1,"{key} output %0d",id2);
        count+=16;
      end""")
sv.append("""
    initial begin
      repeat(3) @(negedge clk);
      rst_n=1;
      while (n<N || id0>=0 || id1>=0 || id2>=0) begin
        valid_i=(n<N) && (cycles%17!=13);
        id2=id1; id1=id0; id0=valid_i?n:-1;
        aq=valid_i?qkv[n]:0; ao=valid_i?o[n]:0;
        if (valid_i) n++;
        @(posedge clk); #1;
        if (id0==0) $display("INPUT edge=%0d x34=%h m3=%h",cycles,u_q0.x_q[34],u_q0.m3[34]);
        if (id1==0) $display("PART edge=%0d groups=%h,%h,%h,%h",cycles,
           u_q0.sub_s2_q[12][0],u_q0.sub_s2_q[12][1],u_q0.sub_s2_q[12][2],u_q0.sub_s2_q[12][3]);
        if (id2==0) $display("OUTPUT edge=%0d row12=%h",cycles,y_q0[12*24+:24]);
        if (id2==46) $display("BASIS column=34 row12=%h",y_q0[12*24+:24]);
        if (id2>=0) completed++;
""")
sv.extend(checks)
sv.append("""
        cycles++;
        @(negedge clk);
      end
      if (count!=14*16*N || partial!=14*64*N || completed!=N) $fatal(1,"Counting error");
      $display("FIXED_PASS vectors=%0d blocks=14 dots=%0d groups=%0d cycles=%0d",completed,count,partial,cycles);
      $finish;
    end
endmodule
""")
(work/'tb.sv').write_text('\n'.join(sv)+'\n')
(work/'files.f').write_text('\n'.join(m['top']+'.sv' for m in rec['blocks'])+'\ntb.sv\n')

"""Run an arbitrary prompt through a compiled Stories RTL simulation and check it."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time

from check import check_case, check_uvm
from prepare import hardware, assets, image, load, CHECKPOINT_SHA, TOKENIZER_SHA
from reference import checkpoint


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('build',type=Path,help='stories_rtl directory containing simv')
    ap.add_argument('--prompt',required=True)
    ap.add_argument('--tokens',type=int,default=64,help='maximum generated tokens, including EOS')
    ap.add_argument('--ignore-eos',action='store_true',help='exercise the full requested number of steps even after EOS')
    ap.add_argument('--out',type=Path,required=True,help='fresh output directory')
    args=ap.parse_args()
    sim=(args.build/'simv').resolve(strict=True)
    params,tok=load()
    ids=[tok.bos_id(),*tok.encode(args.prompt)]
    if args.tokens<1 or len(ids)+args.tokens-1>512:
        ap.error(f'prompt has {len(ids)} IDs including BOS, require 1 <= tokens <= {513-len(ids)}')
    root=args.out.resolve()
    root.mkdir(parents=True,exist_ok=False)
    hw=hardware(args.build)
    image(params,root,hw['head_bits'])
    req=dict(name='custom',ids=ids,outputs=args.tokens,stop=not args.ignore_eos,stall=False,targets=[])
    with (root/'custom.txt').open('w') as f:
        print(len(ids),args.tokens,int(req['stop']),tok.eos_id(),0,*ids,file=f)
    command=[str(sim),'+UVM_TESTNAME=stories_test','+ntb_random_seed=8800',
             '+UVM_VERBOSITY=UVM_LOW','+ROOT='+str(root),'+CASE=custom']
    start=time.monotonic()
    with (root/'sim.log').open('w') as log:
        subprocess.run(command,cwd=root,stdout=log,stderr=subprocess.STDOUT,timeout=1800,check=True)
    elapsed=time.monotonic()-start
    log=(root/'sim.log').read_text()
    result=check_case(root/'events.txt','greedy',[req],checkpoint(assets()/'stories260K.bin'),tok,hw['head_bits'])
    check_uvm(log,result)
    result.update(case='custom',hardware=hw,stop_on_eos=req['stop'],answer_limit=args.tokens,prompt_text=args.prompt,prompt_ids=ids,checkpoint=CHECKPOINT_SHA,
                  tokenizer=TOKENIZER_SHA,image=hashlib.sha256((root/'image.txt').read_bytes()).hexdigest(),
                  simulator_wall_seconds=elapsed)
    (root/'verified.json').write_text(json.dumps(result,indent=2,allow_nan=False)+'\n')
    row=result['requests'][0]
    print('RTL continuation',row['rtl_text'])
    print('FP32 continuation',row['fp32_text'])
    print('Verified',result['logits_checked'],'logits, common prefix',row['common_prefix'],'tokens')
    print('TTFT cycles',row['ttft_cycles'],'mean decode cycles',row.get('mean_gap_cycles'))


if __name__=='__main__':
    main()

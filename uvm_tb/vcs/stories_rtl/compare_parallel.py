"""Compare the frozen asynchronous traces with three independently verified SRAM builds."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from check import CASES, check_uvm, require
from receipt import timing, digest

HERE=Path(__file__).resolve().parent
REPO=HERE.parents[2]


def semantic(path,body_only=False):
    # Exclude cycle stamps. Preserve request boundaries, all data, counters
    # and flags. For identical teacher histories also compare the body alone.
    h=hashlib.sha256()
    # Adjacent rows can emit a projection and the previous residual together.
    # Canonicalize T interleaving only. Replay already checked each stage order.
    taps=[]
    with path.open('rb') as f:
        for line in f:
            kind=line[:1]
            if kind==b'T':
                taps.append(line)
                continue
            if kind==b'R':
                for tap in sorted(taps):
                    h.update(tap)
                taps.clear()
            if kind==b'B':
                line=b'B\n'
            elif kind in (b'I',b'R'):
                fields=line.split()
                del fields[1]
                if body_only and kind==b'R':
                    del fields[2]
                line=b' '.join(fields)+b'\n'
            elif body_only and kind==b'L':
                continue
            h.update(line)
    require(not taps,'unterminated position')
    return h.hexdigest()


def analyze(root,name,expected):
    data=json.loads((root/'verified.json').read_text())
    require([r['case'] for r in data['results']]==CASES,'incomplete '+name)
    require(digest(root/'image.txt')==data['image'],'image changed')
    if expected:
        hw=data['hardware']
        require((hw['rows'],hw['head_bits'])==expected and len(hw['macro_models'])==4,'wrong SRAM build')
        test=subprocess.run([sys.executable,'-B',str(HERE/'test_checker.py'),str(root)],
                            check=True,stdout=subprocess.PIPE,text=True)
        data['mutations_rejected']=[line.split()[1] for line in test.stdout.splitlines() if line.startswith('REJECT ')]
        require(len(set(data['mutations_rejected']))==12,'mutation coverage')
    for i,r in enumerate(data['results']):
        case=root/f'{i+1:02d}_stories_test_{8600+i}'
        check_uvm((case/'sim.log').read_text(),r)
        trace=case/'events.txt'
        timing(trace,r,slope=20)
        r['semantic_sha256']=semantic(trace)
        if r['case']=='quality':
            r['body_sha256']=semantic(trace,True)
        r['trace_sha256']=digest(trace)
        r['errors_vs_fp32']={k:v for k,v in r['errors_vs_fp32'].items()
                             if k=='logits' or k.endswith('/layer_output')}
        if r['case']=='quality':
            # The full local receipt retains each individual story digest.
            r['stories']=len(r.pop('requests'))
    data['totals']={k:sum(r[k] for r in data['results']) for k in
                    ('positions','layer_outputs','stage_lanes','stage_bits','logits_checked',
                     'logit_bits','kv_group_reads','kv_group_writes','fp32_top1_matches')}
    return data


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    for key in ('baseline','serial','parallel','wide','bos8','bos10','out'):
        ap.add_argument('--'+key,type=Path,required=True)
    a=ap.parse_args()
    result={name:analyze(getattr(a,name),name,expected) for name,expected in
            [('baseline',None),('serial',(1,8)),('parallel',(4,8)),('wide',(4,10))]}
    old=result['baseline']
    for name,new in result.items():
        require(all(new[k]==old[k] for k in ('checkpoint','tokenizer','corpus')),'workload provenance')
        if name!='wide':
            require(new['image']==old['image'],'INT8 ABI or image changed')
            for before,after in zip(old['results'],new['results']):
                require(before['semantic_sha256']==after['semantic_sha256'],'changed INT8 trace '+name)
        require(new['results'][3]['body_sha256']==old['results'][3]['body_sha256'],'teacher-forced body')
    for before,after in zip(result['parallel']['results'],result['wide']['results']):
        require(before['cycle_intercept']==after['cycle_intercept'],'head cadence')
    sweep=json.loads((a.wide/'head_sweep.json').read_text())['10']
    quality=result['wide']['results'][3]
    require(sweep['fp32_matches']==quality['fp32_top1_matches'] and
            abs(sweep['rmse']-quality['errors_vs_fp32']['logits']['rmse'])<1e-9,'head sweep')
    for name,root in [('parallel',a.bos8),('wide',a.bos10)]:
        item=json.loads((root/'verified.json').read_text())
        require(item['hardware']==result[name]['hardware'] and item['image']==result[name]['image'],
                'BOS configuration')
        require(item['prompt_ids']==[1] and item['positions']==512 and
                item['requests'][0]['answers']==512 and not item['stop_on_eos'],'BOS coverage')
        require(item['checkpoint']==old['checkpoint'] and item['tokenizer']==old['tokenizer'],'BOS assets')
        check_uvm((root/'sim.log').read_text(),item)
        timing(root/'events.txt',item,slope=20)
        require(item['cycle_intercept']==result[name]['results'][2]['cycle_intercept'],'BOS timing')
        item['trace_sha256']=digest(root/'events.txt')
        result[name]['bos_only']={k:v for k,v in item.items() if k!='errors_vs_fp32'}
    sources=[HERE/n for n in ('prepare.py','reference.py','check.py','tb.sv','tests.tsv','compare_parallel.py','generate.py','test_checker.py','head_sweep.py','receipt.py','../run.py')]
    sources+=[REPO/'rtl_v3'/f'taalas_{part}.sv' for part in
              ('stories260k_top','stories_sram','flash_decode_attention')]
    result['sources']={str(p.resolve().relative_to(REPO)):digest(p) for p in sources}
    a.out.write_text(json.dumps(result,indent=2,allow_nan=False)+'\n')
    print('Both INT8 traces match the original. All teacher-forced Transformer traces match.')


if __name__=='__main__':
    main()

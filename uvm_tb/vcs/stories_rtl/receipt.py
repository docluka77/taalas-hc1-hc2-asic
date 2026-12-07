"""Collect portable verified metrics without copying prompts from the corpus or tool logs."""
import argparse
import csv
import hashlib
import json
import sys
import subprocess
from pathlib import Path

from check import require, check_uvm, CASES

HERE=Path(__file__).resolve().parent
VCS=HERE.parent
REPO=VCS.parents[1]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def address_sensitivity(path,depth):
    # Show that masking each tested bit would change a value actually checked
    # by UVM, even with the same preceding KV history at that position.
    sys.path.insert(0,str(REPO/'golden_model'))
    from hc1_layer_reference import layer, rom
    lines=path.read_text().splitlines()
    require(len(lines)==16*depth,'directed vector count')
    history=[]
    changed=[]
    for pos,line in enumerate(lines[::depth]):
        fields=line.split()
        token=int(fields[0])
        expected=int(fields[11],16)
        if 1<=pos<=12:
            bit=pos+7
            require(token==(53 | (1<<bit)),'missing directed bit')
            alias=layer(rom(0x5441e000,0,53)%(1<<96),0,history.copy())[-1]
            require(alias!=expected,f'layer output insensitive to bit {bit}')
            changed.append(bit)
        payload=rom(0x5441e000,token>>18,token%2**18)%(1<<96)
        require(layer(payload,0,history)[-1]==expected,'full address vector')
    return changed


def trajectory(path):
    # Prompt segmentation can change timestamps and answer flags. All data
    # events, winners and the cumulative number of KV reads must still agree.
    with path.open() as trace:
        for line in trace:
            if line.startswith(('B ','I ')):
                continue
            if line.startswith('R '):
                _,_,pos,winner,_,last,reads=line.split()
                yield ('R',pos,winner,reads)
                if int(last):
                    return
            else:
                yield line


def compare_prefix(prompt_trace,bos_trace):
    autonomous=trajectory(bos_trace)
    positions=0
    for item in trajectory(prompt_trace):
        require(item==next(autonomous,None),f'prompt segmentation mismatch at {positions}')
        if isinstance(item,tuple):
            positions+=1
    return positions


def timing(path,row,slope=5):
    # Audit the published cycle fit on every dependent interval, including
    # the first and last intervals of each unstalled generation.
    n=-1
    intercept=None
    intervals=0
    previous=None
    with path.open() as trace:
        for line in trace:
            if line.startswith('B '):
                n+=1
                previous=None
            elif line.startswith('R '):
                cycle,pos,_,answer,_,_=map(int,line.split()[1:])
                if not answer or row['requests'][n]['stalled']:
                    continue
                if previous is not None:
                    if intercept is None:
                        intercept=cycle-previous-slope*pos
                    require(cycle-previous==intercept+slope*pos,f'cycle fit changed at {path} position {pos}')
                    intervals+=1
                previous=cycle
    require(n+1==len(row['requests']) and intervals==sum(
        q['decode_intervals'] for q in row['requests'] if not q['stalled']),'timing coverage')
    row['cycle_slope']=slope
    row['cycle_intercept']=intercept
    row['unstalled_intervals_matching_cycle_fit']=intervals


def suites(root,names):
    with (root/'results.tsv').open() as f:
        rows=list(csv.DictReader(f,delimiter='\t'))
    result={}
    for name in names:
        expected=[line.split('\t')[:2] for line in (VCS/name/'tests.tsv').read_text().splitlines()
                  if line.strip() and not line.startswith('#')]
        selected=[r for r in rows if r['suite']==name]
        require([[r['test'],r['seed']] for r in selected]==expected and
                all(r['verdict']=='PASS' for r in selected),f'incomplete suite {name}')
        result[name]=len(selected)
    return result


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('stories_run',type=Path)
    ap.add_argument('address_run',type=Path)
    ap.add_argument('--example',type=Path,action='append',default=[],help='verified generate.py output')
    a=ap.parse_args()
    root=a.stories_run/'stories_rtl'
    data=json.loads((root/'verified.json').read_text())
    require([r['case'] for r in data['results']]==CASES,'missing replay')
    require(digest(root/'image.txt')==data['image'],'image changed')
    data['suites']=suites(a.stories_run,['stories_rtl'])
    data['suites'].update(suites(a.address_run,['hc1_full_id','reticle_full_id',
                                                'hc1_embeddings','reticle_embeddings','reticle_sweep']))
    data['address_bits_observable_at_layer_zero']={
        name:address_sensitivity(a.address_run/name/'directed.hex',depth)
        for name,depth in [('hc1_full_id',4),('reticle_full_id',32)]}
    sweep=json.loads((a.address_run/'reticle_sweep/bench.json').read_text())
    require(len(sweep)==data['suites']['reticle_sweep'],'missing legacy sweep replay')
    keys=['positions','layer_outputs','stage_lanes','stage_bits','logits_checked','logit_bits',
          'kv_group_reads','kv_group_writes']
    data['totals']={k:sum(r[k] for r in data['results']) for k in keys}
    for i,r in enumerate(data['results']):
        case=root/f'{i+1:02d}_stories_test_{8600+i}'
        check_uvm((case/'sim.log').read_text(),r)
        timing(case/'events.txt',r)
        r['trace_sha256']=digest(case/'events.txt')
    data['first_difference_replay']=json.loads((root/'divergence.json').read_text())
    data['software_head_sweep']=json.loads((root/'head_sweep.json').read_text())
    data['extra_runs']=[]
    for example in a.example:
        r=json.loads((example/'verified.json').read_text())
        require(all(r[k]==data[k] for k in ('image','checkpoint','tokenizer')),'example provenance')
        check_uvm((example/'sim.log').read_text(),r)
        require(r['logits_checked']==512*r['positions'],'incomplete example')
        timing(example/'events.txt',r)
        first=json.loads((root/'requests.json').read_text())['cases']['greedy'][0]['ids']
        if (r['prompt_ids']==[1] and r['positions']==512 and
                r['requests'][0]['rtl_ids'][:len(first)-1]==first[1:]):
            prompt=root/'02_stories_test_8601/events.txt'
            matched=compare_prefix(prompt,example/'events.txt')
            require(matched==data['results'][1]['requests'][0]['positions'],'partial trajectory')
            r['matched_teacher_forced_then_free_positions']=matched
        r['trace_sha256']=digest(example/'events.txt')
        data['extra_runs'].append({k:v for k,v in r.items() if k!='errors_vs_fp32'})
    negative=subprocess.run([sys.executable,'-B',str(HERE/'test_checker.py'),str(root)],
                            stdout=subprocess.PIPE,text=True,check=True)
    data['rejected_trace_mutations']=[line.split()[1] for line in negative.stdout.splitlines()
                                      if line.startswith('REJECT ')]
    require(len(set(data['rejected_trace_mutations']))==12,'mutation coverage')
    counts=('positions','layer_outputs','stage_lanes','stage_bits','logits_checked','logit_bits',
            'kv_group_reads','kv_group_writes','fp32_top1_matches','unstalled_intervals_matching_cycle_fit')
    data['including_extra_runs']={k:sum(r[k] for r in data['results']+data['extra_runs']) for k in counts}
    paths=[REPO/'rtl_v3'/f'taalas_{part}.sv' for part in
           ('stories260k_top','stories_sram','flash_decode_attention','hc1_chip_top','hc1_32layer_reticle_top')]
    paths+=[HERE/f for f in ('tb.sv','prepare.py','reference.py','check.py','diagnose.py','head_sweep.py','test_checker.py','generate.py','receipt.py','tests.tsv')]
    data['sources']={str(p.relative_to(REPO)):digest(p) for p in paths}
    (root/'receipt.json').write_text(json.dumps(data,indent=2,allow_nan=False)+'\n')
    print(data['suites'],data['totals'])


if __name__=='__main__':
    main()

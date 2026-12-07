"""Check every new trace against the frozen four-row run at the same precision."""
import argparse
from collections import defaultdict
import csv
import hashlib
import json
from pathlib import Path
import subprocess
import sys

from check import CASES, check_uvm, require
from receipt import digest, timing

HERE=Path(__file__).resolve().parent
REPO=HERE.parents[2]


def read(path):
    return json.loads(path.read_text())


def stream(path):
    # Preserve order within every stage and within each set of group events.
    # Parallel stores now precede all four completions. Independent replay
    # enforces the per-stage protocol before this cross-revision comparison.
    h=hashlib.sha256()
    staged=defaultdict(list)
    with path.open('rb') as f:
        for line in f:
            kind=line[:1]
            if kind==b'T':
                staged[tuple(line.split(None,3)[:3])].append(line)
                continue
            if kind in (b'S',b'F'):
                staged[(kind,)].append(line)
                continue
            if kind==b'R':
                for key in sorted(staged):
                    for sample in staged[key]:
                        h.update(sample)
                staged.clear()
            if line.startswith((b'B ',b'I ',b'R ')):
                fields=line.split()
                del fields[1]
                line=b' '.join(fields)+b'\n'
            h.update(line)
    require(not staged,'incomplete position')
    return h.hexdigest()


def compare(old,new,prior,current):
    check_uvm((new/'sim.log').read_text(),current)
    a,b=old/'events.txt',new/'events.txt'
    require(digest(a)==prior['trace_sha256'],'old trace differs from published receipt')
    semantic=stream(a)
    require(semantic==stream(b),'changed stage, KV, logits, feedback or result '+str(b))
    timing(b,current,5)
    for key in ('positions','layer_outputs','stage_lanes','stage_bits','logits_checked','logit_bits',
                'kv_group_reads','kv_group_writes','fp32_top1_matches'):
        require(prior[key]==current[key],key)
    current['trace_sha256']=digest(b)
    current['same_as_baseline_sha256']=semantic
    if 'targets' in current and current['case']=='quality':
        for key in ('targets','rtl_next_correct','fp32_next_correct','rtl_ppl','fp32_ppl'):
            require(abs(prior[key]-current[key])<1e-10,key)
        current['stories']=len(current.pop('requests'))
    current['errors_vs_fp32']={k:v for k,v in current['errors_vs_fp32'].items()
                               if k=='logits' or k.endswith('/layer_output')}
    return current


def analyze(old,build,old_bos,bos,prior,bits):
    data=read(build/'verified.json')
    for key in ('checkpoint','tokenizer','corpus','image','hardware'):
        require(data[key]==prior[key],'different '+key)
    require(data['hardware']['head_bits']==bits and data['hardware']['rows']==4,'configuration')
    require(digest(build/'image.txt')==data['image'],'image hash')
    require([r['case'] for r in data['results']]==CASES,'incomplete regression')
    for i,r in enumerate(data['results']):
        case=f'{i+1:02d}_stories_test_{8600+i}'
        compare(old/case,build/case,prior['results'][i],r)
    item=read(bos/'verified.json')
    require(item['hardware']==data['hardware'] and item['image']==data['image'],'BOS configuration')
    require(item['positions']==512 and item['prompt_ids']==[1] and not item['stop_on_eos'],'BOS length')
    data['bos_only']=compare(old_bos,bos,prior['bos_only'],item)
    rows=data['results']+[item]
    require(len({r['cycle_intercept'] for r in rows if r['cycle_intercept'] is not None})==1,'cadence')
    data['totals']={k:sum(r[k] for r in rows) for k in
        ('positions','layer_outputs','stage_lanes','stage_bits','logits_checked','logit_bits',
         'kv_group_reads','kv_group_writes','unstalled_intervals_matching_cycle_fit')}
    test=subprocess.run([sys.executable,'-B',str(HERE/'test_checker.py'),str(build)],
                        check=True,stdout=subprocess.PIPE,text=True)
    bad=[line.split()[1] for line in test.stdout.splitlines() if line.startswith('REJECT ')]
    require(len(set(bad))==12,'mutation coverage')
    data['rejected_mutations']=bad
    for case in ('long','bos_only'):
        before=prior['results'][2] if case=='long' else prior['bos_only']
        now=rows[2] if case=='long' else item
        a=before['requests'][0]['mean_gap_cycles']
        b=now['requests'][0]['mean_gap_cycles']
        now['same_clock_speedup']=a/b
        now['baseline_cycles']=a
        require(b<a,'no speedup')
    return data


def measured_gaps(path):
    previous=None
    gaps=[]
    with path.open() as trace:
        for line in trace:
            if line.startswith('R '):
                cycle,pos,_,answer,_,_=map(int,line.split()[1:])
                require(answer==1 and pos==(0 if previous is None else len(gaps)+1),'BOS order')
                if previous is not None:
                    gaps.append(cycle-previous)
                previous=cycle
    require(len(gaps)==511,'BOS gap count')
    return gaps


def write_gaps(a):
    old8=measured_gaps(a.old/'bos_rtl4/events.txt')
    old10=measured_gaps(a.old/'bos_rtl10/events.txt')
    new8=measured_gaps(a.runs/'bos8/events.txt')
    new10=measured_gaps(a.runs/'bos10/events.txt')
    require(old8==old10 and new8==new10,'precision changed BOS cadence')
    with (a.runs/'decode_cycles.csv').open('w',newline='') as f:
        writer=csv.writer(f,lineterminator='\n')
        writer.writerow(['position','old_int8_cycles','old_int10_cycles','new_int8_cycles',
                         'new_int10_cycles','same_clock_speedup'])
        for pos,(a8,a10,b8,b10) in enumerate(zip(old8,old10,new8,new10),1):
            writer.writerow([pos,a8,a10,b8,b10,f'{a8/b8:.8f}'])


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('old',type=Path,help='previous stories_parallel runs directory')
    ap.add_argument('runs',type=Path,help='new runs containing v8, v10, bos8, bos10')
    a=ap.parse_args()
    baseline=REPO/'docs/benchmark_data/stories_parallel.json'
    result={'baseline_sha256':digest(baseline)}
    for bits,name,n in [(8,'parallel',4),(10,'wide',10)]:
        result[name]=analyze(a.old/f'rtl{n}/stories_rtl',a.runs/f'v{bits}/stories_rtl',
            a.old/f'bos_rtl{n}',a.runs/f'bos{bits}',read(baseline)[name],bits)
        print(name,result[name]['totals'],flush=True)
    require(result['parallel']['bos_only']['cycle_intercept']==result['wide']['bos_only']['cycle_intercept'],
            'head timing differs')
    write_gaps(a)
    result['decode_cycles_csv_sha256']=digest(a.runs/'decode_cycles.csv')
    (a.runs/'compared.json').write_text(json.dumps(result,indent=2,allow_nan=False)+'\n')


if __name__=='__main__':
    main()

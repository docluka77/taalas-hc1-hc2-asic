"""Assemble portable evidence from the verified Stories pipeline runs."""
import argparse
import csv
import json
from pathlib import Path
import re

from check import require
from compare_pipeline import HERE, REPO, read
from receipt import digest
from prove_flash_pair import harness


def collect(root):
    result=read(root/'compared.json')
    require(digest(root/'decode_cycles.csv')==result['decode_cycles_csv_sha256'],'cycle data changed')
    prior=read(REPO/'docs/benchmark_data/stories_parallel.json')
    result['baseline_revision']='80ab5ede56f4b97282c0012f8b2338d869e47d35'
    result['conditions']=read(root/'conditions.json') if (root/'conditions.json').exists() else {}
    syn=REPO/'synth/hc1_datapath'
    files=[*HERE.glob('*.py'),*HERE.glob('*.sv'),*HERE.glob('*.sh'),HERE/'sources.f',
           HERE/'tests.tsv',HERE.parent/'run.py',*syn.glob('stories_*.py'),syn/'kv_ingress_path.py']
    files.extend(REPO/'rtl_v3'/f'taalas_{n}.sv' for n in
                 ('stories260k_top','stories_sram','flash_decode_attention'))
    result['sources']={str(p.relative_to(REPO)):digest(p) for p in sorted(files)}
    def passed(path,expected):
        with path.open() as f:
            rows=list(csv.DictReader(f,delimiter='\t'))
        require(len(rows)==expected and all(r['verdict']=='PASS' for r in rows),str(path))
        return [[r['suite'],r['test'],r['seed']] for r in rows]
    require((root/'proof/pair.sv').read_text()==harness(),'proof does not match RTL')
    for i in range(7):
        log=(root/f'proof/pair{i}.log').read_text()
        require('SAT proof finished - no model found: SUCCESS!' in log,'missing radix-four proof')
    result['proved_radix_four_steps']=7
    result['shared_regressions']=passed(root/'shared/results.tsv',3)
    log=(root/'flash/sim.log').read_text()
    match=re.search(r'^FLASH_REUSE_PASS sequences=128 lanes=2048 beats=(\d+) resets=10$',log,re.M)
    require(match,'divider comparison')
    result['divider']=dict(sequences=128,lanes=2048,beats=int(match[1]),aborted=10)
    require('BOUNDARY_PASS checks=16914' in (root/'cells/sim.log').read_text().splitlines(),'SRAM boundary')
    result['boundary_checks']=16914
    for bits,name in [(8,'parallel'),(10,'wide')]:
        run=result[name]
        smoke=root/f'v{bits}/stories_rtl/01_stories_test_8600/sim.log'
        require('STORIES_STALL_PASS rows=512 min_cycles=17' in smoke.read_text(),'stall coverage')
        run['long_stall_rows']=512
        run['uvm']=passed(root/f'v{bits}/results.tsv',4)
        build=root/f'map{bits}'
        info=read(build/'audited.json')
        require(info['bits']==bits and info['rows']==4 and info['period_ns']==20,'geometry')
        require(info['boundary.v_sha256']==digest(root/'map8/boundary.v'),'different cell wrapper')
        require(info['isolated.v_sha256']==digest(build/'isolated.v'),'timed netlist changed')
        old=prior[name]['mapped']
        for filename,sha in info['inputs'].items():
            if filename.endswith('.sv'):
                require(result['sources']['rtl_v3/'+filename]==sha,'RTL mismatch')
            else:
                require(old['inputs'][filename]==sha,'different PDK '+filename)
        require(set(info['timing'])==set(old['timing']) and len(info['timing'])==3,'corners')
        for filename,sha in run['hardware']['macro_models'].items():
            if filename in info['inputs']:
                require(info['inputs'][filename]==sha,'macro source mismatch')
        require(info['netlist_sha256']==digest(build/'mapped.v'),'mapped netlist changed')
        run['mapped']=info
        run['baseline_area_mm2']=old['total_mm2']
        run['area_change_percent']=100*(info['total_mm2']/old['total_mm2']-1)
        require(all(t['setup_ns']>=0 and t['hold_ns']>=0 and t['setup_tns_ns']==0 and
                    t['slew_violations']==t['capacitance_violations']==0
                    for t in info['timing'].values()),'20 ns checks incomplete')
        shuffle=read(root/f'shuffle{bits}/verified.json')
        require(shuffle['matched_trace_sha256']==run['results'][0]['trace_sha256'],'load order')
        run['shuffled_load']=shuffle
        short=root/'variants'/('portable8' if bits==8 else 'serial10')/'bos'
        example=read(short/'verified.json')
        require(example['positions']==32 and example['image']==run['image'],'short variant')
        require(example['requests'][0]['rtl_ids']==run['bos_only']['requests'][0]['rtl_ids'][:32],
                'variant output sequence')
        def logits(path):
            values=[]
            with path.open() as f:
                for line in f:
                    if line.startswith('L '):
                        values.append(line)
                        if len(values)==16384:
                            return values
            raise ValueError('truncated logits')
        require(logits(short/'events.txt')==logits(root/f'bos{bits}/events.txt'),'variant logits')
        run['variant_smoke']={k:example[k] for k in ('hardware','positions','logits_checked')}
        for r in (run['results'][2],run['bos_only']):
            cycles=r['requests'][0]['mean_gap_cycles']
            r['projected_tokens_s_20ns']=50e6/cycles
            r['projected_tokens_s_32ns']=31.25e6/cycles
            r['baseline_projected_tokens_s_32ns']=31.25e6/r['baseline_cycles']
            r['same_clock_throughput_per_area_ratio']=r['same_clock_speedup']*old['total_mm2']/info['total_mm2']
        gaps={}
        last=None
        with (root/f'bos{bits}/events.txt').open() as f:
            for line in f:
                if line.startswith('R '):
                    cycle,pos=map(int,line.split()[1:3])
                    if pos in (1,64,128,256,384,511):
                        gaps[pos]=cycle-last
                    last=cycle
        require(len(gaps)==6,'missing measured gaps')
        run['bos_measured_gaps_by_position']=gaps
        sweep=read(root/f'v{bits}/stories_rtl/head_sweep.json')[str(bits)]
        require(abs(sweep['rmse']-run['results'][3]['errors_vs_fp32']['logits']['rmse'])<1e-10,
                'head reconstruction')
        run['independent_head_reconstruction']=sweep
    for log in root.rglob('sim.log'):
        if re.search(r'^(?:Error[-:]|Fatal[-:]|Assertion .*?failed|\s*Offending +.|\S+ .*?started at .*?failed at )',
                     log.read_text(errors='replace'),re.M|re.I):
            raise ValueError('simulator failure '+str(log))
    return result


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('runs',type=Path)
    ap.add_argument('output',type=Path)
    a=ap.parse_args()
    a.output.write_text(json.dumps(collect(a.runs),indent=2,allow_nan=False)+'\n')

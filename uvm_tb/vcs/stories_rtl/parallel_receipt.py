"""Join independently checked VCS runs and timing reports, rejecting mixed builds."""
import argparse
import json
from pathlib import Path
from itertools import islice

from check import require
from receipt import digest

HERE=Path(__file__).resolve().parent
REPO=HERE.parents[2]
SYN=REPO/'synth/hc1_datapath'


def read(path):
    return json.loads(path.read_text())


def collect(b,legacy_bos):
    data=read(b/'parallel.json')
    for name,sha in data['sources'].items():
        require(digest(REPO/name)==sha,'changed source '+name)
    for p in [*SYN.glob('stories_*.py'),SYN/'kv_ingress_path.py',*HERE.glob('*.py'),
              *HERE.glob('*.sh'),HERE/'tb_boundary.sv',HERE/'sources.f']:
        data['sources'][str(p.relative_to(REPO))]=digest(p)
    legacy=read(b/'legacy/ppa.json')
    require(legacy['legacy_logic_only'].startswith('7e46700') and legacy['total_mm2'] is None,'baseline')
    data['baseline']['logic_only']=legacy
    old=read(legacy_bos/'verified.json')
    bos8=data['parallel']['bos_only']
    for key in ('rtl_ids','logits_sha256'):
        require(old['requests'][0][key]==bos8['requests'][0][key],'original BOS '+key)
    data['parallel']['original_bos_ids_and_logits_match']=True
    wrapper=digest(b/'boundary.v')
    require('BOUNDARY_PASS checks=16914' in (b/'cells/sim.log').read_text().splitlines(),'cell test')
    data['macro_boundary']=dict(checks=16914,wrapper_sha256=wrapper)
    for name,i in [('serial',1),('parallel',4),('wide',10)]:
        run=data[name]
        path=b/f'tree{i}'
        info=read(path/'audited.json')
        require(info['boundary.v_sha256']==wrapper==digest(path/'boundary.v'),'wrapper')
        require(info['isolated.v_sha256']==digest(path/'isolated.v'),'timed netlist')
        hw=run['hardware']
        require((info['rows'],info['bits'])==(hw['rows'],hw['head_bits']),'geometry')
        for filename,sha in info['inputs'].items():
            if filename.endswith('.sv'):
                require(data['sources']['rtl_v3/'+filename]==sha,'RTL mismatch')
            if filename.endswith('.v'):
                require(hw['macro_models'][filename]==sha,'SRAM mismatch')
        period=read(path/'period_32.json')
        require(period['period_ns']==32 and len(period['timing'])==3,'common clock')
        for corner,t in period['timing'].items():
            require(t['setup_ns']>=0 and t['hold_ns']>=0 and t['setup_tns_ns']==0
                    and t['slew_violations']==t['capacitance_violations']==0,corner)
        run['mapped']=info
        run['common_period']=period
        gap=run['results'][2]['requests'][0]['mean_gap_cycles']
        run['projected_long_decode_tokens_per_s_at_32ns']=1e9/32/gap
        if i==1:
            continue
        shuffle=read(b/f'shuffle_rtl{i}/verified.json')
        require(shuffle['matched_trace_sha256']==run['results'][0]['trace_sha256'],'shuffled load')
        run['shuffled_load']=shuffle
        short=b/'variants'/('portable8' if i==4 else 'serial10')/'bos'
        check=read(short/'verified.json')
        require(check['positions']==32 and check['image']==run['image'],'variant image')
        require(check['hardware']['rows']==(4 if i==4 else 1) and
                len(check['hardware']['macro_models'])==(0 if i==4 else 4),'variant geometry')
        require(check['requests'][0]['rtl_ids']==run['bos_only']['requests'][0]['rtl_ids'][:32],
                'variant generated IDs')
        def logits(trace):
            with trace.open() as f:
                for line in f:
                    if line.startswith('L '):
                        yield line
        values=list(logits(short/'events.txt'))
        full=logits(b/f'bos_rtl{i}/events.txt')
        require(len(values)==16384 and values==list(islice(full,16384)),'variant logits')
        full.close()
        run['extra_smoke']={k:check[k] for k in ('hardware','positions','logits_checked','stage_lanes')}
    data['wide']['head_sweep']=read(b/'rtl10/stories_rtl/head_sweep.json')
    if (b/'conditions.json').exists():
        data['conditions']=read(b/'conditions.json')
    return data


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('runs',type=Path)
    ap.add_argument('legacy_bos',type=Path)
    ap.add_argument('output',type=Path)
    a=ap.parse_args()
    a.output.write_text(json.dumps(collect(a.runs,a.legacy_bos),indent=2,allow_nan=False)+'\n')

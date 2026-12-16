"""Match an instrumented INT10 run with previously verified reference events.
Counts from the reference metrics are quoted only for identical traces.
"""
import argparse
import json
from pathlib import Path
import re
from verify import digest, require

CASES = [('smoke',5,30),('greedy',2,162),('long',1,512),('quality',32,1536)]


def check(root, baseline, cases):
    receipt=json.loads((baseline/'verified.json').read_text())
    hw=json.loads((baseline/'hardware.json').read_text())
    require(hw==receipt['hardware'] and hw['rows']==4 and hw['head_bits']==10 and hw['macro_models'],
            'wrong macro setup')
    require(receipt['image']==digest(baseline/'image.txt'), 'model image mismatch')
    results={}
    for i,(name,requests,count) in enumerate(CASES):
        if name not in cases:
            continue
        here=root/name
        old=baseline/f'{i+1:02d}_stories_test_{8600+i}'
        data=json.loads((old/'metrics.json').read_text())
        require(data==receipt['results'][i] and data['case']==name and data['positions']==count and
                len(data['requests'])==requests and data['stage_lanes']==6228*count and
                data['logits_checked']==count*512 and data['logit_bits']==count*512*32 and
                data['layer_outputs']==count*5, 'incomplete baseline '+name)
        if name=='long':
            require(data['requests'][0]['decode_intervals']==256,'incomplete decode')
        log=(here/'sim.log').read_text()
        for flag in ['ERROR','FATAL']:
            require(re.findall('^UVM_'+flag+r'\s*:\s*(\d+)\s*$',log,re.M)==['0'],'UVM '+flag)
        require('[NEW_UVM_PASS]' in log and 'STORIES_CONFIG rows=4 bits=10' in log and
                re.findall(r'\[STORIES_SCOREBOARD\] requests=(\d+) positions=(\d+)',log)
                ==[(str(requests),str(count))], 'incomplete scoreboard '+name)
        require(log.count('POWER_SAMPLE ')==5881,'missing instrumentation')
        sha=digest(here/'events.txt')
        require(sha==digest(old/'events.txt'),'trace changed '+name)
        stats=json.loads((here/'activity.json').read_text())
        require(digest(here/'activity.tsv')==stats['activity_sha256'],'activity changed')
        row={k:data[k] for k in ('positions','layer_outputs','stage_lanes','logit_bits','logits_checked')}
        results[name]=dict(row,requests=requests,activity=stats,events_sha256=sha)
    return dict(reference_image_sha256=receipt['image'],cases=results,
                all_four=len(results)==4,method='event identity against previously replayed INT10 cases')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root',type=Path)
    parser.add_argument('baseline',type=Path)
    parser.add_argument('--cases',nargs='+',choices=[item[0] for item in CASES])
    args=parser.parse_args()
    print(json.dumps(check(args.root,args.baseline,args.cases or [item[0] for item in CASES]),indent=2))

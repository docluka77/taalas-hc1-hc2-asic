"""Audit complete propagated-clock stages; never infer timing from an ODB alone."""
import json
import re
import sys
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'config_window'))
from measure import annotate,check,digest,get,timing


def collect(root,stages,stream):
    pd=root/'pd'
    inputs=get(pd/'floor.inputs.json')
    data=dict(mapped=inputs['mapped'],stages={})
    for name,h in data['mapped'].items():
        check(digest(root/'map10'/name)==h,'different mapping')
    for stage in stages:
        path=lambda suffix:pd/(stage+'.'+suffix)
        check(get(path('inputs.json'))==inputs,'mixed inputs')
        log=path('log').read_text()
        check('STORIES_STAGE_OK 10 '+stage in log,'incomplete '+stage)
        clk=get(path('limits.json'))
        check(clk['macros']==118 and clk['observations']==1416,'clock count')
        r=dict(clock_slews=clk,flops=int(re.search(r'REGISTER_CLOCK_PINS (\d+)',log)[1]),
               area_um2=int(re.search(r'Design area (\d+) u',log)[1]))
        data['stages'][stage]=r
        if stream:
            check('SCORE_ENDPOINTS 1 560' in log,'unresolved endpoints')
            check(path('history_to_score.rpt').read_text().strip()=='No paths found.',
                  'valid still drives score')
            r['history_to_score']=False
            r['ss_score']=timing(path('score_partial.rpt').read_text())
        for c in ['ss','tt','ff']:
            s=clk['corners'][c]
            check(s['observations']==472 and s['out_of_range']==0,'SRAM slew')
            for delay in ['max','min']:
                for group in (['','cfg.'] if stream else ['']):
                    text=path(c+'.'+group+delay+'.rpt').read_text()
                    check('clock network delay (propagated)' in text and 'Corner: '+c in text,
                          'clock or corner')
                    key=c+'_'+group.replace('.','_')+delay
                    r[key]=timing(text)
                    if group:
                        check(r[key]['start'].startswith('cfg_'),'configuration group')
        if stage.startswith('batch'):
            r['hold_targets']=dict((k,int(v)) for k,v in re.findall(
                r'^CONFIG_HOLD_TARGETS (\w+) (\d+)',log,re.M))
            check(len(r['hold_targets'])==3,'missing hold targets')
            r['branches'],r['delay_cells']=map(int,re.search(r'DELAY_TOTAL (\d+) (\d+)',log).groups())
    annotate(root,data)
    return data


if __name__=='__main__':
    ref,new=map(Path,sys.argv[1:3])
    stages=sys.argv[3:]
    old,now=(get(p/'map10/inputs.json') for p in (ref,new))
    changed={k for k in old['inputs'] if old['inputs'][k]!=now['inputs'][k]}
    check(changed=={'taalas_flash_decode_attention.sv','taalas_stories260k_top.sv'},
          'unexpected changes')
    check(set(old['inputs'])==set(now['inputs']) and
          dict(old,inputs={})==dict(now,inputs={}) and
          (now['bits'],now['rows'],now['period_ns'])==(10,4,20),'not comparable')
    a=collect(ref,[s for s in stages if s in ('spatial','drive')],False)
    b=collect(new,stages,True)
    check(a['stages']['spatial']['ss_max']['start_q']=='history_valid','wrong baseline')
    if len(stages)>2:
        r=b['stages'][stages[-1]]
        check(all(r[c+'_cfg_min']['slack_ns']>=0 for c in ('ss','tt','ff')),
              'configuration hold violations')
    print(json.dumps(dict(baseline=a,stream=b),indent=2))

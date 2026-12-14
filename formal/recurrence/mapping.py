"""Pair audited maps with same PDK, constraints and block endpoints."""
from pathlib import Path
import hashlib
import json
import sys


def read(path):
    return json.loads(path.read_text())


def summary(mapped,groups):
    p=read(mapped/'ppa.json')
    area={k:p[k] for k in ('logic_mm2','macro_mm2','total_mm2','macro_counts')}
    times={corner:{k:v[k] for k in ('setup_ns','hold_ns','slew_violations','capacitance_violations')}
           for corner,v in p['timing'].items()}
    keys=['weighted_q','norm_part','norm_join_q','norm_wb_q','vec',
          'flash_feedback','flash_denom','mac_group','mac_sum','total_q']
    endpoints={k:{n:v[n] for n in ('registers','slack_ns')} for k,v in
               read(groups/'groups.json').items() if k in keys}
    if not all(k in endpoints for k in ('vec','weighted_q','flash_feedback','mac_group','mac_sum')):
        raise ValueError('missing endpoints')
    return dict(area=area,timing=times,slow=endpoints,
                mapped_sha256=hashlib.sha256((mapped/'isolated.v').read_bytes()).hexdigest())


if __name__=='__main__':
    old,new,oldrun,newrun=map(Path,sys.argv[1:])
    before,after=map(lambda p:read(p/'inputs.json'),[old,new])
    changed={k for k in before['inputs'].keys()|after['inputs'].keys()
             if before['inputs'].get(k)!=after['inputs'].get(k)}
    if changed!={'taalas_flash_decode_attention.sv','taalas_stories_sram.sv','taalas_stories260k_top.sv'}:
        raise ValueError(changed)
    for key in ('bits','rows','period_ns','output_load_ff'):
        if before[key]!=after[key]:
            raise ValueError(key)
    if (after['bits'],after['rows'],after['period_ns'])!=(10,4,20):
        raise ValueError('unexpected case')
    a,b=summary(old,oldrun),summary(new,newrun)
    if not all(k in b['slow'] for k in ('norm_part','norm_join_q','norm_wb_q')):
        raise ValueError('missing RMSNorm stage')
    if a['area']['macro_counts']!=b['area']['macro_counts']:
        raise ValueError('unmatched SRAM')
    print(json.dumps(dict(conditions='SG13G2 mapped 20 ns pre-layout ideal clock',
                          baseline='d9fc5a705f175a166ef988fb157de41dcebc52e7',
                          before=a,after=b),indent=2))

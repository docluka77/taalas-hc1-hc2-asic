"""Correlate the mapped RMSNorm, Flash and MAC endpoints with propagated clock reports."""
import json
from pathlib import Path
import re
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'score_stream'))
from receipt import collect,annotate,timing,get,check

def audit(root,stage):
    q=root/'pd'
    work=get(q/('combined.json' if stage=='route_global' else 'extracted.json'))
    route=work['global_route' if stage=='route_global' else 'extracted']
    result=collect(root,['handshake',stage],True)
    check(route['mapped']==dict(bits=10,mapped=result['mapped']),'mapping')
    check(work['signal_graph']['match'] and set(work['connected_supplies'])=={'VDD','VSS'},'graph or PDN')
    check(work['global_route']['routing']['overflow']==0,'global overflow')
    result['global_routing']=work['global_route']['routing']
    result['register_slew']=route['register_limits']
    result['area_mm2']=route['area_mm2']
    for tag,r in result['stages'].items():
        def read(suffix):
            return (q/(tag+'.'+suffix)).read_text()
        match=re.search(r'^ACT_ENDPOINTS (\d+) (\d+)$',read('log'),re.M)
        check(match and min(map(int,match.groups()))>0,'missing product or vector registers')
        check(read('up_to_vec.rpt').strip()=='No paths found.','direct path survived')
        r['up_to_vec']=False
        r['endpoint_counts']=list(map(int,match.groups()))
        for name in ['act_product_q','activated_q','vec','flash_feedback','mac_group',
                     'mac_sum','weighted_q','norm_part','norm_join_q','norm_wb_q']:
            text=read(name+'.rpt')
            check('Corner: ss' in text and 'clock network delay (propagated)' in text,'unpropagated')
            r['ss_'+name]=timing(text)
        r['timing_met']=all(r[c+'_'+d]['slack_ns']>=0 for c in ['ss','tt','ff'] for d in ['max','min','cfg_max','cfg_min'])
    annotate(root,result)
    check(route['clock_limits']['passed'] and route['register_limits']['passed'],'slew')
    result['stage']=stage
    return result

if __name__=='__main__':
    if sys.argv[2] not in ('route_global','extracted'):
        raise ValueError('need global or extracted stage')
    print(json.dumps(audit(Path(sys.argv[1]),sys.argv[2]),indent=2))

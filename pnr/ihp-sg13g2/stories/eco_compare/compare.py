"""Compare whole-chip exports without treating congested RC estimates as closure."""
import argparse
import json
from pathlib import Path
import re
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from route_capacity import capacity
from segments import measure
from verify import digest

NORMAL=dict(Metal1=0,Metal2=15499440,Metal3=17833403,Metal4=15494269,
            Metal5=17004719,TopMetal1=1668070,TopMetal2=1053579)


def require(ok,reason):
    if not ok:raise ValueError(reason)


def overflow(log):
    require(capacity(log)==NORMAL,'not the original seven capacities')
    try:
        capacity(log,True)
    except ValueError as exc:
        if str(exc)!='layer overflow':raise
    rows=re.findall(r'^(Metal[1-5]|TopMetal[12])\s+(\d+)\s+(\d+)\s+[\d.]+%\s+\d+\s*/\s*\d+\s*/\s*(\d+)\s*$',log,re.M)
    totals=re.findall(r'^Total\s+(\d+)\s+(\d+)\s+[\d.]+%\s+\d+\s*/\s*\d+\s*/\s*(\d+)\s*$',log,re.M)
    require(len(rows)==7 and {n:int(c) for n,c,_,_ in rows}==NORMAL,'layer mismatch')
    expected=tuple(str(sum(int(row[i]) for row in rows)) for i in (1,2,3))
    require(totals==[expected],'bad total')
    return {name:int(x) for name,_,_,x in rows}


def feedback(text):
    def field(pattern):
        m=re.findall(pattern,text,re.M)
        require(len(m)==1,'missing or duplicate Flash path field')
        return m[0]
    require(field('^Corner: (\\S+)')=='ss' and field('^Path Type: (\\S+)')=='max' and
            'clock network delay (propagated)' in text,'wrong report')
    slack,status=field(r'^\s*(-?[\d.]+)\s+slack \((MET|VIOLATED)\)')
    return dict(start=field(r'^Startpoint: (\S+)'),end=field(r'^Endpoint: (\S+)'),
                slack_ns=float(slack),status=status,contains_wire58678='wire58678/X ' in text)


def summarize(folder,variant):
    def read(n):return (folder/n).read_text()
    log=read('route_global.export.log')
    sta=read('route_global.sta.log')
    require('STORIES_STRICT_INT10 1' in log.splitlines() and
            'STORIES_SEGMENTS_RELOADED' in sta.splitlines() and 'STORIES_ROUTED_RC' in sta.splitlines()
            and sta.splitlines()[-1:]==['STORIES_STAGE_OK 10 route_global'] and
            not re.search(r'^\[(?:ERROR|FATAL)',log+sta,re.M),'incomplete export/STA')
    loss=overflow(log)
    tree=measure(folder,variant)
    counts=json.loads(read('handshake.connectivity.json'))
    require(counts['match'] and counts['after']['counts']['disconnected']==0 and
            counts['after']['counts']['buffers']-counts['before']['counts']['buffers']=={'bend':1,'split':9}[variant],
            'inconsistent placement graph')
    require(read('route_global.inputs.json')==read('floor.inputs.json')==read('handshake.inputs.json'),'wrong input map')
    endpoints=tree.pop('diagnostic_endpoint_slacks')
    require(set(endpoints)=={'ss','tt','ff'},'missing corner')
    slack=min(x[m]['slack_ns'] for x in endpoints.values() for m in ['max','min'])
    hold=min(x['min']['slack_ns'] for x in endpoints.values())
    setup=min(x['max']['slack_ns'] for x in endpoints.values())
    markers=[int(x) for x in re.findall(r'GRT-0018\] Total wirelength: (\d+) um',log)]
    require(len(markers)==1,'ambiguous wire length')
    return dict(variant=variant,inputs=digest(folder/'route_global.inputs.json'),
                normalized_graph=counts['after']['signatures'],by_layer=loss,overflow=sum(loss.values()),
                global_wire_um=markers[0],branch=tree,ss_feedback=feedback(read('route_global.flash_feedback.rpt')),
                endpoints=endpoints,worst_setup_ns=setup,worst_hold_ns=hold,
                rc_estimate_only=True,nonnegative_reported_slacks=slack>=0)


def compare(split,bend):
    require(split['inputs']==bend['inputs'] and split['normalized_graph']==bend['normalized_graph'],
            'map or logic differs')
    metrics=['global_wire_um','overflow','worst_setup_ns','worst_hold_ns']
    delta={k:round(bend[k]-split[k],6) for k in metrics}
    for k in ['wire_um','layer_changes']:
        delta['branch_'+k]=round(bend['branch'][k]-split['branch'][k],6)
    delta['ss_feedback_ns']=round(bend['ss_feedback']['slack_ns']-split['ss_feedback']['slack_ns'],6)
    return dict(split=split,bend=bend,bend_minus_split=delta,
                scope='Whole-tree segment sums and worst endpoint groups, not detailed-route signoff')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    for arg in ['split','bend']:p.add_argument(arg,type=Path)
    a=p.parse_args()
    print(json.dumps(compare(summarize(a.split,'split'),summarize(a.bend,'bend')),indent=2))


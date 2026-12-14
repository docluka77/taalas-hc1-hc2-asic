"""Compare old and new phase destinations without mixing mapped or routed results."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys

repo=Path(__file__).resolve().parents[2]
old,new,uvm=map(Path,sys.argv[1:])
def get(p):
    return json.loads(p.read_text())
def need(cond,why):
    if not cond:
        raise ValueError(why)
a,b=[get(r/'map10/inputs.json') for r in (old,new)]
need(set(a)==set(b),'mapping fields')
for k in ('period_ns','output_load_ff','rows','bits'):
    need(a[k]==b[k],k)
need((b['bits'],b['rows'],b['period_ns'])==(10,4,20),'configuration')
file='taalas_stories260k_top.sv'
need({k for k in a['inputs'].keys()|b['inputs'].keys() if a['inputs'].get(k)!=b['inputs'].get(k)}
     =={file},'different PDK or RTL')
audit=json.loads(subprocess.check_output([sys.executable,'-B',str(repo/'formal/norm_writeback/audit.py'),str(uvm)]))
need(audit['suites']==get(repo/'formal/recurrence/results.json')['suites'],'model traces')
need(b['inputs'][file]==audit['top_sha256'],'RTL mismatch')
def groups(r):
    d=get(r/'map10/ppa.json')
    g=get(r/'compare/groups.json')
    keys=['flash_feedback','mac_group','mac_sum','query','key','vec','norm_wb_q']
    need(g['query']['registers']==1024 and g['key']['registers']==512,'lost destinations')
    return dict(total_mm2=d['total_mm2'],logic_mm2=d['logic_mm2'],macros=d['macro_counts'],
                mapped=hashlib.sha256((r/'map10/isolated.v').read_bytes()).hexdigest(),
                slow_ns={k:g[k]['slack_ns'] for k in keys},
                timing={c:{k:v[k] for k in ('setup_ns','hold_ns','slew_violations','capacitance_violations')}
                        for c,v in d['timing'].items()})
print(json.dumps(dict(parent='1cd01e54125de33c71ba7c811f728aba9caaab4b',
   ideal_clock=True,period_ns=20,top=audit['top_sha256'],tb=audit['tb_sha256'],
   traces={b:{n:v['trace_sha256'] for n,v in items.items()} for b,items in audit['suites'].items()},
   before=groups(old),after=groups(new)),indent=2))

"""Add the two propagated RoPE endpoint groups to the standard physical receipt."""
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'recurrence'))
from physical import annotate,audit,check,timing

root=Path(sys.argv[1])
stage=sys.argv[2]
check(stage in ('route_global','extracted'),'unexpected stage')
result=audit(root,stage)
for tag,r in result['stages'].items():
    for group in ('query','key'):
        report=(root/'pd'/(tag+'.'+group+'.rpt')).read_text()
        check('Corner: ss' in report and 'clock network delay (propagated)' in report,'clock')
        r['ss_'+group]=timing(report)
annotate(root,result)
print(json.dumps(result,indent=2))

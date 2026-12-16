"""Require an identical signal pin table, parent ODB and propagated placement checks."""
from pathlib import Path
import json,sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from verify import digest
from clock_receipt import receipt
from endpoint_budget import audit
def report(parent,work,v,c):
    rows={}
    for tag,d in [('nine',parent),('nine_t6',work)]:
        r=receipt(d,'handshake',10,v,c)
        ep=audit(d,'handshake')
        if not r['timing']['all_reported_paths_met'] or not all(r[k]['passed'] for k in ['clock_limits','register_limits']):raise ValueError('timing')
        if any(rec['slack_ns']<0 or rec['failing_pins'] for corner in ep.values() for rec in corner.values()):raise ValueError('endpoint')
        rows[tag]=dict(database=digest(d/'handshake.odb'),pins=digest(d/'handshake.pins.tsv'),
            inputs=digest(d/'floor.inputs.json'),area_mm2=r['area_mm2'],slacks_ns={p:{m:t['slack_ns'] for m,t in q.items()} for p,q in ep.items()},
            clock_observations={k:r[k]['observations'] for k in ['clock_limits','register_limits']},
            slow_feedback=r['slow_setup_groups']['flash_feedback'])
    for k in ('pins','inputs','area_mm2','clock_observations'):
        if rows['nine'][k]!=rows['nine_t6'][k]:raise ValueError('changed '+k)
    if rows['nine']['database']==rows['nine_t6']['database']:raise ValueError('same layout')
    if rows['nine']['database']!=digest(work/'base.odb'):raise ValueError('parent')
    if not json.loads((parent/'handshake.connectivity.json').read_text())['match']:raise ValueError('graph')
    if 'T6_LEGAL' not in (work/'handshake.log').read_text().splitlines():raise ValueError('illegal')
    p=json.loads((work/'plan.json').read_text())
    if p['plan_sha256']!=digest(work/'moves.tsv') or p['final_320nm']['inside_halo'] or p['leaf_targets']!=3008:raise ValueError('geometry')
    print(json.dumps(dict(scope='20 ns placement RC and propagated clocks only',top=rows,geometry=p),indent=2))
if __name__=='__main__':
    if len(sys.argv)!=5:raise SystemExit('usage: placement.py parent work views corners')
    report(*map(Path,sys.argv[1:]))

"""Certify a two-factor experiment using four independently routed ODB cuts."""
import argparse
import json
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from kv_t6.corridor import read_case,require
from route_progress import progress

ORDER=('base','phase','rows','t6')

def crosscheck(records):
    require(set(records)==set(ORDER),'incomplete matrix')
    for attr in ('netlist_sha256','activity_sha256','fixture_sha256'):
        require(len({r[attr] for r in records.values()})==1,'incomparable '+attr)
    for name,r in records.items():
        require(r['variant']==name and r['signals']==228 and r['annotated']==456,'wrong topology')
        for bank in r['macros']:
            dx=0 if name in ('base','rows') else (320 if bank['orient']=='R180' else -320)
            require(dx==bank['dx_nm'],'wrong macro shift')
            require(not dx or not bank['control_misses'],'misaligned')
        require(len(r['macros'])==2 and r['drc'][-1]==0,'incomplete pair')

def compare(root):
    results={}
    templates={}
    for name in ORDER:
        work=root/name
        info=read_case(work)
        targets=json.loads((work/'targets.json').read_text())
        templates[name]=targets
        steps=progress((work/'run.log').read_text())['iterations']
        require([s['total'] for s in steps]==info['drc'],'DRC counts')
        info['metal2_by_iteration']=[s.get('metal2',{}) for s in steps]
        info['metal2_totals']=[sum(v.values()) for v in info['metal2_by_iteration']]
        results[name]=info
    crosscheck(results)
    require(templates['base']==templates['phase'] and templates['rows']==templates['t6'],'phase experiment moved cells')
    require(templates['base']['sources']==templates['t6']['sources'],'changed leaf mapping')
    for n,v in templates['base']['cells'].items():
        if n not in templates['base']['sources']:
            require(templates['t6']['cells'][n]==v,'fixture moved')
    for tag in ('b0_','b1_'):
        ys=[templates['t6']['cells'][n][2] for n in templates['t6']['sources'] if n.startswith(tag)]
        require(len(ys)==47 and len(set(ys))==4,'wrong target rows')
    return results
if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('root',type=Path)
    print(json.dumps(compare(parser.parse_args().root),indent=2))

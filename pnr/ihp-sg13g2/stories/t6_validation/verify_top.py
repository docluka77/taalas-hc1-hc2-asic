"""Join the placed top, its exact pin graph, and all 64 KV halo measurements."""
from pathlib import Path
import argparse, hashlib, json, re, sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from choose import period
from verify import digest
from clock_receipt import receipt
from endpoint_budget import audit
from kv_t6.plan import need

def check(parent,work,views,corners):
    p=json.loads((work/'plan.json').read_text())
    need(digest(work/'moves.tsv')==p['plan_sha256'],'altered plan')
    need(p['banks']==64 and p['scope']=='all' and p['leaf_targets']==3008 and
         p['unchanged_clock_drivers']==64 and p['final_320nm']['inside_halo']==0 and
         p['final_320nm']['minimum_side_gap_nm']>=5000 and p['t6_control_off']==0,'incomplete T6')
    result=dict(plan=p,scope='Propagated clocks and placement RC only',placement={})
    for folder,tag in ((parent,'parent'),(work,'t6')):
        raw=(folder/'handshake.log').read_text().splitlines()
        if tag=='t6':need(raw.count('T6_LEGAL')==raw.count('T6_MOVED 64 3008')==1,'missing moves')
        else:
            g=json.loads((folder/'handshake.connectivity.json').read_text())
            diff=g['after']['counts']['buffers']-g['before']['counts']['buffers']
            need(g['match'] and not g['after']['counts']['disconnected'],'parent graph')
            need(diff in (1,9),'unexpected tree')
            if diff==9:
                need(raw.count('FLASH_REPEATERS 9')==1,'wrong split')
            else:
                need(raw.count('STORIES_FLASH_BEND 1796000 2010000')==1 and
                     raw.count('STORIES_BEND_PIN 1792797 2005331')==1,'wrong bend')
            result['variant']='split' if diff==9 else 'bend'
        period(folder,'handshake')
        s=receipt(folder,'handshake',10,views,corners)
        need(s['clock_limits']['macros']==118 and s['register_limits']['registers']==43303,'clock count')
        need(s['clock_limits']['passed'] and s['register_limits']['passed'],'clock range')
        data=audit(folder,'handshake')
        result['placement'][tag]=dict(area_mm2=s['area_mm2'],endpoints=data,macro_checks=s['clock_limits']['observations'],
                                      register_checks=s['register_limits']['observations'],database=digest(folder/'handshake.odb'),
                                      inputs=digest(folder/'floor.inputs.json'),pin_table=digest(folder/'handshake.pins.tsv'),
                                      all_met=s['timing']['all_reported_paths_met'])
    a,b=result['placement'].values()
    for item in ('area_mm2','inputs','pin_table','macro_checks','register_checks'):
        need(a[item]==b[item],'unexpected change '+item)
    need(a['database']!=b['database'] and a['database']==digest(work/'base.odb'),'wrong database')
    need(json.loads((parent/'handshake.connectivity.json').read_text())['match'],'parent graph')
    power=(work/'audit_power.log').read_text().splitlines()
    need(power[-1:]==['STORIES_STAGE_OK 10 audit_power'] and all(any('All shapes on net '+n+' are connected' in line for line in power) for n in ('VDD','VSS')),'supply continuity')
    need(digest(work/'handshake.connectivity.json')==digest(parent/'handshake.connectivity.json'),'wrong graph')
    need(digest(work/'handshake.power.log')==digest(work/'audit_power.log'),'wrong supply receipt')
    result['connected_supplies']=['VDD','VSS']
    result['timing_pass']=all(x['all_met'] and all(v[m]['slack_ns']>=0 and v[m]['failing_pins']==0 for v in x['endpoints'].values() for m in ('min','max')) for x in (a,b))
    return result
if __name__=='__main__':
    parser=argparse.ArgumentParser()
    for a in ('parent','work','views','corners'):parser.add_argument(a,type=Path)
    data=check(**vars(parser.parse_args()))
    print(json.dumps(data,indent=2))
    if not data['timing_pass']:raise SystemExit(1)

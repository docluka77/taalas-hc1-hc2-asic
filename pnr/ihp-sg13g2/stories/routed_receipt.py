"""Join global routing and placement reports for one checked physical candidate."""
import argparse
import json
from pathlib import Path
import re

from clock_receipt import receipt
from verify import digest


def count_short(text):
    paths = text.split('Startpoint: ')[1:]
    if len(paths) >= 100000:
        raise ValueError('possibly truncated short path report')
    violations = 0
    sources = set()
    for path in paths:
        status = re.findall(r'slack \((MET|VIOLATED)\)',path)
        if len(status)!=1:
            raise ValueError('incomplete short path')
        if status[0]=='VIOLATED':
            violations += 1
            sources.add(path.split()[0])
    return dict(reported_endpoints=len(paths),violating_endpoints=violations,
                violating_startpoints=sorted(sources))


def collect(work,stage,audit,views,corners):
    placed = receipt(work,stage,10,views,corners)
    routed = receipt(work,'route_global',10,views,corners)
    if placed['mapped']!=routed['mapped'] or placed['area_mm2']!=routed['area_mm2']:
        raise ValueError('placement and global route mismatch')
    for result in (placed,routed):
        if not all(result[key]['passed'] for key in ('register_limits','clock_limits')):
            raise ValueError('clock coverage or slew failure')
    graph=json.loads((audit/f'{stage}.connectivity.json').read_text())
    if graph.get('match') is not True:
        raise ValueError('signal graph mismatch')
    power=audit/f'{stage}.power.log'
    log=power.read_text()
    if log.splitlines()[-1:]!=['STORIES_STAGE_OK 10 audit_power'] or not all(
            f'All shapes on net {n} are connected' in log for n in ('VDD','VSS')):
        raise ValueError('incomplete supply connectivity check')
    counts={}
    for c in ('ss','tt','ff'):
        counts[c]=count_short((work/f'route_global.{c}.targets.rpt').read_text())
        if bool(counts[c]['violating_endpoints']) != (routed['timing']['corners'][c]['hold']['status']=='VIOLATED'):
            raise ValueError('short path count disagrees with worst hold')
    return dict(placement=placed,global_route=routed,short_paths=counts,signal_graph=graph,
                connected_supplies=['VDD','VSS'],power_log_sha256=digest(power),
                sha256={name:digest(work/name) for name in
                        (stage+'.odb','route_global.odb','route.guide')})


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=Path)
    p.add_argument('stage')
    for name in ('audit','views','corners'):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    print(json.dumps(collect(a.work,a.stage,a.audit,a.views,a.corners),indent=2))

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


def short_reports(work, stage, timing):
    counts = {}
    for corner in ('ss','tt','ff'):
        text = (work/f'{stage}.{corner}.targets.rpt').read_text()
        row = count_short(text)
        if re.findall(r'(?m)^Corner:\s*(\S+)',text) != [corner]*row['reported_endpoints']:
            raise ValueError('wrong or missing short path corner')
        if re.findall(r'(?m)^Path Type:\s*(\S+)',text) != ['min']*row['reported_endpoints']:
            raise ValueError('wrong short path type')
        hold = timing['corners'][corner]['hold']
        if bool(row['violating_endpoints']) != (hold['status']=='VIOLATED'):
            raise ValueError('short path count disagrees with worst hold')
        if hold['slack_ns'] < 0.0249 and not row['reported_endpoints']:
            raise ValueError('missing short paths inside report window')
        counts[corner] = row
    return counts


def spef_sections(path):
    # Stream large SPEFs. Count complete sections without inferring net coverage.
    count = 0
    active = False
    with path.open('rb') as f:
        for line in f:
            key = line.lstrip()
            if key.startswith(b'*D_NET ') or key.startswith(b'*D_NET\t'):
                if active or len(key.split()) < 3:
                    raise ValueError('invalid SPEF net')
                active = True
            elif key.rstrip() == b'*END':
                if not active:
                    raise ValueError('unexpected SPEF end')
                active = False
                count += 1
    if active or not count:
        raise ValueError('empty or incomplete SPEF')
    return count


def extraction(work, views, corners, mapped):
    if (work/'drc.rpt').stat().st_size:
        raise ValueError('nonempty detailed route DRC report')
    if (work/'route_detail.log').read_text().splitlines()[-1:] != ['STORIES_STAGE_OK 10 route_detail']:
        raise ValueError('incomplete detailed routing')
    for stage in ('route_detail','extracted'):
        if json.loads((work/f'{stage}.inputs.json').read_text()) != json.loads(
                (work/'route_global.inputs.json').read_text()):
            raise ValueError('changed inputs after global routing')
    result = receipt(work,'extracted',10,views,corners)
    if result['mapped'] != mapped:
        raise ValueError('different extracted map')
    result['short_paths'] = short_reports(work,'extracted',result['timing'])
    result['interconnect'] = 'one nominal SPEF shared by ss, tt and ff'
    result['spef_net_sections'] = spef_sections(work/'routed.spef')
    result['sha256'] = {name:digest(work/name) for name in
                        ('route_detail.odb','drc.rpt','routed.spef','extracted.log')}
    from check_power import coverage
    annotation = work/'extracted.annotation.rpt'
    coverage(annotation.read_text())
    result['sha256'][annotation.name] = digest(annotation)
    result['parasitic_model'] = 'One nominal RC extraction reused for SS, TT and FF'
    result['rc_rules_sha256'] = digest(views/'IHP_rcx_patterns.rules')
    result['reported_timing_and_clock_slew_met'] = (
        result['timing']['all_reported_paths_met'] and
        all(result[k]['passed'] for k in ('clock_limits','register_limits')))
    return result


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
    counts=short_reports(work,'route_global',routed['timing'])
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
    p.add_argument('--extracted',action='store_true')
    a=p.parse_args()
    data=collect(a.work,a.stage,a.audit,a.views,a.corners)
    if a.extracted:
        data['extracted']=extraction(a.work,a.views,a.corners,data['global_route']['mapped'])
    print(json.dumps(data,indent=2))

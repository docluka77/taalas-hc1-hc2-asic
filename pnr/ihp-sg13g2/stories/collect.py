"""Collect one legal placement or one repaired placement into a small receipt."""
import argparse
import json
from pathlib import Path
import re

from timing import collect


def one(pattern, text):
    matches = re.findall(pattern, text)
    if len(matches) != 1:
        raise ValueError(f'expected one match for {pattern}, found {len(matches)}')
    return matches[0]


def summarize(bits, work, stage, log, completed, repair_log=None, graphs=None):
    if f'STORIES_STAGE_OK {bits} {completed}' not in log:
        raise ValueError('missing successful OpenROAD stage marker')
    if not (work / f'{stage}.odb').stat().st_size:
        raise ValueError('empty checkpoint')
    result = collect(work, stage)
    result['design_area_mm2'] = float(one(r'Design area ([\d.]+) u\^2', log)) / 1e6
    if repair_log is not None:
        result['inserted_buffers'] = int(one(r'Inserted (\d+) buffers in', repair_log))
        result['resized_instances_reported'] = int(one(r'Resized (\d+) instances', repair_log))
    if graphs is not None:
        strict, logic, delays = [json.loads(p.read_text()) for p in graphs]
        if strict['identity_delays_contracted'] or not logic['identity_delays_contracted']:
            raise ValueError('mixed graph comparison modes')
        if not logic['match'] or delays['missing']:
            raise ValueError('unexplained connectivity change')
        result['strict_graph'] = strict
        result['logical_graph'] = logic
        result['delay_cells'] = delays
    return result


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('bits', type=int, choices=(8, 10))
    p.add_argument('work', type=Path)
    p.add_argument('stage', choices=('legal', 'repair', 'cts'))
    p.add_argument('log', type=Path)
    p.add_argument('--completed', choices=('legal', 'audit_legal', 'spread', 'legal_repair', 'cts', 'cts_cluster'))
    p.add_argument('--repair-log', type=Path)
    p.add_argument('--graphs', type=Path, nargs=3, metavar=('STRICT', 'LOGIC', 'DELAYS'))
    a = p.parse_args()
    result = summarize(a.bits, a.work, a.stage, a.log.read_text(), a.completed or a.stage,
                       a.repair_log.read_text() if a.repair_log else None, a.graphs)
    print(json.dumps(result, indent=2))

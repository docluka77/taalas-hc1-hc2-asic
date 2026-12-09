"""Collect the worst reported paths without treating missing paths as zero slack."""
import argparse
import json
import re
from pathlib import Path


def worst(path, corner, sense, stage=None):
    text = path.read_text()
    rows = []
    for chunk in re.split(r'(?m)^Startpoint:\s*', text)[1:]:
        def field(key):
            match = re.search(r'(?m)^' + key + r':\s*(\S+)', chunk)
            if not match:
                raise ValueError(f'{path}: missing {key}')
            return match[1]
        if field('Corner') != corner or field('Path Type') != sense:
            raise ValueError(f'{path}: wrong corner or path type')
        if stage == 'cts' and 'clock network delay (propagated)' not in chunk:
            raise ValueError(f'{path}: missing propagated clock evidence')
        if stage == 'internal' and ('input port clocked' in chunk or 'output port clocked' in chunk
                                    or 'clock network delay (ideal)' in chunk):
            raise ValueError(f'{path}: unexpected port or ideal clock')
        slack = re.search(r'(?m)^\s*(-?\d+\.\d+)\s+slack \((MET|VIOLATED)\)', chunk)
        if not slack:
            raise ValueError(f'{path}: missing slack')
        value = float(slack[1])
        if value and (value < 0) != (slack[2] == 'VIOLATED'):
            raise ValueError(f'{path}: inconsistent slack')
        rows.append(dict(start=chunk.split()[0], end=field('Endpoint'),
                         slack_ns=value, status=slack[2]))
    if not rows:
        raise ValueError(f'{path}: no timed paths')
    return min(rows, key=lambda row: row['slack_ns'])


PROPAGATED = ('cts', 'internal', 'local_clock', 'clock_sta', 'balance', 'trim', 'input_hold', 'handshake', 'ports', 'strengthen', 'critical', 'shorten', 'fanout', 'drive', 'span', 'spatial', 'releaf', 'fix_hold', 'batch1', 'batch2', 'batch3', 'route_global', 'extracted')


def collect(work, stage):
    corners = {}
    for corner in ('ss', 'tt', 'ff'):
        corners[corner] = {
            label: worst(work / f'{stage}.{corner}.{sense}.rpt', corner, sense, stage)
            for label, sense in [('setup', 'max'), ('hold', 'min')]}
    return dict(stage=stage, period_ns=20, parasitics={
                    'route_global': 'global routing estimate',
                    'extracted': 'nominal routed SPEF'}.get(stage, 'placement estimate'),
                clock='propagated' if stage in PROPAGATED else 'ideal',
                all_reported_paths_met=all(row['status'] == 'MET'
                    for pair in corners.values() for row in pair.values()), corners=corners)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('work', type=Path)
    p.add_argument('stage', choices=['legal', 'repair', 'hold', *PROPAGATED])
    args = p.parse_args()
    print(json.dumps(collect(args.work, args.stage), indent=2))

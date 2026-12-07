"""Validate the completed OpenROAD audit independently of the shell wrapper."""
import argparse
import json
from pathlib import Path
import re


def audit(work, bits):
    log = (work / 'audit_cts.log').read_text()
    if log.splitlines()[-1:] != [f'STORIES_STAGE_OK {bits} audit_cts']:
        raise ValueError('missing final OpenROAD completion marker')
    if re.search(r'(?m)^\[(ERROR|FATAL)', log):
        raise ValueError('OpenROAD reported an error')
    for net in ('VDD', 'VSS'):
        if log.count(f'All shapes on net {net} are connected.') != 1:
            raise ValueError('missing or ambiguous connectivity result for ' + net)
        report = work / f'cts.{net}.errors'
        if report.exists() and report.stat().st_size:
            raise ValueError('nonempty error report for ' + net)
    if (work / 'audit_cts.inputs.json').read_bytes() != (work / 'floor.inputs.json').read_bytes():
        raise ValueError('changed mapping inputs')
    for name in ('cts.odb', 'cts.pins.tsv'):
        if not (work / name).stat().st_size:
            raise ValueError('empty ' + name)
    return dict(connected_grids=['VDD', 'VSS'], placement_checked=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('work', type=Path)
    p.add_argument('bits', type=int, choices=(8, 10))
    a = p.parse_args()
    print(json.dumps(audit(a.work, a.bits), indent=2))

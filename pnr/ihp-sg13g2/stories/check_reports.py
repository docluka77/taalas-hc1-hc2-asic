"""Mutation tests against one completed floorplan. No ODB edits."""
import argparse
import re
import tempfile
from pathlib import Path

from audit_floor import audit


def reject(bits, floor, pdn, via, expected):
    try:
        audit(bits, floor, pdn, via)
    except ValueError as exc:
        if expected in str(exc):
            return
        raise
    raise AssertionError('accepted ' + expected)


def test_reports(bits, floor, pdn):
    with tempfile.TemporaryDirectory() as tmp:
        via = Path(tmp) / 'failed_vias.rpt'
        audit(bits, floor, pdn, via)
        reject(bits, floor, pdn.replace('net VSS', 'net UNKNOWN'), via, 'open VSS')
        reject(bits, floor, pdn.replace('STORIES_POWER_TERMS', 'MISSING'), via, 'pin count')
        reject(bits, floor.replace('STORIES_STAGE_OK', 'INCOMPLETE'), pdn, via, 'incomplete')
        reject(bits, floor.replace('Macro ', 'Missing ', 1), pdn, via, 'missing or extra')
        coords = list(re.finditer(r'Bounding box \([^\n]+?\)\. Orientation', floor))
        a, b = coords[:2]
        bad = floor[:b.start()] + a[0] + floor[b.end():]
        reject(bits, bad, pdn, via, 'overlapping macro halos')
        via.write_text('failed via\n')
        reject(bits, floor, pdn, via, 'via failures')
    print(f'INT{bits} valid report accepted, six corruptions rejected')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('bits', type=int, choices=(8, 10))
    p.add_argument('floor_log', type=Path)
    p.add_argument('pdn_log', type=Path)
    args = p.parse_args()
    test_reports(args.bits, args.floor_log.read_text(), args.pdn_log.read_text())

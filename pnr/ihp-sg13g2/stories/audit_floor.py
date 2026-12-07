"""Audit the actual snapped OpenROAD macro coordinates and PDN reports."""
import argparse
import itertools
import json
import re
from pathlib import Path


def require(ok, why):
    if not ok:
        raise ValueError(why)


def audit(bits, floor, pdn, via_report):
    expected = 78 + 4 * bits
    for stage, text in [('floor', floor), ('pdn', pdn)]:
        require(f'STORIES_STAGE_OK {bits} {stage}' in text, f'incomplete {stage}')
        require('[ERROR' not in text, f'OpenROAD error in {stage}')
    boxes = {}
    large = 0
    pattern = (r'Macro (\S+) placed\. Bounding box '
               r'\(([\d.]+)um, ([\d.]+)um\), \(([\d.]+)um, ([\d.]+)um\)'
               r'\. Orientation (\w+)')
    for name, x, y, right, top, orient in re.findall(pattern, floor):
        require(name not in boxes and orient in ('R0', 'R180'), name)
        x, y, right, top = map(float, (x, y, right, top))
        wide = name.startswith('embeddings.')
        large += int(wide)
        require(abs(right - x - (1520.16 if wide else 416.64)) < .002, name)
        require(abs(top - y - 618.30) < .002, name)
        require(x >= 100.32 and y >= 102.06 and right <= 8899.68 and top <= 8898.12, name)
        boxes[name] = (x, y, right, top)
    require(len(boxes) == expected and large == 4, 'missing or extra SRAM')
    gaps = []
    for (a, (x, y, r, t)), (b, (xx, yy, rr, tt)) in itertools.combinations(boxes.items(), 2):
        gap = max(x - rr, xx - r, y - tt, yy - t)
        require(gap >= 10, f'overlapping macro halos: {a} {b}')
        gaps.append(gap)
    require(re.search(r'Number of I/O\s+272\b', floor), 'I/O count')
    require(re.search(r'Number of I/O w/o sink\s+0\b', floor), 'disconnected I/O')
    require(f'STORIES_POWER_TERMS {3*expected}\n' in pdn, 'supply pin count')
    for net in ('VDD', 'VSS'):
        require(f'All shapes on net {net} are connected.' in pdn, f'open {net}')
    require(not via_report.exists() or via_report.stat().st_size == 0, 'PDN via failures')
    area = re.search(r'Design area ([\d.]+) u\^2', floor)
    require(area, 'missing design area')
    return dict(bits=bits, small_srams=expected-large, large_srams=large, io=272,
                supply_pins=3*expected, connected_grids=['VDD', 'VSS'],
                failed_via_markers=0, min_axis_clearance_um=round(min(gaps), 3),
                design_area_mm2=float(area[1])/1e6, die_outline_mm2=81)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('bits', type=int, choices=(8, 10))
    p.add_argument('floor_log', type=Path)
    p.add_argument('pdn_log', type=Path)
    p.add_argument('work', type=Path)
    args = p.parse_args()
    require(args.work.is_dir() and (args.work / 'pdn.odb').stat().st_size, 'missing checkpoint')
    result = audit(args.bits, args.floor_log.read_text(), args.pdn_log.read_text(),
                   args.work / 'failed_vias.rpt')
    print(json.dumps(result, indent=2))

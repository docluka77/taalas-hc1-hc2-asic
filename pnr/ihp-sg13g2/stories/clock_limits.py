"""Audit every rise/fall, min/max observation against IHP SRAM clock axes."""
import argparse
import csv
from itertools import product
import json
import math
from pathlib import Path
import re

CORNERS = dict(ss='slow_1p08V_125C', tt='typ_1p20V_25C', ff='fast_1p32V_m55C')
CELLS = ('RM_IHPSG13_1P_4096x16_c3_bm_bist', 'RM_IHPSG13_1P_8192x32_c4')


def bounds(text):
    if not re.search(r'time_unit\s*:\s*"1ns"', text):
        raise ValueError('expected nanoseconds')
    axes = []
    for name in ('CLKTRAN_constraint', 'SIG2SRAM_constraint', 'SIG2SRAM_delay'):
        blocks = re.findall(r'lu_table_template\('+name+r'_template\)\s*\{([^}]+)', text)
        if len(blocks) != 1:
            raise ValueError('missing or duplicate template ' + name)
        axis = [float(t) for t in re.search(r'index_1\s*\(\s*"([^"]+)"', blocks[0])[1].split(',')]
        if len(axis) < 2 or any(a >= b for a, b in zip(axis, axis[1:])):
            raise ValueError('invalid table axis')
        axes.append((axis[0], axis[-1]))
    return max(a for a,b in axes), min(b for a,b in axes)


def flop_bounds(text):
    """Require explicit, uniform limits on every CLK pin in this library."""
    if not re.search(r'time_unit\s*:\s*"1ns"', text):
        raise ValueError('expected nanoseconds')
    blocks = re.findall(r'pin\s*\(\s*"?CLK"?\s*\)\s*\{([^{}]*)', text)
    values = set()
    for block in blocks:
        # Nested test_cell pin declarations repeat direction only.
        if re.search(r'direction\s*:',block) and not re.search(r'clock\s*:\s*true\s*;',block):
            continue
        matches = re.findall(r'max_transition\s*:\s*([0-9.eE+-]+)\s*;', block)
        if len(matches) != 1 or not 0 < float(matches[0]) < math.inf:
            raise ValueError('missing or invalid CLK limit')
        values.add(float(matches[0]))
    if len(values) != 1:
        raise ValueError('expected a common CLK limit')
    return 0., values.pop()


def audit(rows, limits, expected, *, flops=False):
    suffix = '/CLK' if flops else '/A_CLK'
    if expected <= 0:
        raise ValueError('empty sink set')
    seen = set()
    pins = set()
    result = {}
    for row in rows:
        pin, c, edge, bound = [row[k] for k in ('pin','corner','edge','bound')]
        key = pin, c, edge, bound
        value = float(row['slew_ns'])
        if key in seen or not pin.endswith(suffix) or not math.isfinite(value):
            raise ValueError('invalid or duplicate observation ' + str(key))
        seen.add(key)
        pins.add(pin)
        lo, hi = limits[c]
        group = result.setdefault(c, dict(range_ns=[lo,hi], min_ns=value, max_ns=value,
                                          out_of_range=0, failing_pins=set(), observations=0))
        group['observations'] += 1
        group['min_ns'] = min(group['min_ns'], value)
        if value >= group['max_ns']:
            group.update(max_ns=value, worst_pin=pin, worst_edge=edge)
        if not lo <= value <= hi:
            group['out_of_range'] += 1
            group['failing_pins'].add(pin)
    if len(pins) != expected or seen != set(product(pins,CORNERS,('rise','fall'),('min','max'))):
        raise ValueError('incomplete or unexpected clock coverage')
    for group in result.values():
        group['failing_pins'] = len(group['failing_pins'])
    return {'registers' if flops else 'macros': len(pins), 'observations': len(seen),
            'corners': result, 'passed': all(not g['out_of_range'] for g in result.values())}


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('report','views','corners'):
        p.add_argument(arg,type=Path)
    p.add_argument('--bits',type=int,choices=(8,10),default=10)
    args = p.parse_args()
    limits = {}
    for corner, suffix in CORNERS.items():
        root = args.views if corner == 'tt' else args.corners
        ranges = {bounds((root / (cell+'_'+suffix+'.lib')).read_text()) for cell in CELLS}
        if len(ranges) != 1:
            raise ValueError('different SRAM limits require per-master lookup')
        limits[corner] = ranges.pop()
    with args.report.open() as f:
        result = audit(csv.DictReader(f,delimiter='\t'), limits, 78+4*args.bits)
    print(json.dumps(result,indent=2))
    if not result['passed']:
        raise SystemExit(1)

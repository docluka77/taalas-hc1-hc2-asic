"""Measure SRAM signal pin overlap with vertical M2 track centers in nm.

A pin can still be reached from an off-track stub. This geometry check is
neither a detailed-route failure nor proof of a legal via landing.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re


def nm(number):
    return round(1000 * float(number))


def signals(text):
    result = {}
    for name, body in re.findall(r'(?ms)^  PIN (\S+)\n(.*?)^  END \1\s*$', text):
        if 'USE SIGNAL' not in body:
            continue
        layer = re.findall(r'(?m)^\s*LAYER (\w+) ;', body)
        rect = re.findall(r'RECT ([\d.]+) [\d.]+ ([\d.]+) [\d.]+ ;', body)
        if layer != ['Metal2'] or len(rect) != 1 or name in result:
            raise ValueError('expected one M2 landing for ' + name)
        result[name] = tuple(map(nm, rect[0]))
    if 'A_CLK' not in result or len(result) != text.count('USE SIGNAL'):
        raise ValueError('incomplete LEF pins')
    return result


def misses(pins, orient, left, right, offset, pitch):
    if orient not in ('R0', 'R180'):
        raise ValueError(orient)
    bad = []
    for name, (start, end) in pins.items():
        x, x2 = (left + start, left + end) if orient == 'R0' else (right - end, right - start)
        if (offset - x) % pitch > x2 - x:
            bad.append(name)
    return bad


def audit(floor, views, bits):
    t = (views / 'make_tracks.tcl').read_text()
    m = re.search(r'^make_tracks Metal2 -x_offset ([0-9.]+) -x_pitch ([0-9.]+)', t, re.M)
    if not m or not re.search(r'LAYER Metal2\s+TYPE\s+ROUTING ;\s+DIRECTION\s+VERTICAL', (views / 'sg13g2_tech.lef').read_text()):
        raise ValueError('unexpected Metal2 tracks')
    offset, pitch = map(nm, m.groups())
    lib = {key: signals((views / ('RM_IHPSG13_1P_' + master + '.lef')).read_text())
           for key, master in [('narrow', '4096x16_c3_bm_bist'), ('wide', '8192x32_c4')]}
    pattern = (r'Macro (\S+) placed\. Bounding box '
               r'\(([\d.]+)um, [\d.]+um\), \(([\d.]+)um, [\d.]+um\)'
               r'\. Orientation (\w+)')
    summary = Counter()
    seen = set()
    by_pin = Counter()
    shifts = {}
    for name, l, r, orient in re.findall(pattern, floor):
        kind = 'wide' if name.startswith('embeddings.') else 'narrow'
        pins = lib[kind]
        left, right = nm(l), nm(r)
        if name in seen or right - left != {'wide': 1520160, 'narrow': 416640}[kind]:
            raise ValueError(name)
        seen.add(name)
        bad = misses(pins, orient, left, right, offset, pitch)
        by_pin.update(p.split('[')[0] for p in bad)
        summary[kind] += 1
        summary['signals'] += len(pins)
        summary['no_track_center'] += len(bad)
        key = (kind, orient, left % pitch)
        if key not in shifts:
            candidates = []
            for dx in range(-pitch//2, pitch//2, 5):
                trial = misses(pins, orient, left + dx, right + dx, offset, pitch)
                if 'A_CLK' not in trial:
                    candidates.append((len(trial), abs(dx), dx))
            count, _, delta = min(candidates)
            shifts[key] = dict(kind=kind, orientation=orient, x_mod_nm=left % pitch,
                               pins_missed=len(bad), clock_missed='A_CLK' in bad,
                               trial_dx_nm=delta, trial_missed=count, macros=0)
        shifts[key]['macros'] += 1
        summary['trial_no_track_center'] += shifts[key]['trial_missed']
    if summary['wide'] != 4 or summary['narrow'] != 74 + 4 * bits:
        raise ValueError('missing macros')
    return dict(actual_and_trial=dict(summary), actual_misses=dict(by_pin),
                x_pitch_nm=pitch, groups=list(shifts.values()))


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('floor_log', type=Path)
    p.add_argument('views', type=Path)
    p.add_argument('bits', choices=(8, 10), type=int)
    args = p.parse_args()
    print(json.dumps(audit(args.floor_log.read_text(), args.views, args.bits), indent=2))


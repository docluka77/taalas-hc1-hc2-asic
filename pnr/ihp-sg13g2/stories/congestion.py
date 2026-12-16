"""Track summed global-route markers separately from final layer overflow."""
import argparse
from collections import Counter
import json
from pathlib import Path
import re

PATTERN = (r'(?m)^violation type: (Horizontal|Vertical) congestion\n'
           r'\s*srcs:([^\n]+)\n\s*comment: capacity:(\d+) usage:(\d+) overflow:(\d+)\n'
           r'\s*bbox = \(([\d.]+), ([\d.]+)\) - \(([\d.]+), ([\d.]+)\) on Layer -$')


def markers(text):
    items = re.findall(PATTERN,text)
    if not items or text.count('violation type:') != len(items):
        raise ValueError('empty or partial congestion report')
    faces = Counter()
    regions = Counter()
    repeated = set()
    flash = 0
    zero = 0
    peak = 0
    for direction, names, cap, used, excess, x0,y0,x1,y1 in items:
        cap, used, excess = map(int,(cap,used,excess))
        if cap+excess!=used or excess==0:
            raise ValueError('inconsistent local congestion')
        key=(direction,x0,y0,x1,y1)
        if key in repeated:
            raise ValueError('duplicate marker')
        repeated.add(key)
        faces[direction]+=excess
        zero+=int(cap==0)
        peak=max(peak,excess)
        regions[(int(float(x0)//100)*100,int(float(y0)//100)*100)]+=excess
        flash+=int(any(name.startswith('net:flash_leg_') or name=='net:net58678'
                       for name in names.split()))
    return dict(listed=len(items),by_direction=faces,zero_capacity=zero,
                peak=peak,flash_branch_rows=flash,hot_100um_tiles=regions.most_common(4))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('reports',nargs='+',type=Path)
    args=p.parse_args()
    print(json.dumps([dict(report=r.name,**markers(r.read_text())) for r in args.reports],indent=2))

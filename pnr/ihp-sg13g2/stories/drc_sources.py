"""Capped OpenROAD marker samples. Never extrapolate them to full counts."""
import re
from pathlib import Path
import json
from collections import Counter
import sys


def analyze(report):
    rows = re.findall(r'(?m)^violation type: (.+)\n\s*srcs:([^\n]*)\n\s*bbox = '
                      r'\(([\d.-]+), ([\d.-]+)\) - \(([\d.-]+), ([\d.-]+)\) on Layer (\S+)', report)
    if len(rows) != report.count('violation type:') or not rows:
        raise ValueError('missing or incomplete marker data')
    count = Counter()
    pdn = Counter()
    m2 = Counter()
    x = Counter()
    y = Counter()
    nets = Counter()
    for kind, srcs, x0, y0, x1, y1, layer in rows:
        count[kind] += 1
        if layer != 'Metal2':
            continue
        m2[kind] += 1
        pins = srcs.split()
        if set(pins).intersection({'net:VDD', 'net:VSS'}):
            pdn[kind] += 1
            for token in pins:
                if token.startswith('net:') and token not in ('net:VDD','net:VSS'):
                    nets[token[4:]] += 1
            x[round((float(x0)+float(x1))*500)%75600] += 1
            y[round((float(y0)+float(y1))*500)%7560] += 1
    return dict(markers=len(rows), sampled=count, metal2=m2, metal2_supply=pdn,
                x_mod_75600_nm=x.most_common(6), y_mod_7560_nm=y.most_common(6),
                unique_other_nets=len(nets), top_other=nets.most_common(4))

if __name__ == '__main__':
    print(json.dumps({Path(p).name:analyze(Path(p).read_text()) for p in sys.argv[1:]}))

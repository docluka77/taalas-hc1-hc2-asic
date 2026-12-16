"""Reject impossible global capacities before accepting routed-RC evidence."""
import json
import re
import sys
from pathlib import Path


def capacity(text, strict=False):
    warnings = [line for line in text.splitlines()
                if 'GRT-0114' in line or 'underflow in reduce' in line.lower()]
    if warnings:
        raise ValueError(f'GRT capacity underflow ({len(warnings)} warnings)')
    rows = re.findall(r'^(Metal[1-5]|TopMetal[12])\s+(Horizontal|Vertical)'
                      r'\s+(\d+)\s+(\d+)\s+[\d.]+%', text, re.M)
    data = {}
    for layer, direction, gross, usable in rows:
        if layer in data or int(usable) > int(gross):
            raise ValueError('invalid layer capacity ' + layer)
        data[layer] = int(usable)
    if strict:
        if len(data) != 7:
            raise ValueError('expected complete SG13G2 layer capacities')
        # This exact four-row INT10 floorplan already includes the original
        # verified M4 adjustment. A new floorplan needs its own baseline.
        baseline = dict(Metal1=0, Metal2=15499440, Metal3=17833403, Metal4=15494269,
                        Metal5=17004719, TopMetal1=1668070, TopMetal2=1053579)
        if any(data[k] > v for k, v in baseline.items()):
            raise ValueError('capacity increased over the INT10 baseline')
        lines = re.findall(r'^(Metal[1-5]|TopMetal[12])\s+(\d+)\s+\d+\s+[\d.]+%'
                           r'\s+(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s*$', text, re.M)
        if len(lines) != 7 or {k: int(n) for k, n, *_ in lines} != data:
            raise ValueError('final capacities do not match initial table')
        if any(int(v) for row in lines for v in row[2:]):
            raise ValueError('layer overflow')
        total = re.findall(r'^Total\s+(\d+)\s+\d+\s+[\d.]+%\s+0\s*/\s*0\s*/\s*0\s*$', text, re.M)
        if total != [str(sum(data.values()))]:
            raise ValueError('bad or nonzero total overflow')
    return data


if __name__ == '__main__':
    print(json.dumps(capacity(Path(sys.argv[1]).read_text(), True), indent=2))


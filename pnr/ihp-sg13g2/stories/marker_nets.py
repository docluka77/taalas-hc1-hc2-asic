"""Classify sampled Metal2 shorts and spacing from the matching netlist."""
from pathlib import Path
import json
import re
from collections import Counter
import sys


def classify(pins, reports):
    wanted = set()
    samples = {}
    for report in reports:
        text = report.read_text()
        entries = []
        for kind, tokens in re.findall(r'(?m)^violation type: (Short|Metal Spacing)\n\s*srcs:([^\n]+)\n[^\n]+ on Layer Metal2$', text):
            nets = [s[4:] for s in tokens.split() if s.startswith('net:')]
            entries.append((kind,nets))
            wanted.update(nets)
        if not entries:
            raise ValueError('empty M2 report')
        samples[report.name] = entries
    fan = Counter()
    mac = set()
    clk = set()
    with pins.open() as db:
        for line in db:
            row = line.rstrip('\n').split('\t')
            if row[0] != 'I':
                continue
            for i in range(4,len(row),2):
                net = row[i].replace('\\','')
                if net not in wanted:
                    continue
                fan[net] += 1
                if row[2].startswith('RM_IHPSG13'):
                    mac.add(net)
                if row[i-1] in ('CLK','A_CLK') or row[2].startswith('sg13g2_clk'):
                    clk.add(net)
    def tag(nets):
        if set(nets).intersection({'VDD','VSS'}):
            return 'includes_supply'
        if not nets or not all(n in fan for n in nets):
            return 'unknown'
        if mac.intersection(nets):
            return 'direct_sram'
        if clk.intersection(nets):
            return 'clock'
        if max(fan[n] for n in nets)>10:
            return 'other_gt10_terms'
        return 'other_le10_terms'
    return {name:{kind:Counter(tag(nets) for k,nets in rows if k==kind)
                  for kind in ['Short','Metal Spacing']} for name,rows in samples.items()}

if __name__ == '__main__':
    print(json.dumps(classify(Path(sys.argv[1]),list(map(Path,sys.argv[2:]))),indent=2))

"""Read OpenROAD detailed-route progress without treating samples as totals."""
import argparse
import collections
import json
from pathlib import Path
import re


def progress(text):
    steps = []
    current = None
    warnings = collections.Counter()
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if 'DRT-0418' in line and 'no pins on routing grid' in line:
            warnings[line.split('/')[-1].split()[0].split('[')[0]] += 1
        m = re.match(r'\[INFO DRT-0195\] Start (\d+)', line)
        if m:
            current = dict(iteration=int(m[1]))
            steps.append(current)
        if current is None:
            continue
        m = re.search(r'Completing (\d+)% with (\d+) violations', line)
        if m:
            current['last_sample'] = dict(percent=int(m[1]), violations=int(m[2]))
        m = re.search(r'DRT-0199\]\s+Number of violations = (\d+)', line)
        if not m:
            continue
        total = int(m[1])
        current['total'] = total
        if total == 0 or i + 1 >= len(lines):
            continue
        # The router writes adjacent fixed-width fields. A seven-digit
        # Metal2 count can touch the preceding Via1 count.
        header = lines[i + 1]
        if not header.startswith('Viol/Layer') or (len(header) - 15) % 7:
            raise ValueError('unexpected layer summary')
        columns = range(15, len(header), 7)
        names = [header[j:j+7].strip() for j in columns]
        if len(set(names)) != len(names) or 'Metal2' not in names:
            raise ValueError('invalid layer header')
        counts = {}
        for row in lines[i+2:]:
            if row.startswith('[') or len(row) != len(header):
                break
            counts[row[:15].strip()] = dict(zip(names, (int(row[j:j+7]) for j in columns)))
        if sum(sum(v.values()) for v in counts.values()) == total:
            current['metal2'] = {k: v['Metal2'] for k, v in counts.items()}
            current['layers'] = {k: sum(v[k] for v in counts.values()) for k in names}
        elif i + 2 + len(counts) < len(lines) - 1:
            raise ValueError('layer totals disagree with router')
    return dict(iterations=steps, off_track_warnings_seen=dict(warnings),
                warning_limit_reached='DRT-0418] message limit' in text,
                detail_stage_finished=bool(re.search(r'^STORIES_STAGE_OK (?:8|10) route_detail$', text, re.M)))


def samples(files):
    seen = None
    result = []
    for path in files:
        text = path.read_text()
        markers = re.findall(r'^violation type: (.*)\n\s*srcs: (.*)\n\s*bbox = (.*) on Layer (.*)$', text, re.M)
        if not markers or len(markers) != text.count('violation type:'):
            raise ValueError('empty or incomplete sample ' + path.name)
        keys = {(t, tuple(sorted(n.split())), b, lay) for t, n, b, lay in markers}
        seen = keys if seen is None else seen & keys
        result.append(dict(report=path.name, listed=len(markers),
                           listed_types=dict(collections.Counter(x[0] for x in markers)),
                           listed_layers=dict(collections.Counter(x[-1] for x in markers))))
    return dict(samples=result, listed_in_all=len(seen or ()),
                persistent_listed_layers=dict(collections.Counter(x[-1] for x in seen or ())))


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('log', type=Path)
    p.add_argument('reports', nargs='*', type=Path)
    args = p.parse_args()
    print(json.dumps(dict(**progress(args.log.read_text()), **samples(args.reports)), indent=2))


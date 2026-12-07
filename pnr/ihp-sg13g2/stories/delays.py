"""Inventory SRAM boundary delay replacements independently of graph reduction."""
import argparse
from collections import Counter
import json
from pathlib import Path


def delays(path):
    result = {}
    with path.open() as f:
        for line in f:
            if 'sg13g2_dlygate' not in line:
                continue
            tag, name, cell, _ = line.split('\t', 3)
            if tag == 'I' and cell.startswith('sg13g2_dlygate'):
                result[name] = cell
    return result


def compare(before, after):
    original = delays(before)
    if not original:
        raise ValueError('expected SRAM boundary delay cells')
    changes = Counter()
    removed = original.copy()
    with after.open() as f:
        for line in f:
            tag, name, cell, _ = line.split('\t', 3)
            if tag != 'I' or name not in original:
                continue
            prev = removed.pop(name)
            if prev != cell:
                changes[prev + ' -> ' + cell] += 1
    return dict(original=len(original), changed=sum(changes.values()),
                missing=len(removed), substitutions=dict(sorted(changes.items())))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('before', type=Path)
    parser.add_argument('after', type=Path)
    a = parser.parse_args()
    print(json.dumps(compare(a.before, a.after), indent=2))

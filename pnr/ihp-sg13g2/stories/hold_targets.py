"""Select only original SRAM DIN delay cells on reported negative hold paths."""
import argparse
from pathlib import Path
import re


def targets(work):
    requested = set()
    for corner in ('ss', 'tt', 'ff'):
        text = (work / f'repair.{corner}.min.rpt').read_text()
        paths = re.split(r'(?m)^Startpoint:', text)[1:]
        if not paths:
            raise ValueError(f'no min paths at {corner}')
        for path in paths:
            if 'slack (VIOLATED)' not in path:
                continue
            hits = re.findall(r'(\S+/boundary_A_DIN_\d+_0)/X \(sg13g2_buf_1\)', path)
            if len(hits) != 1:
                raise ValueError('inspect non-DIN or ambiguous hold path: ' + path[:160])
            requested.add(hits[0])
    if not requested:
        raise ValueError('no applicable hold ECO')
    found = {}
    for stage, expected in [('legal', 'sg13g2_dlygate4sd3_1'), ('repair', 'sg13g2_buf_1')]:
        selected = {}
        with (work / f'{stage}.pins.tsv').open() as stream:
            for line in stream:
                if '/boundary_A_DIN_' not in line:
                    continue
                tag, name, cell, *_ = line.rstrip('\n').split('\t')
                key = name.replace('\\', '')
                if tag == 'I' and key in requested:
                    if key in selected or cell != expected:
                        raise ValueError(f'unexpected {stage} cell {name} {cell}')
                    selected[key] = name
        if set(selected) != requested or (found and found != selected):
            raise ValueError('inconsistent physical instance names')
        found = selected
    return sorted(found.values())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work', type=Path)
    for name in targets(parser.parse_args().work):
        print(name)

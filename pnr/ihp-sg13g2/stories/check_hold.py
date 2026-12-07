"""Require identical named connections and exactly the requested master changes."""
from pathlib import Path
import argparse
import json

from hold_targets import targets


def records(path):
    with path.open() as f:
        for line in f:
            tag, name, cell, *pins = line.rstrip('\n').split('\t')
            if tag == 'P':
                if len(pins) != 1:
                    raise ValueError(name)
                yield (tag, name), (cell, pins[0])
            elif tag == 'I' and len(pins) % 2 == 0:
                yield (tag, name), (cell, tuple(sorted(zip(pins[::2], pins[1::2]))))
            else:
                raise ValueError(name)


def check(work):
    expected = set(targets(work))
    before = {}
    for key, record in records(work / 'repair.pins.tsv'):
        if key in before:
            raise ValueError(f'duplicate {key}')
        before[key] = record
    count = len(before)
    changed = set()
    for key, (cell, pins) in records(work / 'hold.pins.tsv'):
        old, previous = before.pop(key)
        if previous != pins:
            raise ValueError(f'rewired {key}')
        if cell != old:
            if (key[0] != 'I' or old != 'sg13g2_buf_1' or cell != 'sg13g2_dlygate4sd3_1'):
                raise ValueError(f'unexpected swap {key}')
            changed.add(key[1])
    if before or changed != expected:
        raise ValueError('missing instances or unexpected target set')
    return dict(records=count, restored=sorted(changed), identical_named_signal_connections=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work', type=Path)
    print(json.dumps(check(parser.parse_args().work), indent=2))

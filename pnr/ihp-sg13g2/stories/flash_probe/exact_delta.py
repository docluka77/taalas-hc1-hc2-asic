"""Audit the precise signal change for the shared Flash branch on the folded map."""
import hashlib
import json
from pathlib import Path
import sys

TAPS = {b'_1326742_': b'B1', b'_1326869_': b'A2', b'_1327120_': b'A2'}
SOURCE = b'net58678'
TARGET = b'common_leg_1_out'
BUFFER = b'I\tcommon_leg_1\tsg13g2_buf_16\tX\tcommon_leg_1_out\tA\tnet58678\n'


def check(prior, candidate):
    """Require identical dump order and byte-identical rows outside the three taps."""
    changed = []
    ends = set()
    inserted = rows = 0
    before = hashlib.sha256()
    after = hashlib.sha256()
    for line in candidate:
        rows += 1
        after.update(line)
        if line == BUFFER:
            inserted += 1
            continue
        base = prior.readline()
        before.update(base)
        if not base or TARGET in base.split() or b'common_leg_1' in base.split():
            raise ValueError(f'unexpected baseline at row {rows}')
        if SOURCE not in base:
            if line != base:
                raise ValueError(f'other change at row {rows}')
            continue
        parts = base.rstrip(b'\n').split(b'\t')
        for index, net in enumerate(parts):
            if net != SOURCE:
                continue
            if parts[0] != b'I' or index < 4 or index % 2:
                raise ValueError('unexpected original connection')
            inst, pin = parts[1], parts[index - 1]
            if (inst, pin) in ends:
                raise ValueError('repeated original connection')
            ends.add((inst, pin))
            if (inst, pin) in {(b'wire58678', b'X'), (b'_1286566_', b'A')}:
                if parts[2] != b'sg13g2_buf_16':
                    raise ValueError('wrong driver or local load')
            elif TAPS.get(inst) == pin and parts[2] == b'sg13g2_a22oi_1':
                changed.append((inst + b'/' + pin).decode())
                parts[index] = TARGET
            else:
                raise ValueError('unrecognized load')
        if line != b'\t'.join(parts) + b'\n':
            raise ValueError(f'wrong net or pin at row {rows}')
    if prior.readline() or len(ends) != 5 or len(changed) != 3 or inserted != 1:
        raise ValueError('incomplete original or candidate')
    return dict(prior_rows=rows - 1, candidate_rows=rows, changed_pins=sorted(changed),
                new_instance=BUFFER.split(b'\t')[1].decode(), prior_sha256=before.hexdigest(),
                candidate_sha256=after.hexdigest())


if __name__ == '__main__':
    with Path(sys.argv[1]).open('rb') as old, Path(sys.argv[2]).open('rb') as new:
        print(json.dumps(check(old, new), indent=2))

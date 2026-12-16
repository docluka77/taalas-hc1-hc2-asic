"""Build per-pin STA annotations from known VCS cycle samples."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re


def vector(name, width):
    return [f'{name}[{i}]' for i in range(width)]


HOST = (['rst_n', 'logit_ready_i', 'out_ready_i', 'cmd_valid_i'] +
        vector('prompt_len_i', 10) + vector('answer_len_i', 10) + ['stop_eos_i'] +
        vector('eos_id_i', 9) + ['in_valid_i'] + vector('token_i', 20) +
        ['cfg_valid_i'] + vector('cfg_space_i', 3) + vector('cfg_addr_i', 16) +
        vector('cfg_data_i', 128))


def pins(scope):
    scope = re.sub(r'\.unnamed\$\$_\d+$', '', scope)
    if scope == 'tb_stories.host_activity':
        return '', HOST
    match = re.fullmatch(r'tb_stories\.dut\.([a-zA-Z0-9_.\[\]]+\.ram)\.(wide|narrow)_activity', scope)
    if not match:
        raise ValueError('unmapped scope ' + scope)
    inst = match[1] + '/ram/'
    data, addr = (32, 13) if match[2] == 'wide' else (16, 12)
    return inst, (['A_MEN', 'A_WEN', 'A_REN'] + vector('A_ADDR', addr) +
                  vector('A_DIN', data) + vector('A_DOUT', data))


def convert(log, target):
    rows = {}
    windows = set()
    scopes = set()
    counters = Counter()
    read_cycles = 0
    with log.open() as f:
        for line in f:
            if not line.startswith('POWER_SAMPLE '):
                continue
            _, scope, *raw = line.split()
            idx, cycles, known, ones, adjacent, flips = map(int, raw)
            name, keys = pins(scope)
            if not (0 <= idx < len(keys) and 0 <= ones <= known <= cycles and
                    0 <= flips <= adjacent <= max(0, known-1) and cycles > 1):
                raise ValueError('invalid sample ' + line.strip())
            key = name + keys[idx]
            if key in rows:
                raise ValueError('duplicate pin ' + key)
            if known == cycles and adjacent != cycles-1:
                raise ValueError('missing cycle pair')
            if keys[idx] == 'A_MEN':
                read_cycles += ones
            if not adjacent:
                counters['no_known_pairs'] += 1
            elif known != cycles:
                counters['partial'] += 1
            else:
                counters['complete'] += 1
            windows.add(cycles)
            scopes.add(name)
            rows[key] = (flips, adjacent, ones, known)
    if len(windows) != 1 or len(rows) != 203 + 114*47 + 4*80 or len(scopes) != 119 or '' not in scopes:
        raise ValueError('incomplete or mixed INT10 activity')
    if not read_cycles or sum(rows[k][0] for k in HOST) == 0:
        raise ValueError('empty workload')
    with target.open('w') as f:
        for key, (flips, adjacent, ones, known) in sorted(rows.items()):
            # Do not coerce an X-only signal to a constant zero.
            if adjacent:
                print(key, f'{flips/adjacent:.12f}', f'{ones/known:.12f}', sep='\t', file=f)
    return dict(cycles=windows.pop(), macro_instances=len(scopes)-1, samples=len(rows),
                qualifiers=counters, enabled_macro_cycles=read_cycles,
                annotated=len(rows)-counters['no_known_pairs'],
                activity_sha256=hashlib.sha256(target.read_bytes()).hexdigest())


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('log', type=Path)
    p.add_argument('target', type=Path)
    args = p.parse_args()
    print(json.dumps(convert(args.log, args.target), indent=2))


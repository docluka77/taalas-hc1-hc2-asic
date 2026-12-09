"""Compare matched Stories maps and require identical full-model VCS traces."""
import argparse
import json
from pathlib import Path

from verify import check_map, compare, require


def read(path):
    return json.loads(path.read_text())


def measure(root, bits, groups, views, corners, rtl):
    mapped = root / f'map{bits}'
    hashes = check_map(mapped, views, corners, bits, rtl)
    audit = read(mapped / 'audited.json')
    require(all(audit[name + '_sha256'] == hashes[name] for name in ('isolated.v', 'boundary.v')),
            'stale timing audit')
    require(audit['inputs'] == read(mapped / 'inputs.json')['inputs'], 'stale mapping inputs')
    paths = read(groups / 'groups.json')
    script = (groups / 'groups.tcl').read_text()
    require(str(mapped.resolve() / 'isolated.v') in script and
            'GROUPS_COMPLETE' in (groups / 'sta.log').read_text(), 'wrong path report')
    for name in ('square', 'mac_sum', 'total_q', 'flash_feedback', 'flash_partial', 'first_pair'):
        require(name in paths and paths[name]['registers'] > 0, 'missing path group ' + name)
    return dict(mapped=hashes, rtl={k:v for k,v in audit['inputs'].items() if k.endswith('.sv')},
                total_mm2=audit['total_mm2'], macro_mm2=audit['macro_mm2'],
                timing=audit['timing'], slow_groups=paths)


def report(a):
    data = dict(period_ns=20, stage='mapped, ideal wires and clocks', heads={})
    for bits in (10, 8):
        old = measure(a.before, bits, a.after/f'before{bits}', a.views, a.corners, a.baseline_rtl)
        new = measure(a.after, bits, a.after/f'after{bits}', a.views, a.corners, None)
        require(old['macro_mm2'] == new['macro_mm2'], 'memory area changed')
        require({'mac_group','square_input_q'} <= new['slow_groups'].keys(), 'missing new pipeline')
        sim = a.after/f'v{bits}/stories_rtl'
        base = a.before/f'v{bits}/stories_rtl'
        cases = compare(sim, base, bits)
        meta = read(sim/'verified.json')
        previous = read(base/'verified.json')
        for x,y in zip(meta['results'], previous['results']):
            require(x['requests'] == y['requests'], 'request timing or generation changed')
        data['heads'][bits] = dict(before=old, after=new, cases=cases,
            compared_bits=sum(x['stage_bits']+x['logit_bits'] for x in cases.values()),
            model={k:meta[k] for k in ('checkpoint','tokenizer','corpus','image')})
    return data


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('before','after','baseline-rtl','views','corners'):
        p.add_argument('--'+arg, type=Path, required=True)
    print(json.dumps(report(p.parse_args()), indent=2))

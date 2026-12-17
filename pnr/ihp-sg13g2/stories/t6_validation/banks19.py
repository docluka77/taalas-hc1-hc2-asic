"""Compare group 1 banks 1/9 with four fixed combinations of macro and leaf placement."""
import json
import sys
import re
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from kv_t6.compare import compare, ORDER
from kv_t6.corridor import require, digest
from route_capacity import capacity

# The phase adjustment changes blockages. Swapping leaf rows alone must
# retain exactly the reference with the same macro positions.
LAYERS = ('Metal1', 'Metal2', 'Metal3', 'Metal4', 'Metal5', 'TopMetal1', 'TopMetal2')
ORIGINAL = (0, 220277, 252264, 220260, 248194, 24240, 16258)
SHIFTED = (0, 220375, 252264, 220261, 248098, 24240, 16258)


def check_capacity(variant, actual):
    require(variant in ORDER, 'unknown variant')
    reference = SHIFTED if variant in ('phase', 't6') else ORIGINAL
    require(actual == dict(zip(LAYERS, reference)), 'fixture layer capacity mismatch')


def inspect(root):
    results = compare(root)
    cases = {}
    require(len({digest(root / v / 'check.tcl') for v in ORDER}) == 1, 'router commands differ')
    require(len({v['plan_sha256'] for v in results.values()}) == 1, 'mixed plans')
    for variant, record in results.items():
        work = root / variant
        for key, bank in zip((1, 9), record['macros']):
            name = f'kv_group[1].cache.depth[0].width_bank[{key}].narrow.ram/ram'
            require(bank['instance'] == name, 'wrong group or bank')
        rows = (work / 'inputs.sha256').read_text().splitlines()
        expected = ['kv.v', 'place.tcl', 'trace.tsv', 'geometry.json', 'targets.json', 'check.tcl']
        require([line.split()[-1] for line in rows] == expected, 'incomplete manifest')
        for row in rows:
            sha, filename = row.split()
            require(Path(filename).name == filename and digest(work / filename) == sha, 'input changed')
        commands = (work / 'check.tcl').read_text().splitlines()
        require([line for line in commands if 'set_global_routing_' in line] ==
                ['set_global_routing_random -seed 1701 -capacities_perturbation_percentage 0'], 'router settings')
        cap = capacity((work / 'run.log').read_text(), True)
        check_capacity(variant, cap)
        keys = ('variant', 'annotated', 'drc', 'wire_um', 'm2_um', 'active_net_pf', 'total_pf',
                'worst_bank_ns', 'rails', 'power', 'metal2_by_iteration')
        cases[variant] = {k: record[k] for k in keys}
        cases[variant].update(capacity=cap, inputs_sha256=digest(work / 'inputs.sha256'),
                              short=[v.get('Short', 0) for v in record['metal2_by_iteration']])
        short_pairs = []
        for step, count in enumerate(cases[variant]['short'][1:], start=1):
            report = (work / f'kv.drc-{step}.rpt').read_text()
            hits = re.findall(r'violation type: Short\n\s*srcs: (.*)\n\s*bbox = .* on Layer Metal2$', report, re.M)
            require(len(hits) == count, 'Metal2 marker count changed')
            short_pairs.append([sorted(hit.split()) for hit in hits])
        cases[variant]['short_sources_after_repairs'] = short_pairs
    common = {k: results['base'][k] for k in ('netlist_sha256', 'activity_sha256', 'plan_sha256', 'fixture_sha256')}
    return dict(seed=1701, group=1, banks=[1, 9], inputs=common, cases=cases)


if __name__ == '__main__':
    print(json.dumps(inspect(Path(sys.argv[1])), indent=2, allow_nan=False))


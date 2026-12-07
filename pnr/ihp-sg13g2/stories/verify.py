"""Check the four-row mapped inputs and optionally compare a fresh VCS suite."""
import argparse
import hashlib
import json
import re
from pathlib import Path


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1 << 20), b''):
            h.update(block)
    return h.hexdigest()


def require(test, message):
    if not test:
        raise ValueError(message)


def check_map(mapped, views, corners, bits, rtl=None):
    spec = json.loads((mapped / 'inputs.json').read_text())
    require((spec['rows'], spec['bits'], spec['period_ns'], spec['output_load_ff'])
            == (4, bits, 20, 5), 'unexpected mapping configuration')
    rtl = rtl or Path(__file__).resolve().parents[3] / 'rtl_v3'
    memories = ('RM_IHPSG13_1P_8192x32_c4', 'RM_IHPSG13_1P_4096x16_c3_bm_bist')
    required = {'taalas_flash_decode_attention.sv', 'taalas_stories_sram.sv',
                'taalas_stories260k_top.sv'}
    required.update(m + ext for m in memories for ext in ('.v', '.lef'))
    for cell in ('sg13g2_stdcell', *memories):
        fast = 'm40C' if cell == 'sg13g2_stdcell' else 'm55C'
        required.update(cell + suffix + '.lib' for suffix in
                        ('_typ_1p20V_25C', '_slow_1p08V_125C', '_fast_1p32V_' + fast))
    require(required <= spec['inputs'].keys(), 'incomplete map manifest')
    for name, expected in spec['inputs'].items():
        root = rtl if name.endswith('.sv') else (
            corners if '_slow_' in name or '_fast_' in name else views)
        require(digest(root / name) == expected, f'input changed: {name}')
    return {name: digest(mapped / name) for name in
            ('inputs.json', 'boundary.v', 'isolated.v')}


def compare(new, old, bits):
    hw = json.loads((new / 'hardware.json').read_text())
    require(hw == json.loads((old / 'hardware.json').read_text())
            and hw['rows'] == 4 and hw['head_bits'] == bits and hw['macro_models'],
            'simulation configuration mismatch')
    verified = json.loads((new / 'verified.json').read_text())
    baseline = json.loads((old / 'verified.json').read_text())
    for name in ('checkpoint', 'tokenizer', 'corpus', 'image'):
        require(verified[name] == baseline[name], f'changed {name}')
    require(verified['hardware'] == hw and verified['image'] == digest(new / 'image.txt')
            and len(verified['results']) == 4, 'incomplete replay or changed model image')
    results = {}
    for index, (case, count) in enumerate(
            [('smoke', 30), ('greedy', 162), ('long', 512), ('quality', 1536)]):
        name = f'{index+1:02d}_stories_test_{8600+index}'
        here, base = new / name, old / name
        row = json.loads((here / 'metrics.json').read_text())
        require(row == verified['results'][index], f'stale metrics for {case}')
        require(row['case'] == case and row['positions'] == count
                and row['layer_outputs'] == count * 5
                and len(row['requests']) == (5, 2, 1, 32)[index]
                and row['stage_lanes'] == count * 6228
                and row['stage_bits'] == count * 183936
                and row['logit_bits'] == count * 512 * 32
                and row['logits_checked'] == count * 512, f'incomplete {case}')
        log = (here / 'sim.log').read_text()
        require('[NEW_UVM_PASS]' in log, f'UVM {case}')
        for kind in ('ERROR', 'FATAL'):
            counts = re.findall(r'^UVM_' + kind + r'\s*:\s*(\d+)\s*$', log, re.M)
            require(counts == ['0'], f'UVM {case} {kind}: {counts}')
        require(re.findall(r'\[STORIES_SCOREBOARD\] requests=(\d+) positions=(\d+)', log)
                == [(str(len(row['requests'])), str(count))], f'scoreboard {case}')
        trace = digest(here / 'events.txt')
        require(trace == digest(base / 'events.txt'), f'trace differs: {case}')
        results[case] = {k: v for k, v in row.items() if isinstance(v, (int, float))}
        results[case]['events_sha256'] = trace
        if case == 'long':
            req = row['requests'][0]
            require(req['decode_intervals'] == 256, 'incomplete long decode')
            results[case]['mean_gap_cycles'] = req['mean_gap_cycles']
            results[case]['last_gap_cycles'] = req['last_gap_cycles']
    return results


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('mapped', 'views', 'corners'):
        parser.add_argument('--' + key, type=Path, required=True)
    parser.add_argument('--bits', type=int, choices=(8, 10), required=True)
    parser.add_argument('--rtl', type=Path, help='Exact source directory for a historical map')
    parser.add_argument('--new', type=Path)
    parser.add_argument('--old', type=Path)
    args = parser.parse_args()
    result = dict(bits=args.bits, mapped=check_map(
        args.mapped, args.views, args.corners, args.bits, args.rtl))
    if args.new or args.old:
        require(args.new and args.old, 'supply both simulation directories')
        result['cases'] = compare(args.new, args.old, args.bits)
        meta = json.loads((args.new / 'verified.json').read_text())
        result['model_sha256'] = {k: meta[k] for k in ('checkpoint', 'tokenizer', 'corpus', 'image')}
    print(json.dumps(result, indent=2))

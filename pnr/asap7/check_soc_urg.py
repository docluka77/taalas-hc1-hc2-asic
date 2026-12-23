"""Check the ECC-enabled Stories260K macro paths in a VCS URG hierarchy."""
from collections import Counter
import json
from pathlib import Path
import re
import sys

from check_stories_nldm import MASTERS, require


def expected():
    plan = Path(__file__).with_name('stories_macros.tsv')
    plain = {}
    for line in plan.read_text().splitlines():
        if not line or line.startswith('#'):
            continue
        name, master, *_ = line.split('\t')
        require(name not in plain, 'Duplicate ' + name)
        plain[name] = master
    require(Counter(plain.values()) == MASTERS, 'Unexpected 53-macro plan')
    ecc = {k.replace('.gen_kv_raw.', '.gen_kv_ecc.'): v for k, v in plain.items()}
    for group in range(4):
        for depth, size in enumerate(['2048x128', '512x128']):
            name = (f'kv_group[{group}].gen_kv_ecc.cache.depth[{depth}].'
                    f'width_bank[2].ram_{size}.ram')
            require(name not in ecc, 'Unexpected third bank in raw mode')
            ecc[name] = 'fakeram_' + size
    require(len(ecc) == 61, 'Wrong number of expected SRAM instances')
    return ecc


def physical_names():
    names = {'u_stories260k_core.' + k: v for k, v in expected().items()}
    for bank in range(4):
        for lane in range(2):
            for depth in range(2):
                path = (f'gen_mbist_sram_bank[{bank}].byte_lane[{lane}].storage.'
                        f'depth[{depth}].width_bank[0].ram_2048x39.ram')
                names[path] = 'fakeram7_2048x39'
    require(len(names) == 77, 'Unexpected physical inventory')
    return names


def inventory(text, compute_only=False):
    # URG text reports indent each child header two spaces deeper.
    names = expected() if compute_only else physical_names()
    level = -1
    stack = []
    paths = set()
    for line in text.splitlines():
        if line.lstrip().startswith('SCORE '):
            level = (len(line) - len(line.lstrip())) // 2
            continue
        fields = line.split()
        if len(fields) != 6 or not re.fullmatch(r'(?:--|\d+\.\d+)', fields[0]):
            continue
        leaf = fields[-1]
        require(0 <= level <= len(stack), 'Missing hierarchy parent')
        stack[level:] = [leaf]
        if '.ram_' not in leaf or not leaf.endswith('.ram'):
            continue
        require(stack[:2] == ['tb_commercial_soc', 'dut'], 'Unexpected parent ' + str(stack))
        if compute_only:
            require(stack[2] == 'u_stories260k_core', 'Unexpected compute parent')
        path = '.'.join(stack[3 if compute_only else 2:])
        require(path not in paths and path in names, 'Duplicate or unexpected ' + path)
        require(path.endswith('.ram_' + names[path].split('_')[-1] + '.ram'), path)
        paths.add(path)
    require(paths == set(names), 'Missing paths ' + str(sorted(set(names)-paths)))
    return dict(instances=len(paths), masters_by_rtl_path=dict(Counter(names.values())),
                extra_kv_width_banks=8, missing=0, extra=0, duplicates=0,
                compute_instances=61, mbist_instances=0 if compute_only else 16,
                scope='VCS hierarchy, before synthesis')


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument('hierarchy', type=Path)
    parser.add_argument('--compute-only', action='store_true',
                        help='Read the earlier 61-instance hierarchy with behavioral MBIST')
    args = parser.parse_args()
    print(json.dumps(inventory(args.hierarchy.read_text(), args.compute_only), indent=2))

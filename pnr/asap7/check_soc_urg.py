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


def inventory(text):
    # URG text reports indent each child header two spaces deeper.
    names = expected()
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
        require(stack[:3] == ['tb_commercial_soc', 'dut', 'u_stories260k_core'],
                'Unexpected parent ' + str(stack))
        path = '.'.join(stack[3:])
        require(path not in paths and path in names, 'Duplicate or unexpected ' + path)
        require(path.endswith('.ram_' + names[path].split('_')[-1] + '.ram'), path)
        paths.add(path)
    require(paths == set(names), 'Missing paths ' + str(sorted(set(names)-paths)))
    return dict(instances=len(paths), masters_by_rtl_path=dict(Counter(names.values())),
                extra_kv_width_banks=8, missing=0, extra=0, duplicates=0,
                scope='RTL compute SRAM paths only. Excludes behavioral MBIST banks.')


if __name__ == '__main__':
    print(json.dumps(inventory(Path(sys.argv[1]).read_text()), indent=2))

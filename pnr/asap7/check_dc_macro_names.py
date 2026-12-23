"""Cross-check DC SRAM paths and actual pin counts against the floorplan."""
from collections import Counter
import json
from pathlib import Path
import re
import sys
from check_stories_nldm import MASTERS, require


def inventory(plan, report):
    expected = {}
    for line in plan.read_text().splitlines():
        if line.startswith('#'):
            continue
        name, master, *_ = line.split('\t')
        require(name not in expected, 'Duplicate plan name ' + name)
        expected[name] = master
    require(Counter(expected.values()) == MASTERS, 'Plan inventory')
    observed = {}
    n_in = n_out = 0
    for line in report.read_text().splitlines():
        master, raw, ni, no = line.split('\t')
        name = canonical(raw)
        require(name not in observed, 'Duplicate physical instance ' + raw)
        require(expected.get(name) == master, 'Unexpected master or path ' + raw)
        depth, width = map(int, master.split('_')[-1].split('x'))
        require(int(ni) == width + depth.bit_length() - 1 + 3 and int(no) == width, 'Bad pins ' + raw)
        observed[name] = master
        n_in += int(ni)
        n_out += int(no)
    require(expected == observed, 'Missing macro instances')
    return dict(instances=len(observed), masters=dict(Counter(observed.values())),
                input_pins_including_clocks=n_in, output_pins=n_out, total_pins=n_in+n_out,
                missing=0, extra=0, duplicates=0, pin_mismatches=0)


def canonical(raw):
    return raw.replace('/', '.')


if __name__ == '__main__':
    plan = Path(__file__).with_name('stories_macros.tsv')
    print(json.dumps(inventory(plan, Path(sys.argv[1])), indent=2))

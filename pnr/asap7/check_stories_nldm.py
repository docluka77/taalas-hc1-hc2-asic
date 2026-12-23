"""Validate the public ORFS ASAP7 NLDM inputs before a DC/ICC2 import."""
from collections import Counter
import gzip
import json
from pathlib import Path
import re
import sys

MASTERS = {'fakeram_2048x128': 17, 'fakeram_512x128': 8, 'fakeram7_2048x39': 20, 'fakeram7_256x32': 8}
RELEASE = {'INVBUF': 220122, 'SIMPLE': 211120, 'SEQ': 220123, 'AO': 211120, 'OA': 211120}


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def lookup(directories, name):
    paths = [d / (name + ext) for d in directories for ext in ('', '.gz') if (d / (name + ext)).is_file()]
    require(len(paths) == 1, 'Missing or ambiguous view ' + name)
    p = paths[0]
    return gzip.open(p, 'rt') if p.suffix == '.gz' else p.open()


def attr(data, name):
    m = re.search(r'\b' + name + r'\s*:\s*"?([^";\s]+)', data)
    require(m, 'Missing attribute ' + name)
    return m[1]


def ram_view(master, count, data):
    require(re.search(r'\bcell\s*\(\s*' + master + r'\s*\)', data), master)
    require(float(attr(data, 'nom_voltage')) == 0.7 and float(attr(data, 'nom_temperature')) == 25
            and attr(data, 'time_unit') == '1ns', 'Unexpected nominal SRAM view')
    depth, w = map(int, master.split('_')[-1].split('x'))
    a = depth.bit_length() - 1
    for key, n in [('DATA', w), ('ADDRESS', a)]:
        part = re.search(r'\btype\s*\(\s*' + master + '_' + key + r'\s*\)\s*\{([^}]+)\}', data)
        require(part and [int(attr(part[1], x)) for x in ('bit_width', 'bit_from', 'bit_to')]
                == [n, n - 1, 0], 'Bad bus bounds in ' + master)
    arcs = {}
    for pin in ('rd_out', 'addr_in', 'wd_in', 'we_in', 'ce_in', 'clk'):
        parts = re.split(r'\b(?:bus|pin)\s*\(\s*' + pin + r'\s*\)', data)
        require(len(parts) == 2, 'Missing or repeated ' + pin)
        desc = re.split(r'\b(?:bus|pin)\s*\(', parts[1])[0]
        require(attr(desc, 'direction') == ('output' if pin == 'rd_out' else 'input'), pin)
        if pin in ('rd_out', 'wd_in', 'addr_in'):
            expected = master + ('_ADDRESS' if pin == 'addr_in' else '_DATA')
            require(attr(desc, 'bus_type') == expected, 'Bus type mismatch ' + pin)
        kinds = re.findall(r'\btiming_type\s*:\s*(\w+)', desc)
        if pin != 'clk':
            expected = ['rising_edge'] if pin == 'rd_out' else ['setup_rising', 'hold_rising']
            require(set(expected).issubset(kinds), 'Missing SRAM timing group ' + pin)
            related = re.findall(r'\brelated_pin\s*:\s*"?(\w+)', desc)
            require(len(related) >= len(expected) and set(related) == {'clk'}, 'Bad related clock ' + pin)
        arcs[pin] = kinds
    return dict(count=count, width=w, addr_bits=a, timing=arcs)


def audit(directories, plan):
    names_by_corner, views = {}, {}
    for c in ('SS', 'TT', 'FF'):
        cells = []
        for g, release in RELEASE.items():
            if g == 'SIMPLE' and c == 'FF':
                release = 250407
            name = f'asap7sc7p5t_{g}_RVT_{c}_nldm_{release}.lib'
            with lookup(directories, name) as f:
                intro = f.read(4096)
                f.seek(0)
                names = [s.split('(', 1)[1].split(')')[0].strip(' "\t')
                         for s in f if s.lstrip().startswith(('cell (', 'cell('))]
            require(names and all(n.endswith('_ASAP7_75t_R') for n in names), name)
            cells.extend(names)
            group = re.search(r'^\s*library\s*\(\s*"?(\w+)"?\s*\)', intro, re.M)
            expected = name[:-4].replace('_220122', '_211120') if g == 'INVBUF' else name[:-4]
            require(group and group[1] == expected, 'Unexpected library group ' + name)
            views[name] = dict(library=group[1], cells=len(names), time_unit=attr(intro, 'time_unit'),
                               voltage=float(attr(intro, 'nom_voltage')), temp_C=float(attr(intro, 'nom_temperature')))
            require(views[name]['time_unit'] == '1ps', 'Expected ps in ' + name)
            pvt = {'SS': (0.63, 100), 'TT': (0.70, 25), 'FF': (0.77, 0)}
            require((views[name]['voltage'], views[name]['temp_C']) == pvt[c], 'Unexpected corner ' + name)
        require(len(cells) == len(set(cells)) == 202 and 'DFFASRHQNx1_ASAP7_75t_R' in cells
                and 'BUFx2_ASAP7_75t_R' in cells, 'RVT inventory ' + c)
        names_by_corner[c] = set(cells)
    common = set.intersection(*names_by_corner.values())
    require(len(common) == 202, 'Cell mismatch across corners')
    counts, instances = Counter(), set()
    for row in plan.read_text().splitlines():
        if row.startswith('#'):
            continue
        inst, master, *_ = row.split('\t')
        require(inst not in instances, 'Duplicate ' + inst)
        instances.add(inst)
        counts[master] += 1
    require(counts == MASTERS, 'Unexpected RAM inventory')
    macros = {}
    for name, num in counts.items():
        with lookup(directories, name + '.lib') as f:
            macros[name] = ram_view(name, num, f.read())
    inputs = sum((m['width'] + m['addr_bits'] + 2) * m['count'] for m in macros.values())
    outputs = sum(m['width'] * m['count'] for m in macros.values())
    require(inputs == 4885 and outputs == 4236, 'RAM pin inventory')
    return dict(standard_cells={k: len(v) for k, v in names_by_corner.items()}, common_cells=len(common),
                views=views, macros=macros, macro_instances=len(instances), data_control_inputs=inputs,
                output_bits=outputs, clock_pins=len(instances), total_macro_pins=inputs + outputs + len(instances))


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit('Specify one or more NLDM directories')
    result = audit([Path(d) for d in sys.argv[1:]], Path(__file__).with_name('stories_macros.tsv'))
    print(json.dumps(result, indent=2, allow_nan=False))

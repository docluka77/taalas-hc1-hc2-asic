"""Generate an inward-facing 77-macro plan and an explicit nonfunctional STA fixture."""
import argparse
from collections import Counter
from pathlib import Path
import hashlib
import json
import re

from check_macro_plan import CORE, GRID, HALO, check, measure, nm, read_lef
from check_soc_urg import inventory, physical_names

FLOW = Path(__file__).resolve().parent
DIE = 1080000
COUNTS = {'fakeram_2048x128': 21, 'fakeram_512x128': 12,
          'fakeram7_2048x39': 36, 'fakeram7_256x32': 8}


def layout(cells):
    # Group the two 128-bit depths of each ECC slice on the same x axis.
    # The top row interleaves the eight INT10 high planes and nine wide RAMs.
    groups = {}
    names = physical_names()
    check(Counter(names.values()) == COUNTS, 'Inventory drift')
    for key in names:
        short = key.removeprefix('u_stories260k_core.')
        root = short.split('[')[0].split('.')[0]
        groups.setdefault(root, []).append(key)
    rows = []

    def place(name, x, y):
        master = names[name]
        width = cells[master][0]
        side = 'MY' if 2*x+width < DIE else 'R0'
        rows.append((name, master, x, y, side))

    def numbers(key):
        return tuple(map(int, re.findall(r'\[(\d+)\]', key)))

    for name in groups['kv_group']:
        group, depth, lane = numbers(name)
        place(name, 25380 + (group*3+lane)*87480, [28080, 216000][depth])
    wide = sorted((k for k in groups['rows'] if '.weights.' in k), key=numbers)
    wide.insert(4, groups['phases'][0])
    for col, name in enumerate(wide):
        place(name, 34560 + 118800*col, 885600)
    high = sorted((k for k in groups['rows'] if '.high_planes.' in k), key=numbers)
    for col, name in enumerate(high):
        place(name, 123120 + 118800*col, 885600)
    # Keep all four MBIST banks contiguous on the left. The remaining
    # two sites on that side hold scales. The opposite side holds the ROMs.
    west = sorted(groups['gen_mbist_sram_bank'], key=numbers) + sorted(groups['scales'])
    east = sorted(groups['embeddings'], key=numbers) + groups['gamma'] + groups['sigmoid']
    check(len(west) == len(east) == 18, 'Side allocation')
    for side, items in enumerate((west, east)):
        for slot, name in enumerate(items):
            row, col = divmod(slot, 6)
            if row % 2:
                col = 5-col
            x = 27000 + col*48600 if not side else 1031400 - col*48600
            place(name, x, 280800 + 194400*row)
    check(len(rows) == len(names) and dict((r[0], r[1]) for r in rows) == names, 'Placement drift')
    return rows


def geometry(rows, cells, offset, pitch):
    check(len(rows) == 77 and {row[0]: row[1] for row in rows} == physical_names(),
          'Missing, duplicate or wrong macro')
    result = measure(rows, cells, offset, pitch)
    check(result['off_track_centers'] == 0, 'Off-track M4 signal')
    check(result['m4_signal_pins'] == 12798, 'Pin total')
    area = sum(cells[m][0]*cells[m][1] for _, m, *_ in rows)
    return dict(**result, masters=COUNTS, supply_pins=154, die_nm=DIE, core_nm=CORE,
                placement_grid_nm=GRID, halo_nm=HALO, m4_offset_nm=offset,
                m4_pitch_nm=pitch, macro_area_um2=area/1e6,
                macro_fraction_of_core=round(area/(CORE[1]-CORE[0])**2, 6))


def ports(rtl):
    header = rtl.split(') (', 1)[1].split(');', 1)[0]
    items = []
    for line in header.splitlines():
        if not re.match(r'\s*(input|output)\b', line):
            continue
        port = re.fullmatch(r'\s*(input|output)\s+logic\s+(\[[\w:-]+\])?\s*(\w+),?\s*', line)
        check(port, 'Port parse error ' + line)
        direction, bus, name = port.groups()
        bus = (bus or '').replace('MBIST_ADDR_W-1', '11')
        items.append((direction, bus, name))
    count = Counter()
    for direction, bus, _ in items:
        count[direction] += int(bus[1:].split(':')[0])+1 if bus else 1
    check(count == {'input': 262, 'output': 45}, str(count))
    return items


def fixture(rtl, rows):
    # Never write a mapped netlist or route checkpoint from this harness.
    pins = ports(rtl)
    v = ['module soc_geometry(' + ', '.join(x[2] for x in pins) + ');']
    for direction, bus, name in pins:
        v.append(f'  {direction} {bus} {name};')
    clocks = dict(HOST=('host_clk_i', 'host_rst_n_i', 's_axi_awvalid_i'),
                  CORE=('core_clk_i', 'core_rst_n_i', 'mbist_fault_inj_en_i'),
                  TCK=('jtag_tck_i', 'jtag_trst_n_i', 'jtag_tdi_i'))

    def flop(name, domain, data, clk=None):
        ck, reset, _ = clocks[domain]
        v.append(f'  wire q_{name};')
        v.append(f"  DFFASRHQNx1_ASAP7_75t_R {name} (.CLK({clk or ck}), .RESETN({reset}), "
                 f".SETN(1'b1), .D({data}), .QN(q_{name}));")

    for domain, (_, _, data) in clocks.items():
        flop('src_'+domain, domain, data)
    for launch in clocks:
        for capture in clocks:
            flop('dst_'+launch+'_'+capture, capture, 'q_src_'+launch)
    v += ['  wire gated;',
          '  ICGx2_ASAP7_75t_R gate (.CLK(core_clk_i), .ENA(q_src_CORE), .SE(dft_scan_en_i), .GCLK(gated));']
    flop('dst_gated', 'CORE', 'q_src_CORE', 'gated')
    for path, master, *_ in rows:
        clock = 'core_clk_i' if path.startswith('gen_mbist') else 'gated'
        v.append(f'  {master} \\{path} (.clk({clock}));')
    return '\n'.join(v+['endmodule', ''])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('platform', type=Path)
    ap.add_argument('hierarchy', type=Path)
    ap.add_argument('out', type=Path)
    args = ap.parse_args()
    info = inventory(args.hierarchy.read_text())
    hashes = {}

    def src(rel):
        p = args.platform / rel
        hashes[rel] = hashlib.sha256(p.read_bytes()).hexdigest()
        return p.read_text()

    track, = re.findall(r'(?m)^make_tracks M4 .*$', src('openRoad/make_tracks.tcl'))
    offset, pitch = [nm(re.search(flag + r' (\S+)', track)[1]) for flag in ('-y_offset', '-y_pitch')]
    tech = src('lef/asap7_tech_1x_201209.lef')
    check(re.search(r'(?m)^LAYER M4\s+TYPE ROUTING ;\s+DIRECTION HORIZONTAL ;', tech), 'M4')
    check('DATABASE MICRONS 1000 ;' in tech, 'DBU')
    cells = {m: read_lef(src('lef/' + m + '.lef'), m) for m in COUNTS}
    rows = layout(cells)
    report = geometry(rows, cells, offset, pitch)
    rtl = (FLOW.parents[1] / 'rtl_v3/taalas_stories260k_soc_top.sv').read_text()
    design = fixture(rtl, rows)
    args.out.mkdir()
    with (args.out / 'soc_macros.tsv').open('x') as stream:
        for row in rows:
            print(*row, sep='\t', file=stream)
    (args.out / 'soc_geometry.v').write_text(design)
    report.update(hierarchy=info, sha256=hashes, scope='geometry and port inventory only')
    (args.out / 'geometry.json').write_text(json.dumps(report, indent=2) + '\n')
    print('SOC_PLAN_PASS', info['instances'], report['m4_signal_pins'])


if __name__ == '__main__':
    main()

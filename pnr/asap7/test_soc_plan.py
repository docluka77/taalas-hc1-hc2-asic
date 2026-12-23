"""Negative controls against the actual URG report, pinned LEFs and planned coordinates."""
import argparse
import re
from pathlib import Path
from soc_plan import COUNTS, check, geometry, inventory, layout, nm, ports, read_lef, FLOW


def reject(fn, *args):
    try:
        fn(*args)
    except ValueError:
        return
    raise AssertionError(f'{fn.__name__} accepted an invalid input')


def verify(platform, hierarchy):
    cells = {m: read_lef((platform/'lef'/f'{m}.lef').read_text(), m) for m in COUNTS}
    tracks = (platform/'openRoad/make_tracks.tcl').read_text()
    line, = re.findall(r'(?m)^make_tracks M4 .*$', tracks)
    offset, pitch = [nm(re.search(k + r' (\S+)', line)[1]) for k in ('-y_offset', '-y_pitch')]
    rows = layout(cells)
    geometry(rows, cells, offset, pitch)
    name, master, x, y, side = rows[0]
    for bad in [
        rows[:-1],
        [rows[1]] + rows[1:],
        [(name, 'fakeram_512x128', x, y, side)] + rows[1:],
        [(name, master, x, y+540, side)] + rows[1:],
        [(name, master, 0, y, side)] + rows[1:],
        [(name, master, x, y, 'R0')] + rows[1:],
        [(name, master, x+1, y, side)] + rows[1:],
        [(name, master, *rows[1][2:])] + rows[1:],
    ]:
        reject(geometry, bad, cells, offset, pitch)
    report = hierarchy.read_text()
    inventory(report)
    for target, other in [('gen_mbist_sram_bank[0].byte_lane[0]', 'gen_mbist_sram_bank[0].byte_lane[1]'),
                          ('kv_group[0].gen_kv_ecc', 'kv_group[3].gen_kv_ecc'),
                          ('ram_2048x39.ram', 'ram_2048x128.ram'),
                          ('width_bank[2].ram_512x128.ram', 'missing')]:
        check(target in report, target)
        reject(inventory, report.replace(target, other, 1))
    rtl = (FLOW.parents[1]/'rtl_v3/taalas_stories260k_soc_top.sv').read_text()
    ports(rtl)
    reject(ports, rtl.replace('[127:0] s_axis_dma_tdata_i', '[126:0] s_axis_dma_tdata_i', 1))
    print('SOC_NEGATIVE_PASS geometry=8 hierarchy=4 ports=1')


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('platform', type=Path)
    ap.add_argument('hierarchy', type=Path)
    args = ap.parse_args()
    verify(args.platform, args.hierarchy)

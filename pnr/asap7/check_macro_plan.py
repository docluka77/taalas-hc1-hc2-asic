#!/usr/bin/env python3
"""Check the Stories260K SRAM floorplan in integer nm against the pinned ASAP7 LEFs."""
import argparse
import hashlib
import itertools
import json
from decimal import Decimal
from pathlib import Path
import re

COUNTS = {"fakeram_2048x128": 17, "fakeram7_2048x39": 20,
          "fakeram_512x128": 8, "fakeram7_256x32": 8}
TOP = "taalas_stories260k_top"
CORE = (10800, 1069200)
HALO = 2160
GRID = 540


def check(condition, message):
    if not condition:
        raise ValueError(message)


def nm(x):
    d = Decimal(x) * 1000
    check(d == int(d), f"Sub-nm coordinate {x}")
    return int(d)


def names_from_elaboration(path):
    instances = {}
    for master, count in COUNTS.items():
        lines = (path / (master + ".names")).read_text().splitlines()
        check(len(lines) == count, f"Unexpected count for {master}")
        for line in lines:
            top, sep, name = line.partition("/")
            check(top == TOP and sep and name not in instances, f"Bad instance {line}")
            instances[name] = master
    return instances


def read_lef(text, master):
    # Deliberately narrow parser. Reject any new signal-pin representation.
    block = text.split("\nMACRO " + master + "\n")[1].split("\nEND " + master)[0]
    check("SYMMETRY X Y R90" in block and "ORIGIN " not in block, master)
    w, h = map(nm, re.search(r"\bSIZE (\S+) BY (\S+) ;", block).groups())
    signals = {}
    supply = {}
    for pin in re.split(r"(?m)^\s*PIN ", block)[1:]:
        name = pin.split()[0]
        body = pin.split("\n  END " + name)[0]
        use = re.search(r"USE (\w+) ;", body)[1]
        layers = re.findall(r"LAYER (\w+) ;", body)
        rects = re.findall(r"RECT ([\d. ]+) ;", body)
        check(rects and set(layers) == {"M4"}, f"{master}/{name} on unexpected layer")
        if use in ("POWER", "GROUND"):
            supply[name] = use
            continue
        check(use == "SIGNAL" and name not in signals and len(rects) == 1, name)
        xl, yl, xh, yh = map(nm, rects[0].split())
        check(xl == 0 < xh <= w and 0 <= yl < yh <= h and not (yl+yh) % 2, name)
        signals[name] = (yl+yh)//2
    check(supply == {"VDD": "POWER", "VSS": "GROUND"}, master)
    depth, width = map(int, master.split("_")[1].split("x"))
    expected = {"clk", "we_in", "ce_in"}
    for bus, size in (("rd_out", width), ("wd_in", width), ("addr_in", (depth-1).bit_length())):
        expected.update(f"{bus}[{bit}]" for bit in range(size))
    check(expected == set(signals), f"{master} unexpected pins: {expected ^ set(signals)}")
    return w, h, signals


def measure(rows, cells, offset, pitch):
    boxes, bad = [], {}
    count = 0
    for name, master, x, y, orientation in rows:
        w, h, pins = cells[master]
        check(x % GRID == y % GRID == 0 and orientation in ("R0", "MY"), name)
        check((orientation == "MY") == (2*x+w < sum(CORE)), f"Outward pins {name}")
        boxes.append((x, y, x+w, y+h))
        count += len(pins)
        misses = sum((y+py-offset) % pitch != 0 for py in pins.values())
        if misses:
            bad[name] = misses
    edge = min(min(x-CORE[0], y-CORE[0], CORE[1]-r, CORE[1]-t) for x, y, r, t in boxes)
    # For axis-aligned rectangular halos, separation on either axis suffices.
    gap = min(max(a[0]-b[2], b[0]-a[2], a[1]-b[3], b[1]-a[3])
              for a, b in itertools.combinations(boxes, 2))
    check(edge >= HALO and gap >= 2*HALO, "Halo overlap or core escape")
    return dict(macros=len(rows), m4_signal_pins=count, off_track_macros=len(bad),
                off_track_centers=sum(bad.values()), min_core_margin_nm=edge,
                min_pair_separation_linf_nm=gap, min_halo_gap_linf_nm=gap-2*HALO)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("platform", type=Path)
    ap.add_argument("elaboration", type=Path)
    ap.add_argument("output", type=Path)
    ap.add_argument("--layout", type=Path, default=Path(__file__).with_name("stories_macros.tsv"))
    args = ap.parse_args()
    hashes = {}

    def src(rel):
        text = (args.platform / rel).read_text()
        hashes[rel] = hashlib.sha256(text.encode()).hexdigest()
        return text

    track, = re.findall(r"(?m)^make_tracks M4 .*$", src("openRoad/make_tracks.tcl"))
    offset, pitch = [nm(re.search(flag + r" (\S+)", track)[1]) for flag in ("-y_offset", "-y_pitch")]
    tech = src("lef/asap7_tech_1x_201209.lef")
    check(re.search(r"(?m)^LAYER M4\s+TYPE ROUTING ;\s+DIRECTION HORIZONTAL ;", tech), "M4")
    check("DATABASE MICRONS 1000 ;" in tech, "Unexpected DBU")
    cells = {m: read_lef(src(f"lef/{m}.lef"), m) for m in COUNTS}
    inst = names_from_elaboration(args.elaboration)
    before, after = [], []
    for line in args.layout.read_text().splitlines():
        if line.startswith("#"):
            continue
        name, master, x, y0, y1, orient = line.split()
        check(inst.pop(name, None) == master, f"Unknown, duplicate or wrong master: {name}")
        before.append((name, master, int(x), int(y0), orient))
        after.append((name, master, int(x), int(y1), orient))
    check(not inst, f"Missing RAMs {inst}")
    original = measure(before, cells, offset, pitch)
    aligned = measure(after, cells, offset, pitch)
    check(aligned["off_track_centers"] == 0, f"Signal centers off M4 tracks: {aligned}")
    for key in ("min_core_margin_nm", "min_pair_separation_linf_nm"):
        check(aligned[key] >= original[key], f"Reduced clearance: {key}")
    report = dict(scope="macro_geometry_only", sha256_lf=hashes, m4_pitch_nm=pitch,
                  m4_offset_nm=offset, placement_grid_nm=GRID, halo_nm=HALO,
                  masters=COUNTS, original=original, aligned=aligned)
    args.output.mkdir()
    with (args.output / "plan.tsv").open("x") as f:
        for row in after:
            print(*row, sep="\t", file=f)
    (args.output / "geometry.json").write_text(json.dumps(report, indent=2)+"\n")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()

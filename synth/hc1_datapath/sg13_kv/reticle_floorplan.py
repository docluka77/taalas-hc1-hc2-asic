"""Plan rectangular SRAM-only aggregates using measured macro LEF geometries."""

import argparse
from collections import Counter
from dataclasses import dataclass
from decimal import ROUND_CEILING, Decimal
import hashlib
import json
import math
from pathlib import Path
import re


DBU_PER_UM = 1000
DBU_PER_MM = DBU_PER_UM * 1000
DBU2_PER_MM2 = DBU_PER_MM**2


def as_dbu(value):
    scaled = Decimal(value) * DBU_PER_UM
    if scaled != scaled.to_integral_value():
        raise ValueError(f"{value} um is not on the 1 nm DEF grid")
    return int(scaled)


def ceil_div(numerator, denominator):
    return (numerator + denominator - 1) // denominator


@dataclass(frozen=True)
class Macro:
    name: str
    width_dbu: int
    height_dbu: int
    bits: int
    depth: int
    row_pack: int
    sha256: str

    @property
    def logical_depth(self):
        return self.depth * self.row_pack

    @property
    def logical_bits(self):
        return self.bits // self.row_pack

    @property
    def area(self):
        return self.width_dbu * self.height_dbu


def read_macro(path, row_pack):
    content = path.read_bytes()
    text = content.decode("utf-8")
    names = re.findall(r"^\s*MACRO\s+(\S+)", text, re.MULTILINE)
    sizes = re.findall(r"^\s*SIZE\s+(\S+)\s+BY\s+(\S+)\s*;", text, re.MULTILINE)
    if len(names) != 1 or len(sizes) != 1 or not re.search(r"\bCLASS\s+BLOCK\b", text):
        raise ValueError(f"Expected one hard macro in {path}")
    origin = re.search(r"^\s*ORIGIN\s+(\S+)\s+(\S+)\s*;", text, re.MULTILINE)
    if origin and any(Decimal(coordinate) != 0 for coordinate in origin.groups()):
        raise ValueError(f"Nonzero macro origin in {path}")
    organization = re.search(r"(?<!\d)(\d+)x(\d+)(?!\d)", names[0], re.IGNORECASE)
    if not organization:
        raise ValueError(f"Expected depth and width in macro name {names[0]}")
    depth, bits = map(int, organization.groups())
    w, h = map(as_dbu, sizes[0])
    if min(w, h, bits, depth) < 1 or bits % row_pack:
        raise ValueError(f"Invalid macro dimensions or row packing for {names[0]}")
    return Macro(names[0], w, h, bits, depth, row_pack, hashlib.sha256(content).hexdigest())


@dataclass(frozen=True)
class Grid:
    columns: int
    pitch_x: int
    pitch_y: int
    width: int
    height: int

    def origin(self, index):
        return (index % self.columns) * self.pitch_x, (index // self.columns) * self.pitch_y


def grid(n, columns, w, h, channel):
    rows = ceil_div(n, columns)
    return Grid(columns, w + channel, h + channel,
                columns * w + (columns - 1) * channel,
                rows * h + (rows - 1) * channel)


def shelf(items, columns, channel):
    """Place a short strip of macros using the actual size of each shelf."""
    slots = []
    y = 0
    width = 0
    for offset in range(0, len(items), columns):
        row = items[offset:offset + columns]
        x = 0
        for name, macro in row:
            slots.append((name, macro, x, y))
            x += macro.width_dbu + channel
        width = max(width, x - channel)
        y += max(macro.height_dbu for _, macro in row) + channel
    return slots, width, y - channel


def choose_layout(items, segments, layers, die, channels, reserve):
    macro_gap, bank_gap, tile_gap, edge = channels
    best = None
    for macro_columns in range(1, len(items) + 1):
        slots, gw, gh = shelf(items, macro_columns, macro_gap)
        for group_columns in range(1, segments + 1):
            groups = grid(segments, group_columns, gw, gh, macro_gap)
            for vertical_banks in (False, True):
                bank_x = 0 if vertical_banks else groups.width + bank_gap
                bank_y = groups.height + bank_gap if vertical_banks else 0
                tile_h = groups.height + bank_y
                tile_w = groups.width + bank_x
                if reserve:
                    tile_w += bank_gap + ceil_div(reserve, tile_h)
                for tile_columns in range(1, layers + 1):
                    tiles = grid(layers, tile_columns, tile_w, tile_h, tile_gap)
                    width, height = tiles.width + 2 * edge, tiles.height + 2 * edge
                    score = max(width * die[1], height * die[0]), width * height
                    if best is None or score < best[0]:
                        best = (score, slots, groups, bank_x, bank_y, tiles, width, height)
    _, slots, groups, bank_x, bank_y, tiles, width, height = best
    return slots, groups, bank_x, bank_y, tiles, width, height


def make_items(data, ecc, segmentsize):
    items = []
    for label, macros in (("data", data), ("ecc", ecc)):
        for lane, macro in enumerate(macros):
            for segment in range(segmentsize // macro.logical_depth):
                name = f"{label}_w{lane}_r{segment * macro.logical_depth}"
                items.append((name, macro))
    return items


def place_layout(layout, rows, quantum, segments, layers, edge):
    slots, groups, bank_x, bank_y, tiles, _, _ = layout
    for layer in range(layers):
        tx, ty = tiles.origin(layer)
        for label, bx, by in (("key", 0, 0), ("value", bank_x, bank_y)):
            for segment in range(segments):
                gx, gy = groups.origin(segment)
                for name, macro, x, y in slots:
                    start_row = segment * quantum + int(name.rsplit("_r", 1)[1])
                    if start_row >= rows:
                        continue
                    inst = f"layer{layer:02d}_{label}_{name.rsplit('_r', 1)[0]}_r{start_row}"
                    yield inst, macro, edge + tx + bx + gx + x, edge + ty + by + gy + y


def check_rectangles(rectangles, width, height):
    active = []
    for inst, macro, x, y in sorted(rectangles, key=lambda row: row[2]):
        right = x + macro.width_dbu
        top = y + macro.height_dbu
        if x < 0 or y < 0 or right > width or top > height:
            raise ValueError(f"Macro outside the die: {inst}")
        active = [rect for rect in active if rect[0] > x]
        for _, other_bottom, other_top, other in active:
            if y < other_top and other_bottom < top:
                raise ValueError(f"Overlapping macros: {inst} and {other}")
        active.append((right, y, top, inst))


def write_def(path, design, placements, width, height):
    with path.open("w", encoding="utf-8") as stream:
        stream.write(
            f'VERSION 5.8 ;\nDIVIDERCHAR "/" ;\nBUSBITCHARS "[]" ;\n'
            f"DESIGN {design} ;\nUNITS DISTANCE MICRONS {DBU_PER_UM} ;\n"
            f"DIEAREA ( 0 0 ) ( {width} {height} ) ;\n"
            f"COMPONENTS {len(placements)} ;\n"
        )
        for inst, macro, x, y in placements:
            stream.write(f"- {inst} {macro.name} + FIXED ( {x} {y} ) N ;\n")
        stream.write("END COMPONENTS\nNETS 0 ;\nEND NETS\nEND DESIGN\n")


def per_bank_counts(macros, rows):
    counts = Counter()
    for macro in macros:
        counts[macro.name] += ceil_div(rows, macro.logical_depth)
    return counts


def run(args):
    if min(args.users, args.positions, args.layers, args.ecc_row_pack) < 1:
        raise ValueError("Users, positions, layers and ECC row packing must be positive")
    partitions = args.partitions
    if partitions is None:
        partitions = [size for size in (4, 8, 16) if size <= args.layers]
    if any(partition < 1 or partition > args.layers for partition in partitions):
        raise ValueError("Partition size must be within the modeled layer count")
    if args.reserve_per_layer_mm2 < 0:
        raise ValueError("Layer reserve must be nonnegative")

    data = [read_macro(path, 1) for path in args.data_lef]
    ecc = [read_macro(path, args.ecc_row_pack) for path in args.ecc_lef]
    macros = {m.name: m for m in data + ecc}
    for macro in data + ecc:
        if macros[macro.name] != macro:
            raise ValueError(f"Inconsistent definitions of {macro.name}")
    if sum(m.logical_bits for m in data) != 64 or sum(m.logical_bits for m in ecc) != 8:
        raise ValueError("Data and ECC width slices must supply 64 and 8 logical bits")
    rows = args.users * args.positions
    quantum = 1
    for macro in data + ecc:
        quantum = quantum * macro.logical_depth // math.gcd(quantum, macro.logical_depth)
    groups = ceil_div(rows, quantum)
    items = make_items(data, ecc, quantum)
    channels = tuple(map(as_dbu, (args.macro_channel_um, args.bank_channel_um,
                                  args.tile_channel_um, args.edge_um)))
    if min(channels) < 0:
        raise ValueError("Channels must be nonnegative")
    target = as_dbu(args.die_width_um), as_dbu(args.die_height_um)
    if min(target) < 1:
        raise ValueError("Target die dimensions must be positive")
    reserve = int((args.reserve_per_layer_mm2 * DBU2_PER_MM2).to_integral_value(rounding=ROUND_CEILING))
    per_bank = per_bank_counts(data + ecc, rows)

    args.out.mkdir(parents=True, exist_ok=False)
    sizes = sorted(set(partitions + [args.layers]))
    summary = {
        "model": "SRAM-only hard macro placement; ports and routes are absent",
        "rows_per_bank": rows,
        "banks_per_layer": 2,
        "logical_payload_bits_full": rows * args.layers * 2 * 64,
        "logical_ecc_bits_full": rows * args.layers * 2 * 8,
        "logical_rows_per_group": quantum,
        "groups_per_bank": groups,
        "macro_gap_um": float(args.macro_channel_um),
        "bank_gap_um": float(args.bank_channel_um),
        "tile_gap_um": float(args.tile_channel_um),
        "edge_um": float(args.edge_um),
        "reserve_per_layer_mm2": float(args.reserve_per_layer_mm2),
        "target_die_um": [v / DBU_PER_UM for v in target],
        "target_die_area_mm2": math.prod(target) / DBU2_PER_MM2,
        "macros": {
            name: {
                "depth": macro.depth,
                "word_bits": macro.bits,
                "logical_depth": macro.logical_depth,
                "logical_bits": macro.logical_bits,
                "row_pack": macro.row_pack,
                "size_um": [macro.width_dbu / DBU_PER_UM, macro.height_dbu / DBU_PER_UM],
                "lef_sha256": macro.sha256,
            }
            for name, macro in macros.items()
        },
        "partitions": [],
    }
    for layers in sizes:
        layout = choose_layout(items, groups, layers, target, channels, reserve)
        _, placed_groups, _, _, placed_tiles, width, height = layout
        placements = list(place_layout(layout, rows, quantum, groups, layers, channels[-1]))
        expected = {name: 2 * layers * count for name, count in per_bank.items()}
        measured = Counter(macro.name for _, macro, _, _ in placements)
        if measured != expected:
            raise ValueError(f"Macro inventory mismatch: {measured} vs {expected}")
        check_rectangles(placements, width, height)
        name = f"kv_{layers:02d}layers_sram_only"
        write_def(args.out / f"{name}.def", name, placements, width, height)
        area = sum(macros[name].area * count for name, count in measured.items())
        partition = {
            "def": f"{name}.def",
            "layers": layers,
            "die_count_for_all_layers": ceil_div(args.layers, layers),
            "macro_instances": sum(measured.values()),
            "macro_counts": dict(measured),
            "physical_allocated_bits": sum(macros[name].depth * macros[name].bits * count
                                           for name, count in measured.items()),
            "macro_area_mm2": area / DBU2_PER_MM2,
            "envelope_um": [width / DBU_PER_UM, height / DBU_PER_UM],
            "envelope_area_mm2": width * height / DBU2_PER_MM2,
            "macro_area_within_die_limit": area <= math.prod(target),
            "envelope_fits_die": (width <= target[0] and height <= target[1]),
            "group_grid_columns": placed_groups.columns,
            "tile_grid_columns": placed_tiles.columns,
        }
        summary["partitions"].append(partition)
        print(f"{layers} layers: {sum(measured.values())} macros, "
              f"{partition['macro_area_mm2']:.3f} mm² LEF area, "
              f"{partition['envelope_um'][0]:.3f} × {partition['envelope_um'][1]:.3f} µm envelope")
    (args.out/"floorplans.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--data-lef", type=Path, action="append", required=True, help="one LEF per width slice")
    cli.add_argument("--ecc-lef", type=Path, action="append", required=True, help="one LEF per width slice")
    cli.add_argument("--ecc-row-pack", type=int, default=1,
                     help="logical ECC rows packed into each native macro word")
    cli.add_argument("--out", type=Path, required=True)
    cli.add_argument("--users", type=int, default=64)
    cli.add_argument("--positions", type=int, default=1024)
    cli.add_argument("--layers", type=int, default=32)
    cli.add_argument("--partitions", type=int, nargs="*",
                     help="additional layers per partition (defaults to 4, 8, and 16 within limit)")
    cli.add_argument("--die-width-um", type=Decimal, default=Decimal(26000))
    cli.add_argument("--die-height-um", type=Decimal, default=Decimal(31350))
    cli.add_argument("--reserve-per-layer-mm2", type=Decimal, default=Decimal(0),
                     help="explicit empty logic/ROM strip per layer")
    cli.add_argument("--macro-channel-um", type=Decimal, default=Decimal(25))
    cli.add_argument("--bank-channel-um", type=Decimal, default=Decimal(100))
    cli.add_argument("--tile-channel-um", type=Decimal, default=Decimal(100))
    cli.add_argument("--edge-um", type=Decimal, default=Decimal(100))
    run(cli.parse_args())


if __name__ == "__main__":
    main()

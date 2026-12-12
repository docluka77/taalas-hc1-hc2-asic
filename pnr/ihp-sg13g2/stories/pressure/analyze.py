"""Compare complete DRT tables and rank candidate Metal2 reservations."""
import json
from pathlib import Path
import re
import sys

PITCH = 100800


def tables(text):
    result = []
    for match in re.finditer(r"Number of violations = (\d+)\.\nViol/Layer +([^\n]+)\n", text):
        layers = match[2].split()
        rows = {}
        for line in text[match.end():].splitlines():
            if line.startswith("["):
                break
            # OpenROAD DRT format: 15 columns for label, seven per
            # layer. Seven-digit counts can touch the preceding field.
            if len(line) != 15+7*len(layers):
                raise ValueError("unexpected DRT row width")
            name = line[:15].strip()
            counts = [int(line[i:i+7]) for i in range(15, len(line), 7)]
            if name in rows or min(counts) < 0:
                raise ValueError("invalid DRT table")
            rows[name] = counts
        total = sum(map(sum, rows.values()))
        if total != int(match[1]):
            raise ValueError("incomplete DRT table")
        result.append({"total": total, "Metal2": {k: v[layers.index("Metal2")] for k, v in rows.items()}})
    if not result:
        raise ValueError("no completed DRT tables")
    return result


def rank(rows):
    # Skip clipped edge bins and hard macro interiors. Select disjoint
    # regions with high vertical routing demand and dense via access.
    candidates = []
    for x, y, cells, blocks, m2, m3, vias in rows:
        if max(x, y)+PITCH > 9000000 or blocks or not cells or not vias:
            continue
        candidates.append(dict(box_um=[v/1000 for v in (x, y, x+PITCH, y+PITCH)],
                               cell_fraction=round(cells/PITCH**2, 5), m2_um=m2/1000,
                               m3_um=m3/1000, m2_via_steps=vias))
    selected = []
    for c in sorted(candidates, key=lambda v: v["m2_um"]*v["m2_via_steps"], reverse=True):
        if all(max(abs(c["box_um"][j]-s["box_um"][j]) for j in (0, 1)) > 101 for s in selected):
            selected.append(c)
        if len(selected) == 8:
            break
    return selected


def main(bins, receipt, grt, drt, out):
    summary = json.loads(receipt.read_text())
    with bins.open() as fp:
        cells, macros, nets, length = map(int, next(fp).split())
        rows = [list(map(int, line.split())) for line in fp]
    coords = range(0, 9000000, PITCH)
    if [(r[0], r[1]) for r in rows] != [(x, y) for x in coords for y in coords]:
        raise ValueError("missing or duplicate bin")
    area, hard, m2, m3, vias = [sum(col) for col in list(zip(*rows))[2:]]
    global_route = summary["global_route"]
    if macros != 118 or nets != global_route["routing"]["routed_nets"] or abs(
            (area+hard)/1e12-summary["placement"]["area_mm2"]) > .00001:
        raise ValueError("mismatched checkpoint")
    text = grt.read_text().split("Final congestion report:")[-1]
    delta = {}
    for layer, value in [("Metal2", m2), ("Metal3", m3), ("Total", length)]:
        demand = int(re.search(r"^"+layer+r"\s+\d+\s+(\d+)\s+", text, re.M)[1])
        delta[layer] = round(value/6300-demand, 3)
        if abs(delta[layer]) > demand*.0001:
            raise ValueError("segment/demand discrepancy")
    regions = rank(rows)
    if len(regions) != 8:
        raise ValueError("insufficient regions")
    script = "".join("set_global_routing_region_adjustment {" +
                     " ".join(map(str, c["box_um"])) +
                     "} -layer Metal2 -adjustment 0.10\n" for c in regions)
    (out/"margins.tcl").write_text(script)
    result = {"balance_completed_drt": tables(drt.read_text()), "handshake_grt": {
        "sha256": summary["sha256"]["route_global.odb"], "instances_nonmacro": cells,
        "macros": macros, "area_mm2": (area+hard)/1e12, "routing": global_route["routing"],
        "segment_um": length/1000, "M2_um": m2/1000, "M3_um": m3/1000,
        "m2_via_steps": vias, "segment_minus_demand_gcells": delta, "candidates": regions}}
    (out/"report.json").write_text(json.dumps(result, indent=2)+"\n")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))

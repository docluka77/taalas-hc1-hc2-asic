"""Trace nets named in the last GRT marker report through the final segment export."""
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

from hotspots import parse


def select(lines, wanted):
    routes = {}
    state = 'name'
    for row in lines:
        row = row.strip()
        if state == 'name':
            if not row or row in (b'(', b')'):
                raise ValueError('expected a net name')
            keep = row in wanted
            if keep:
                name = row.decode()
                if name in routes:
                    raise ValueError('duplicate net')
                routes[name] = []
            state = 'open'
        elif state == 'open':
            if row != b'(':
                raise ValueError('expected a segment list')
            state = 'wire'
        elif row == b')':
            state = 'name'
        elif keep:
            x, y, a, u, v, b = row.decode().split()
            routes[name].append((int(x), int(y), a, int(u), int(v), b))
    if state != 'name' or set(wanted) != {k.encode() for k in routes} or not all(routes.values()):
        raise ValueError('incomplete segment export')
    return routes


def trace(marker, segments):
    # Compare the two boundaries of the marker box. A marker does not
    # specify a physical track, nor does it carry final layer information.
    axis, x0, y0, x1, y1 = marker
    if axis == 'Horizontal':
        x0, x1, y0, y1 = y0, y1, x0, x1
    elif axis != 'Vertical':
        raise ValueError('bad axis')
    if x0 >= x1 or y0 >= y1:
        raise ValueError('bad box')
    wires = Counter()
    changes = 0
    offsets = [[], []]
    for x, y, a, u, v, b in segments:
        if axis == 'Horizontal':
            x, y, u, v = y, x, v, u
        if a != b:
            if (x, y) != (u, v):
                raise ValueError('lateral layer change')
            changes += 1
        elif x != u and y != v:
            raise ValueError('diagonal wire')
        else:
            wires[a] += abs(x - u) + abs(y - v)
            if x == u:
                for i, boundary in enumerate((y0, y1)):
                    if min(y, v) <= boundary < max(y, v):
                        offsets[i].append((2*x - x0 - x1, a))
    def nearest(candidates):
        if not candidates:
            return None
        d, layer = min(candidates, key=lambda p: (abs(p[0]), p))
        return dict(offset_nm=d / 2, layer=layer, inside=-1*(x1-x0) <= d < x1-x0)
    return dict(wire_nm=dict(wires), layer_changes=changes,
                low=nearest(offsets[0]), high=nearest(offsets[1]))


def audit(root, cells, receipt):
    reports = sorted(root.glob('congestion-*.rpt'), key=lambda p: int(p.stem.split('-')[-1]))
    if not reports:
        raise ValueError('no marker reports')
    excess = {}
    for report in reports:
        markers = parse(report)
        excess[report.stem.split('-')[-1]] = sum(count for count, _ in markers.values())
    if not markers:
        raise ValueError('empty last marker set')
    wanted = {name.encode() for _, names in markers.values() for name in names}
    digest = hashlib.sha256()
    with (root / 'route.segments').open('rb') as stream:
        def hashed():
            for row in stream:
                digest.update(row)
                yield row
        routes = select(hashed(), wanted)
    if digest.hexdigest() != receipt['branch']['segments_sha256']:
        raise ValueError('route digest mismatch')
    macros = {}
    geometry = hashlib.sha256()
    with cells.open('rb') as stream:
        for row in stream:
            geometry.update(row)
            if row.startswith(b'kv_group') and b'LOCKED' in row:
                n, m, x, y, u, v, _, s = row.decode().split()
                if m.startswith('RM_') and s == 'LOCKED':
                    macros[n] = tuple(map(int, (x, y, u, v)))
    if len(macros) != 64:
        raise ValueError('expected 64 KV banks')
    rows = []
    for marker, (_, names) in sorted(markers.items()):
        axis, x, y, u, v = marker
        def gap(box):
            return max(0, x-box[2], box[0]-u) + max(0, y-box[3], box[1]-v)
        dist, bank = min((gap(box), n) for n, box in macros.items())
        rows.append(dict(axis=axis, box_nm=marker[1:], bank=bank, gap_nm=dist,
                         bank_nm=macros[bank], routes={n: trace(marker, routes[n]) for n in sorted(names)}))
    return dict(segments_sha256=digest.hexdigest(), cells_sha256=geometry.hexdigest(),
                intermediate_overflow=excess, final_overflow=receipt['overflow'], last_markers=rows)


if __name__ == '__main__':
    pd, cells, summary = map(Path, sys.argv[1:])
    print(json.dumps(audit(pd, cells, json.loads(summary.read_text())), indent=2))


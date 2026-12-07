"""Check a single-clock Stories CTS edit against the exact pre-tree pin dump."""
import argparse
from collections import Counter
import json
from pathlib import Path

from graph import library


def rows(path):
    with path.open() as f:
        for line in f:
            tag, name, master, *pins = line.rstrip('\n').split('\t')
            if tag == 'P' and len(pins) == 1:
                yield (tag, name), master, {'port': pins[0]}
            elif tag == 'I' and len(pins) % 2 == 0:
                d = dict(zip(pins[::2], pins[1::2]))
                if 2 * len(d) != len(pins):
                    raise ValueError('duplicate pin on ' + name)
                yield (tag, name), master, d
            else:
                raise ValueError('invalid pin dump row ' + name)


def check(before, after, buffers):
    original = {}
    for key, master, pins in rows(before):
        if key in original:
            raise ValueError('duplicate original ' + str(key))
        original[key] = (master, pins)
    if original.get(('P', 'clk')) != ('INPUT', {'port': 'clk'}):
        raise ValueError('expected input clk')
    count = len(original)
    seen, parent, sinks, loads = set(), {}, [], []
    dummy = []
    kinds = Counter()
    for key, master, pins in rows(after):
        if key in seen:
            raise ValueError('duplicate post-CTS ' + str(key))
        seen.add(key)
        if key not in original:
            output = 'X' if master in buffers else 'Y'
            load_type = master in buffers or master in {
                'sg13g2_inv_' + str(n) for n in (1, 2, 4, 8, 16)}
            if (key[0] == 'I' and key[1].startswith('clkload') and load_type
                    and set(pins) == {'A', output} and pins['A'] and not pins[output]):
                dummy.append(pins['A'])
                continue
            if key[0] != 'I' or master not in buffers or set(pins) != {'A', 'X'}:
                raise ValueError('unexpected added cell ' + str((key, master, pins)))
            a, x = pins['A'], pins['X']
            if not a or not x or x == 'clk' or x in parent:
                raise ValueError('invalid clock driver ' + str(key))
            parent[x] = a
            continue
        old, prev = original.pop(key)
        if master != old or prev.keys() != pins.keys():
            raise ValueError('changed master or pin list ' + str(key))
        for pin, net in prev.items():
            if key[0] == 'I' and net == 'clk':
                if pin not in ('CLK', 'A_CLK'):
                    raise ValueError('unexpected original clock sink ' + pin)
                sinks.append(pins[pin])
                kinds[pin] += 1
            elif pins[pin] != net:
                raise ValueError('changed non-clock connection ' + str((key, pin)))
            elif net:
                loads.append(net)
    if original or not parent or not sinks:
        raise ValueError('incomplete tree or missing original records')
    if any(net in parent for net in loads):
        raise ValueError('clock net overlaps original non-clock wiring')

    def depth(net):
        path = set()
        while net != 'clk':
            if net in path or net not in parent:
                raise ValueError('cycle or floating clock branch ' + net)
            path.add(net)
            net = parent[net]
        return len(path)

    for net in dummy:
        depth(net)
    for net in parent:
        depth(net)
    levels = Counter(depth(net) for net in sinks)
    return dict(original_records=count, added_buffers=len(parent), unused_output_loads=len(dummy),
                original_sinks=dict(kinds), buffer_depth_histogram=dict(sorted(levels.items())),
                unchanged_nonclock_signals=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('before', 'after', 'ss', 'tt', 'ff'):
        p.add_argument(arg, type=Path)
    args = p.parse_args()
    libs = [library(x) for x in (args.ss, args.tt, args.ff)]
    if not libs[0] == libs[1] == libs[2]:
        raise ValueError('inconsistent logical declarations')
    print(json.dumps(check(args.before, args.after,
                           {k for k, v in libs[0].items() if v is None}), indent=2))

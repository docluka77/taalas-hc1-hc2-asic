"""Compare signal connectivity modulo SG13G2 buffer trees and drive strength.

This is a structural check. It does not verify delay, power pins, cell models,
or equivalence of an arbitrary logic rewrite.
"""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re


def library(path, allow_delays=False):
    # Restrict drive substitutions to one named family and matching logical
    # pin/state declarations. Other masters retain their exact names.
    text = path.read_text()
    cells = re.split(r'(?m)^\s*cell\s*\(\s*"?([\w]+)"?\s*\)\s*\{', text)
    aliases = {}
    for name, body in zip(cells[1::2], cells[2::2]):
        family = re.sub(r'_\d+$', '', name)
        fields = re.findall(r'(?m)^\s*((?:pin|ff|latch)\s*\([^)\n]*\)|'
                            r'(?:direction|function|three_state|clocked_on|next_state|'
                            r'clear|preset|enable|data_in)\s*:[^;\n]+)', body)
        if not fields:
            continue  # Physical-only masters keep their exact name.
        sig = [re.sub(r'[\s"]', '', f) for f in fields]
        if family == 'sg13g2_buf' or (allow_delays and family in
                ('sg13g2_dlygate4sd2', 'sg13g2_dlygate4sd3')):
            if sorted(sig) != sorted(['pin(X)', 'direction:output', 'function:A', 'pin(A)', 'direction:input']):
                raise ValueError('unexpected buffer function ' + name)
            aliases[name] = None
        else:
            aliases[name] = family + ':' + sha256(repr(sig).encode()).hexdigest()
    if not aliases or None not in aliases.values():
        raise ValueError('no verified buffers')
    return aliases


def graph(path, aliases):
    parent = {}
    counts = Counter()

    def root(net):
        trail = []
        while net in parent:
            trail.append(net)
            net = parent[net]
        for n in trail:
            parent[n] = net
        return net

    def kind_of(name, master, pins):
        # Keep open-output CTS balancing cells as named terminals. Removing
        # them would hide a load moved to an unrelated signal.
        kind = aliases.get(master, master)
        if kind is None and name.startswith('clkload'):
            ports = dict(zip(pins[::2], pins[1::2]))
            if set(ports) == {'A','X'} and ports['A'] and not ports['X']:
                return master
        return kind

    with path.open() as f:
        for line in f:
            tag, name, master, *pins = line.rstrip('\n').split('\t')
            if tag == 'P':
                counts['ports'] += 1
                continue
            if tag != 'I' or len(pins) % 2:
                raise ValueError('bad instance ' + name)
            if kind_of(name, master, pins) is not None:
                counts['other_cells'] += 1
                continue
            counts['buffers'] += 1
            ports = dict(zip(pins[::2], pins[1::2]))
            if set(ports) != {'A', 'X'} or not all(ports.values()):
                raise ValueError('bad buffer ' + name)
            a, x = root(ports['A']), root(ports['X'])
            if a == x:
                raise ValueError('buffer loop or redundant parallel drivers at ' + name)
            parent[x] = a

    nets = {}
    loose = []
    cells = []
    def attach(net, label):
        token = sha256(label.encode()).digest()
        if not net:
            loose.append(token)
        else:
            nets.setdefault(root(net), []).append(token)

    with path.open() as f:
        for line in f:
            tag, name, master, *pins = line.rstrip('\n').split('\t')
            if tag == 'P':
                attach(pins[0], 'P\t' + name + '\t' + master)
                continue
            kind = kind_of(name, master, pins)
            if kind is None:
                continue
            cells.append(sha256((name + '\t' + kind).encode()).digest())
            for pin, net in zip(pins[::2], pins[1::2]):
                attach(net, 'I\t' + name + '\t' + pin)

    def fingerprint(items):
        return sha256(b''.join(sorted(items))).hexdigest()
    if not counts['ports'] or not counts['other_cells'] or not nets:
        raise ValueError('empty graph')
    signatures = dict(cells=fingerprint(cells), disconnected=fingerprint(loose),
                      nets=fingerprint(bytes.fromhex(fingerprint(p)) for p in nets.values()))
    return dict(counts=dict(counts, nets=len(nets), disconnected=len(loose)), signatures=signatures)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('lib', 'before', 'after'):
        p.add_argument(arg, type=Path)
    p.add_argument('--allow-identity-delays', action='store_true',
                   help='Also contract the two checked identity delay families. Timing can change.')
    p.add_argument('--cross-lib', type=Path, action='append', default=[])
    args = p.parse_args()
    aliases = library(args.lib, args.allow_identity_delays)
    for other in args.cross_lib:
        if library(other, args.allow_identity_delays) != aliases:
            raise SystemExit(f'logical declarations differ in {other}')
    before, after = [graph(x, aliases) for x in (args.before, args.after)]
    same = before['signatures'] == after['signatures']
    print(json.dumps(dict(before=before, after=after, match=same,
                          identity_delays_contracted=args.allow_identity_delays), indent=2))
    if not same:
        raise SystemExit('signal connectivity or logical cell signature changed')

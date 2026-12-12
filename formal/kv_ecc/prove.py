"""Exact affine proof on the synthesized KV codec, with bit-parallel fault cases.

One Python int represents one Boolean function. Low bits are the constant
terms for clean, all SEC and all DED masks. The upper 64 bits are the common
coefficients of the 64 free data variables over GF(2). Reject any operation
that cannot be represented exactly, including unknown logic constants.
"""
from functools import reduce
from itertools import combinations
import json
from operator import xor
from pathlib import Path
import subprocess
import tempfile

masks = [0] + [1 << i for i in range(72)]
masks.extend((1 << i) | (1 << j) for i, j in combinations(range(72), 2))
n = len(masks)
ones = (1 << n) - 1


def product(a, b):
    if a == 0 or b == 0:
        return 0
    if b == ones or a == b:
        return a
    if a == ones:
        return b
    if (a | b) > ones:
        raise ValueError("non-affine or mask-dependent coefficient")
    return a & b


def evaluate(cell, values):
    op, pins = cell['type'], cell['connections']
    a, b = ([values[bit] for bit in pins.get(key, [])] for key in ('A', 'B'))
    if b and len(a) != len(b):
        raise ValueError("unexpected extension")
    if op == '$mux':
        sel = values[pins['S'][0]]
        return [x ^ product(sel, x ^ y) for x, y in zip(a, b)]
    if op == '$xor':
        return [x ^ y for x, y in zip(a, b)]
    if op == '$not':
        return [x ^ ones for x in a]
    if op == '$reduce_xor':
        return [reduce(xor, a)]
    if op == '$logic_and' and len(a) == len(b) == 1:
        return [product(a[0], b[0])]
    if max(a + b) > ones:
        raise ValueError("data-dependent comparator")
    if op == '$logic_not':
        return [ones ^ reduce(int.__or__, a)]
    if op == '$eq':
        return [ones ^ reduce(int.__or__, (x ^ y for x, y in zip(a, b)))]
    if op == '$le' and not any(int(cell['parameters'][k], 2) for k in ('A_SIGNED', 'B_SIGNED')):
        le = ones
        for x, y in zip(a, b):  # more significant differences override
            le = ((ones ^ x) & y) | ((ones ^ x ^ y) & le)
        return [le]
    raise ValueError("unsupported cell " + op)


def prove():
    with tempfile.TemporaryDirectory() as tmp:
        target = Path(tmp) / 'codec.json'
        script = ('read_slang --top codec rtl_v3/taalas_sram_6t_banked_macro.sv '
                  'formal/kv_ecc/codec.sv; prep -top codec -flatten; opt -full; '
                  f'check -assert; write_json "{target}"')
        subprocess.run(['yosys', '-q', '-m', 'slang', '-p', script], check=True,
                       cwd=Path(__file__).resolve().parents[2])
        dut = json.loads(target.read_text())['modules']['codec']
    ports = dut['ports']
    values = {'0': 0, '1': ones}
    for i, bit in enumerate(ports['data']['bits']):
        values[bit] = 1 << (n+i)
    for i, bit in enumerate(ports['fault']['bits']):
        values[bit] = sum(((m >> i) & 1) << k for k, m in enumerate(masks))
    remaining = dict(dut['cells'])
    while remaining:
        before = len(remaining)
        for name, cell in list(remaining.items()):
            pins = cell['connections']
            if not all(bit in values for p in pins if p != 'Y' for bit in pins[p]):
                continue
            result = evaluate(cell, values)
            if len(result) != len(pins['Y']):
                raise ValueError("unexpected width")
            values.update(zip(pins['Y'], result))
            del remaining[name]
        if before == len(remaining):
            raise ValueError("unknown inputs or combinational loop")
    out = [values[b] for b in ports['result']['bits']]
    clean_sec = (1 << 73) - 1
    if len(out) != 74 or out[72:] != [clean_sec ^ 1, ones ^ clean_sec]:
        raise ValueError("SEC/DED classification mismatch")
    for i in range(64):
        if out[i] >> n != 1 << i or out[i] & clean_sec:
            raise ValueError(f"uncorrected bit {i}")
    print(f"PROVED {n} fault patterns x all 2^64 payloads: clean, SEC(72), DED(2556)")


if __name__ == '__main__':
    prove()

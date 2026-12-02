from pathlib import Path
import random
import sys


def pack(values, width):
    mask = (1 << width) - 1
    return sum((int(x) & mask) << (i * width) for i, x in enumerate(values))


def clamp(x, lo, hi):
    return min(hi, max(lo, x))

def vectors():
    rng = random.Random(73991)
    # Each 4-cycle run uses legacy, legacy, even, even. A two-cycle slip
    # therefore selects the opposite mode on every result in the tie window.
    pending = [(0, 0, 0, 0)] * 2
    totals = [0] * 16
    for cycle in range(520):
        tie = cycle < 64
        slot = (cycle - 64) % 5
        valid = cycle < 518 and (tie or slot != 2)
        first = tie or slot == 0
        last = tie or slot == 4 or cycle == 517
        rne = (cycle // 2) % 2
        wide = rng.randrange(2)
        lora = 0 if tie else rng.randrange(2)
        asum = 0 if tie else rng.choice([-32768, -113, 0, 71, 32767])
        asc = 128 if tie else rng.choice([-1024, -256, 0, 1, 128, 256, 511])
        raw = [2*i-15 for i in range(16)] if tie else [
            rng.choice([-8388608, 8388607, rng.randint(-2048, 2047)]) for _ in range(16)]
        ws = [256]*16 if tie else [rng.choice([-1024, -3, 0, 2, 256, 511]) for _ in raw]
        zp = [rng.randint(-128, 127) for _ in raw]
        delta = [rng.randint(-32768, 32767) for _ in raw]
        rounded = []
        if valid:
            for i, x in enumerate(raw):
                z = x - zp[i]*asum
                if not wide:
                    z = clamp(z, -8388608, 8388607)
                totals[i] = (0 if first else totals[i]) + z * ws[i] * asc
                q, rem = divmod(totals[i], 65536)
                q += rem > 32768 or (rem == 32768 and (not rne or q % 2 == 1))
                rounded.append(q + (delta[i] if lora else 0))
        finished = valid and last
        result = (int(finished), pack([clamp(x, -32768, 32767) for x in rounded], 16),
                  pack(totals, 32), int(any(x < -32768 or x > 32767 for x in rounded)))
        ev, ed, ea, es = pending.pop(0)
        pending.append(result)
        yield (int(valid), int(first), int(last), rne, wide, lora, asum & 65535, asc & 65535,
               pack(raw, 24), pack(ws, 16), pack(zp, 8), pack(delta, 16), ev, ed, ea, es)


if __name__ == "__main__":
    with (Path(sys.argv[1]) / "vectors.txt").open("w") as f:
        for row in vectors():
            print(*(format(x, "x") for x in row), file=f)

"""Convert a VCS 100fs DUT VCD into measured per-bit activity; Python 3.8+."""
from pathlib import Path
import json
import re
import sys


def convert(path, dest, mode):
    scope, period, clock = {
        "mbist": ("tb_mbist_post/dut", 6000, "clk_i"),
        "stories": ("tb_asap7_logits/dut", 25000, "clk")
    }[mode]
    stack, names, stats = [], {}, {}
    start = t = None
    header = ""
    with Path(path).open() as src:
        for raw in src:
            fields = raw.split()
            if not fields:
                continue
            cmd = fields[0]
            if cmd == "$scope":
                stack.append(fields[2])
            elif cmd == "$upscope":
                stack.pop()
            elif cmd == "$var" and "/".join(stack) == scope:
                n, code, name = int(fields[2]), fields[3], fields[4].lstrip("\\")
                if n > 1:
                    hi, lo = map(int, fields[5].strip("[]").split(":"))
                    inc = 1 if lo > hi else -1
                    bits = [f"{name}[{i}]" for i in range(hi, lo + inc, inc)]
                else:
                    bits = [name + (fields[5] if fields[5].startswith("[") else "")]
                if len(bits) != n:
                    raise ValueError(name)
                names.setdefault(code, []).append(bits)
            elif cmd == "$enddefinitions":
                break
            elif not stack and len(header) < 2048:
                header += raw
        if not names or not re.search(r"\$timescale\s+100\s*fs\s+\$end", header):
            raise ValueError("Wrong DUT scope or VCD precision")
        for raw in src:
            line = raw.strip()
            if not line:
                continue
            if line[0] == "#":
                t = int(line[1:])
                if start is None:
                    start = t
                continue
            if line == "$dumpoff":
                break
            if line[0] in "bB":
                # VCD identifiers are case sensitive, including A and a.
                value, key = line[1:].split()
                value = value.lower()
            elif line[0] in "01XxZz":
                value, key = line[0].lower(), line[1:]
            else:
                continue
            if key not in names:
                continue
            if key not in stats:
                stats[key] = [[start, "x", 0, 0, 0] for _ in names[key][0]]
            group = stats[key]
            if len(value) > len(group):
                raise ValueError("VCD width")
            for stat, bit in zip(group, value.rjust(len(group), value[0] if value[0] in "xz" else "0")):
                prev_t, prev = stat[:2]
                if prev == "1":
                    stat[2] += t - prev_t
                elif prev != "0":
                    stat[3] += t - prev_t
                if prev in "01" and bit in "01" and prev != bit:
                    stat[4] += 1
                stat[0], stat[1] = t, bit
    duration = t - start
    cycles, rem = divmod(duration, period)
    if rem or not cycles or set(stats) != set(names):
        raise ValueError("Incomplete VCD")
    seen, unknown = set(), {}
    clock_edges = None
    with (dest / "activity.tsv").open("x") as out:
        for key, aliases in names.items():
            for bits in aliases:
                for name, (prev_t, prev, high, xz, count) in zip(bits, stats[key]):
                    if name in seen:
                        raise ValueError("Duplicate net " + name)
                    seen.add(name)
                    high += (t - prev_t) * (prev == "1")
                    xz += (t - prev_t) * (prev in "xz")
                    if name == clock:
                        clock_edges = count
                    if xz:
                        unknown[name] = xz
                    else:
                        print(name, count / cycles, high / duration, sep="\t", file=out)
    if clock_edges not in (2*cycles, 2*cycles - 1):
        raise ValueError("Clock period does not match the SDC")
    result = dict(timescale_fs=100, start=start, end=t, cycles=cycles, period_ps=period // 10,
                  bits=len(seen), unknown_bits=len(unknown), clock_edges=clock_edges)
    (dest / "unknown.json").write_text(json.dumps(unknown, sort_keys=True))
    (dest / "activity.json").write_text(json.dumps(result, indent=2) + "\n")
    print(result)
    return result


if __name__ == "__main__":
    convert(sys.argv[1], Path.cwd(), sys.argv[2])

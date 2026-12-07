"""Replay the reticle trace and measure decode only between actual answer events."""
from pathlib import Path
import json
import sys
import numpy as np

VCS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(VCS), str(VCS.parents[1]/"golden_model")]
from long_context_vectors import decompress, weighted_integer_mean
from hc1_layer_reference import layer, pack, rom, rotate, sample_token


class History:
    def __init__(self, length):
        self.keys = np.empty((length, 16), dtype=np.int64)
        self.values = np.empty_like(self.keys)
        self.count = 0

    def __call__(self, qkv, _):
        index = self.count
        query = rotate(qkv, index)
        self.keys[index] = decompress(pack(query))
        self.values[index] = decompress(pack(qkv) >> 64)
        self.count += 1
        scores = (self.keys[:self.count] @ query) * 92 // 65536
        return weighted_integer_mean(scores, self.values[:self.count]).tolist()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check(path):
    lines = path.read_text().splitlines()
    tag, *shape = lines.pop(0).split()
    slots, users, prompt, outputs = map(int, shape)
    offset = int(lines.pop(0).split()[1]) if lines and lines[0].startswith("OFFSET ") else 0
    size = prompt + outputs - 1
    require(tag == "CONFIG" and 1 <= users <= slots and 1 <= prompt and
            2 <= outputs and size <= 2048, "invalid configuration")
    events = {name: {} for name in ("A", "I", "R", "L")}
    host = []
    retired = []
    for line in lines:
        fields = line.split()
        kind = fields[0]
        if kind == "H":
            host.append((int(fields[1]), int(fields[2], 16)))
            continue
        number, user, pos = map(int, fields[1:4])
        word = int(fields[4], 16)
        key = (user, pos, number) if kind == "L" else (user, pos)
        require(key not in events[kind], f"duplicate {kind} {key}")
        events[kind][key] = (number, word)
        if kind == "R":
            retired.append(key)
    count = size * users
    for kind, entries in events.items():
        require(len(entries) == count * (32 if kind == "L" else 1), f"incomplete {kind}")
    require(len(host) == count, "incomplete CSR drain")
    host_cycles = {}
    for key, (cycle, word) in zip(retired, host):
        stamp, value = events["R"][key]
        if slots > 8:
            value |= key[0] << 20
        require(cycle > stamp and word == value, f"CSR drain mismatch {key}")
        host_cycles[key] = cycle

    first = []
    last = []
    ttft = []
    gaps = []
    rates = []
    host_ttft = []
    host_gaps = []
    by_position = []
    for user in range(users):
        history = [History(size) for _ in range(32)]
        sampled = None
        times = []
        for pos in range(size):
            key = user, pos
            accepted, token = events["A"][key]
            issued, actual = events["I"][key]
            done, result = events["R"][key]
            want = offset + (53 + 73*user + 31*pos) % 256 if pos < prompt else sampled
            require(accepted <= issued < done and token == actual == want, f"input {key}")
            if pos >= prompt:
                require(accepted > times[-1], f"speculative feedback {key}")
            payload = rom(0x5441e000, (token >> 6) & 3, token & 63) % (1 << 96)
            for index, attention in enumerate(history):
                vector = layer(payload, index, attention_fn=attention)[-1]
                require(events["L"][user, pos, index][1] == vector,
                        f"layer mismatch user={user} pos={pos} layer={index}")
                payload = vector % (1 << 96)
            sampled = sample_token(vector, user & 7)
            require(result == sampled, f"sample mismatch {key}")
            if pos >= prompt-1:
                times.append(done)
        require(len(times) == outputs and min(np.diff(times)) > 0, "decode ordering")
        first.append(times[0])
        last.append(times[-1])
        ttft.append(times[0] - events["A"][user, 0][0])
        host_times = [host_cycles[user,p] for p in range(prompt-1,size)]
        host_ttft.append(host_times[0]-events["A"][user,0][0])
        host_gaps.extend(np.diff(host_times).tolist())
        gaps.extend(np.diff(times).tolist())
        by_position.append(np.diff(times).tolist())
        rates.append((outputs-1)/(times[-1]-times[0]))
    elapsed = max(last) - min(first)
    deltas = np.diff(by_position, axis=1)
    constant_slope = int(deltas.flat[0]) if deltas.size and np.all(deltas==deltas.flat[0]) else None
    return dict(slots=slots, prompt_offset=offset, host_ttft_cycles=host_ttft,
                host_mean_gap_cycles=float(np.mean(host_gaps)),
                gap_increment_if_constant=constant_slope,
                first_gap_cycles=[g[0] for g in by_position],
                last_gap_cycles=[g[-1] for g in by_position],
                active=users, prompt=prompt, outputs_per_user=outputs,
                positions_checked=count, layer_vectors_checked=count*32,
                host_reads_checked=len(host_cycles), ttft_cycles=ttft,
                decode_intervals=len(gaps), mean_gap_cycles=float(np.mean(gaps)),
                p50_gap_cycles=float(np.percentile(gaps, 50)),
                p95_gap_cycles=float(np.percentile(gaps, 95)),
                min_gap_cycles=min(gaps), max_gap_cycles=max(gaps),
                user_tokens_per_cycle=rates,
                aggregate_decode_tokens_per_cycle=users*(outputs-1)/elapsed,
                first_to_last_retirement_cycles=elapsed,
                required_mhz_for_17k_mean_gap=float(np.mean(gaps))*0.017)


def check_manifest(root, files, results):
    import shlex
    manifest = VCS/root.name/"tests.tsv"
    rows = [line.split("\t") for line in manifest.read_text().splitlines()
            if line and not line.startswith("#")]
    require(len(rows)==len(files), "missing or extra benchmark cases")
    for i, ((test, seed, args), path, row) in enumerate(zip(rows,files,results),1):
        require(path.parent.name==f"{i:02d}_{test}_{seed}", "case path mismatch")
        flags = dict(arg[1:].split("=") for arg in shlex.split(args))
        expected = tuple(int(flags.get(k,0)) for k in ("ACTIVE","PROMPT","OUTPUTS","OFFSET"))
        actual = tuple(row[k] for k in ("active","prompt","outputs_per_user","prompt_offset"))
        require(row["slots"]==8 and expected==actual, f"wrong workload {path}")
    if root.name=="reticle_sweep":
        def payload(path):
            return [line for line in path.read_text().splitlines() if line.startswith(("L ","R ","H "))]
        require(payload(files[0])==payload(files[-1]), "high-ID alias behavior changed, review embedding")


if __name__ == "__main__":
    root = Path(sys.argv[1])
    files = sorted(root.glob("*/events.txt"))
    require(files, "missing traces")
    results = [check(path) for path in files]
    check_manifest(root, files, results)
    (root/"bench.json").write_text(json.dumps(results, indent=2)+"\n")
    for row in results:
        print(row["active"], row["prompt"], row["outputs_per_user"], row["mean_gap_cycles"])

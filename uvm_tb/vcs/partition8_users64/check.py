"""Require a complete independent workload and per-layer scoreboard receipts."""

import json
from pathlib import Path
import re
import sys


def main(build, depth=8):
    with (build / "link.hex").open() as vectors:
        positions = int(vectors.readline())
    logs = list(build.glob("*/sim.log"))
    if len(logs) != 1:
        raise ValueError(f"Expected one partition simulation, found {len(logs)}")
    log = logs[0].read_text(errors="replace")
    match = re.findall(
        r"^PARTITION_PASS users=(\d+) positions=(\d+) layers=(\d+) "
        r"tokens=(\d+) peak=(\d+) stalls=(\d+) cycles=(\d+)$", log, re.M
    )
    tokens = 64 * positions
    if len(match) != 1 or tuple(map(int, match[0][:4])) != (64, positions, depth, tokens):
        raise ValueError("Missing complete C2C retirement")
    peak, stalls, cycles = map(int, match[0][4:])
    if min(peak, stalls, cycles) <= 0:
        raise ValueError("The C2C run did not exercise live backpressure")
    pairs = 64 * positions * (positions + 1) // 2
    max_row = 63 * 1024 + positions - 1
    layers = [
        tuple(map(int, row))
        for row in re.findall(
            r"^PARTITION_LAYER layer=(\d+) tokens=(\d+) kv_pairs=(\d+) max_row=(\d+)$",
            log, re.M
        )
    ]
    if sorted(layers) != [(i, tokens, pairs, max_row) for i in range(depth)]:
        raise ValueError("A layer did not compare every retained K/V pair and physical row")
    receipt = {
        "users": 64,
        "positions_per_user": positions,
        "layer_count": len(layers),
        "retired_tokens": tokens,
        "kv_pairs_per_layer": pairs,
        "kv_pairs_total": pairs * len(layers),
        "max_physical_row_per_layer": max_row,
        "peak_in_flight": peak,
        "c2c_stall_cycles": stalls,
        "elapsed_cycles": cycles,
    }
    # Older eight-layer simulations predate latency telemetry. Keep the
    # original receipt readable and explicitly mark missing measurements.
    receipt["latency_measured"] = False
    if depth == 32 or "RETIRE_LATENCY" in log:
        rows = re.findall(r"^RETIRE_LATENCY tokens=(\d+) total=(\d+) max=(\d+)$", log, re.M)
        if len(rows) != 1:
            raise ValueError("Missing or duplicate retirement timing report")
        count, total, worst = map(int, rows[0])
        if (count != tokens or not depth <= worst <= (2*depth+4)*(1024+600)
                or not worst + (tokens-1)*depth <= total <= tokens*worst):
            raise ValueError("Inconsistent retirement timing report")
        receipt.update(latency_measured=True, latency_total_cycles=total,
                       latency_max_cycles=worst)
    (build / f"partition{depth}_receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))

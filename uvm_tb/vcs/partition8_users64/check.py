"""Require a complete independent workload and per-layer scoreboard receipts."""

import json
from pathlib import Path
import re
import sys


def main(build):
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
    if len(match) != 1 or tuple(map(int, match[0][:4])) != (64, positions, 8, tokens):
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
    if sorted(layers) != [(i, tokens, pairs, max_row) for i in range(8)]:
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
    (build / "partition8_receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")


if __name__ == "__main__":
    main(Path(sys.argv[1]))

"""Compare accepted inputs, both lanes of all four dies, and retirement."""
from pathlib import Path
import re
import sys

build = Path(sys.argv[1])
streams = ("ACCEPT", "MAC0", "MAC1", "MAC2", "MAC3", "RETIRE")
baseline = {}
for i, mode in enumerate(("lanes", "fault", "fp"), 1):
    path = build / ("%02d_hc2_test_1610" % i) / "sim.log"
    lines = path.read_text().splitlines()
    summary = next((re.search(r"\[NEW_UVM_PASS\] mode=(\w+) accepted=288 delivered=288 good=1152 crc=(\d+) replay=(\d+)", s)
                    for s in lines if "[NEW_UVM_PASS] mode=" in s), None)
    if not summary or summary[1] != mode:
        sys.exit("Missing 288-token completion for " + mode)
    crc, replay = int(summary[2]), int(summary[3])
    if (mode == "lanes" and (crc or replay)) or (mode != "lanes" and min(crc, replay) == 0):
        sys.exit("Unexpected link counters for " + mode)
    for stream in streams:
        observed = [s for s in lines if s.startswith(stream + " ")]
        if len(observed) != 288 or observed != baseline.setdefault(stream, observed):
            sys.exit("%s diverged for %s in %s" % (stream, mode, path))
print("Matched 288 accepted and retired tokens and all eight MAC lanes across three link conditions.")

"""Apply the trained readout to observed chip outputs and compare signed scores."""
import json
from pathlib import Path
import re
import struct
import sys

out = Path(sys.argv[1])
ref = json.loads((out / "reference.json").read_text())
rows = {}
for line in (out / "01_hc2_digits_1701/sim.log").read_text().splitlines():
    if not line.startswith("HC2_ROW "):
        continue
    match = re.fullmatch(r"HC2_ROW (\d+) (\d+) ([0-9a-fA-F]{8})", line)
    if not match:
        raise ValueError(f"unknown or malformed result: {line}")
    index, row, word = match.groups()
    key = int(index), int(row)
    if key in rows:
        raise ValueError(f"duplicate feature {key}")
    rows[key] = struct.unpack(">f", bytes.fromhex(word))[0]
if set(rows) != {(i, row) for i in ref["ids"] for row in range(8)}:
    raise ValueError("missing or unexpected image features")
correct = 0
for index, target, label in zip(ref["ids"], ref["scores"], ref["labels"]):
    score = sum(rows[index, row] * weight for row, weight in enumerate(ref["weights"])) + ref["bias"]
    if score != target:
        raise ValueError(f"image {index}: expected {target}, observed {score}")
    correct += int(score >= 0) == label
print(f"HC2 features {len(rows)}. Correct classifications {correct}/{len(ref['ids'])}")

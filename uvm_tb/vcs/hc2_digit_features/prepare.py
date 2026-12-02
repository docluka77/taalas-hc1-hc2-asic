"""Train the host readout and emit MXFP4 row stimuli for the held-out images."""
import json
from pathlib import Path
import struct
import sys

import numpy as np
from sklearn.datasets import load_digits
from sklearn.linear_model import LogisticRegression
from sklearn.model_selection import train_test_split

out = Path(sys.argv[1])
images, labels = load_digits(return_X_y=True)
indices = np.flatnonzero((labels == 0) | (labels == 1))
train, test = train_test_split(indices, test_size=0.25, random_state=1701,
                               stratify=labels[indices])
codebook = np.array([0, 0.5, 1, 1.5, 2, 3, 4, 6])
pixels = images.reshape(-1, 8, 8) / 4
codes = np.abs(pixels[..., None] - codebook).argmin(axis=-1)
# Last die, first MAC lane. Its E8M0 weight scale is 2**3.
fixed_weights = codebook[(np.arange(8) + 4) % 8] * 8
features = codebook[codes] @ fixed_weights
head = LogisticRegression(random_state=1701, solver="liblinear")
head.fit(features[train] / 64, labels[train])
scale = 100 / max(abs(head.coef_[0]))
weights = np.rint(scale * head.coef_[0]).astype(int)
bias = int(round(scale * 64 * head.intercept_[0]))
scores = features[test] @ weights + bias
reference = dict(ids=test.tolist(), labels=labels[test].tolist(), weights=weights.tolist(),
                 bias=bias, scores=scores.tolist())
(out / "reference.json").write_text(json.dumps(reference))
with (out / "rows.txt").open("w") as stream:
    for index in test:
        for row in range(8):
            packed = sum(int(code) << (4 * column) for column, code in enumerate(codes[index, row]))
            bits = struct.unpack(">I", struct.pack(">f", features[index, row]))[0]
            print(index, row, f"{packed:08x}", f"{bits:08x}", file=stream)

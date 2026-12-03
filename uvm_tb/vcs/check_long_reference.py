"""Replay generated long-context vectors with the scalar integer model."""
import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "golden_model"))
from hc1_layer_reference import attention, field, pack, signed


def check(directory, depth):
    checked = 0
    for layer in range(depth):
        history = []
        path = directory / f"layer_{layer:02d}.hex"
        with path.open() as stream:
            for token, line in enumerate(stream):
                fields = line.split()
                if len(fields) != 10 or int(fields[0]) != token:
                    raise ValueError(f"{path}: invalid record at token {token}")
                word = int(fields[1], 16)
                qkv = [signed(field(word, 16 * lane, 16), 16) for lane in range(16)]
                result = attention(qkv, history)
                key, value = history[-1]
                for index, name, vector in ((5, "key", key), (6, "value", value),
                                            (7, "attention", result)):
                    if pack(vector) != int(fields[index], 16):
                        raise ValueError(f"{path}: scalar {name} mismatch at token {token}")
                checked += len(result)
        if len(history) != 513:
            raise ValueError(f"{path}: expected 513 tokens, found {len(history)}")
    print(f"{directory.name}: {checked} scalar attention lanes matched", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path, help="output directory of the two long-context suites")
    args = parser.parse_args()
    check(args.run / "hc1_long_context", 4)
    check(args.run / "reticle_long_context", 32)

"""Generate independent fixed-point references for the tagged eight-layer die."""

import argparse
from contextlib import ExitStack
from pathlib import Path

import numpy as np

from hc1_layer_reference import layer, pack, rom, rotate
from long_context_vectors import decompress, weighted_integer_mean


USERS = 64
LAYERS = 8
LAYER_BASE = 8


def flit(source, destination, slot, data):
    header = (8 << 20) | (source << 12) | (destination << 6) | slot
    crc = (header ^ (header >> 8) ^ (header >> 16) ^ 0x5a) & 255
    return (header << 104) | (crc << 96) | (data & ((1 << 96) - 1))


class Attention:
    def __init__(self, positions):
        self.keys = np.empty((USERS, positions, 16), dtype=np.int64)
        self.values = np.empty_like(self.keys)

    def evaluate(self, qkv, user, position):
        q = rotate(qkv, position)
        k = decompress(pack(q))
        v = decompress(pack(qkv) >> 64)
        self.keys[user, position], self.values[user, position] = k, v
        scores = (self.keys[user, :position + 1] @ np.asarray(q)) * 92 // 65536
        att = weighted_integer_mean(scores, self.values[user, :position + 1]).tolist()
        self.words = tuple(pack(word) for word in (q, k, v, att))
        return att


def generate(out, positions):
    attention = [Attention(positions) for _ in range(LAYERS)]
    with ExitStack() as stack:
        stream = stack.enter_context((out / "link.hex").open("w"))
        layers = [
            stack.enter_context((out / f"layer_{index:02d}.hex").open("w"))
            for index in range(LAYERS)
        ]
        print(positions, file=stream)
        for position in range(positions):
            for offset in range(USERS):
                user = (17 * offset + 3 * position) % USERS
                token = (53 + 73 * user + 31 * position + (position >> 4)) % 256
                payload = rom(0x5441e000, token >> 6, token % 64)
                incoming = flit(LAYER_BASE - 1, LAYER_BASE, user, payload)
                payload = incoming & ((1 << 96) - 1)
                for index, (ref, dest) in enumerate(zip(attention, layers)):
                    stages = layer(payload, LAYER_BASE + index, attention_fn=(
                        lambda qkv, _: ref.evaluate(qkv, user, position)
                    ))
                    print(user, position, *(f"{value:064x}" for value in
                            (stages[2], *ref.words, stages[-1])), file=dest)
                    payload = stages[-1] & ((1 << 96) - 1)
                outgoing = flit(LAYER_BASE + LAYERS - 1, LAYER_BASE + LAYERS, user, payload)
                print(user, position, f"{incoming:032x}", f"{outgoing:032x}", file=stream)
            if (position + 1) % 64 == 0:
                print(f"partition reference: {position + 1}/{positions} positions per user", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--positions", type=int, default=1024)
    args = parser.parse_args()
    if not 1 <= args.positions <= 1024:
        parser.error("expected 1..1024 positions")
    generate(args.out, args.positions)

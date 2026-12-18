"""Generate independent fixed-point golden vectors for live 4-Die x 8-Layer (32-Layer)
64-User Full-1024-Depth + Attention-Sink-Wrap + Max-Row-65535 SEC/DED + Slot-Clear UVM test.
"""
from pathlib import Path
import sys
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "golden_model"))
from hc1_layer_reference import layer, pack, rom, rotate, sample_token
from long_context_vectors import decompress, weighted_integer_mean

USERS = 64
DEPTH = 1024
SINK_POS = 4
LAYERS = 32


class RingAttention:
    def __init__(self, depth=DEPTH, sink_pos=SINK_POS):
        self.depth = depth
        self.sink_pos = sink_pos
        self.keys = np.zeros((USERS, depth, 16), dtype=np.int64)
        self.values = np.zeros((USERS, depth, 16), dtype=np.int64)
        self.wr_pos = [0] * USERS
        self.length = [0] * USERS

    def clear(self, user):
        self.wr_pos[user] = 0
        self.length[user] = 0

    def evaluate(self, qkv, user, tok_pos):
        q = rotate(qkv, tok_pos)
        k = decompress(pack(q))
        v = decompress(pack(qkv) >> 64)
        wp = self.wr_pos[user]
        self.keys[user, wp] = k
        self.values[user, wp] = v
        if self.length[user] < self.depth:
            self.length[user] += 1
        self.wr_pos[user] = self.sink_pos if wp == self.depth - 1 else wp + 1
        n = self.length[user]
        scores = (self.keys[user, :n] @ np.asarray(q)) * 92 // 65536
        return weighted_integer_mean(scores, self.values[user, :n]).tolist()


def generate(out: Path):
    out.mkdir(parents=True, exist_ok=True)
    refs = [RingAttention() for _ in range(LAYERS)]
    user_pos = [0] * USERS
    rows = []

    def tok_id(user, pos):
        return (41 + 19 * user + 29 * pos + (pos >> 3)) & 0xFF

    def step(phase, user, fault=0):
        pos = user_pos[user]
        tid = tok_id(user, pos)
        user_pos[user] = pos + 1
        payload = rom(0x5441E000, tid >> 6, tid & 63) & ((1 << 96) - 1)
        result = 0
        for l, ref in enumerate(refs):
            stages = layer(payload, l, attention_fn=lambda qkv, _: ref.evaluate(qkv, user, pos))
            result = stages[-1]
            payload = result & ((1 << 96) - 1)
        if fault == 2:
            exp_tok = 0
            exp_ded = 1
        else:
            exp_tok = sample_token(result, user & 7)
            exp_ded = 0
        rows.append((phase, user, pos, tid, exp_tok, exp_ded, fault))

    # Phase 1: All 64 users at pos=0 (with dynamic pause/resume in TB)
    for u in range(USERS):
        step(1, u, 0)

    # Phase 2: Live sequential User 63 from pos=1..1025 (ZERO snapshot! crosses 1023 -> sink 4 -> 5)
    # Interleave adjacent healthy User 62 and User 0 at key checkpoints!
    checkpoints = {255, 511, 767, 1023, 1025}
    for p in range(1, 1026):
        step(2, 63, 0)
        if p in checkpoints:
            step(2, 62, 0)
            step(2, 0, 0)

    assert refs[0].length[63] == 1024 and refs[0].wr_pos[63] == 6
    assert refs[31].length[63] == 1024 and refs[31].wr_pos[63] == 6

    # Phase 3A: Single-bit SEC at physical row 65535 (User 63, pos=1023) in Die 3 Layer 31
    step(3, 63, 1)  # pos=1026 -> silent ECC fix, ded=0, bit-exact golden!

    # Phase 3B: Cross-Die DED at physical row 65535 in Die 2 Layer 23 + healthy adjacent User 62
    step(4, 63, 2)  # pos=1027 -> FLIT_KV_DED over C2C Link 2 -> Die 3 ded=1, tok=0
    step(4, 62, 0)  # healthy adjacent User 62 -> ded=0, bit-exact golden!

    # Phase 3C: 4-Die Broadcast Slot Clear of User 63 from full 1024 depth -> 0, then reuse!
    for ref in refs:
        ref.clear(63)
    user_pos[63] = 0
    step(5, 63, 0)  # pos=0 after full-depth clear
    step(5, 63, 0)  # pos=1 after full-depth clear
    step(5, 62, 0)  # User 62 continues cleanly with full intact history!

    with (out / "depth1024.hex").open("w") as f:
        print(len(rows), file=f)
        for r in rows:
            print(f"{r[0]} {r[1]} {r[2]} {r[3]:x} {r[4]:x} {r[5]} {r[6]}", file=f)
    print(f"DEPTH1024_VECTORS_OK total={len(rows)} user63_max_pos=1027 wr_pos_after_1025={refs[31].wr_pos[63]}", flush=True)


if __name__ == "__main__":
    generate(Path(sys.argv[1]))

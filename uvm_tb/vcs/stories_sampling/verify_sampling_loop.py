"""Independent PyTorch + Fixed-Point bit-exact verifier for 4-mode sampling closed loop."""
import argparse
import json
import math
from pathlib import Path
import sys

import numpy as np
import torch

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / "uvm_tb" / "vcs" / "stories_rtl"))
from prepare import assets, load, CHECKPOINT_SHA, TOKENIZER_SHA
from reference import checkpoint, Fixed, Float


def xorshift64(state: int) -> int:
    x = state & 0xFFFFFFFFFFFFFFFF
    x ^= (x << 13) & 0xFFFFFFFFFFFFFFFF
    x ^= (x >> 7) & 0xFFFFFFFFFFFFFFFF
    x ^= (x << 17) & 0xFFFFFFFFFFFFFFFF
    return x & 0xFFFFFFFFFFFFFFFF


def sample_exact(mode: str, logits_q16: np.ndarray, prng_state: int):
    hw_argmax = int(np.argmax(logits_q16))
    if mode == "GREEDY":
        return hw_argmax, 0, prng_state

    prng_state = xorshift64(prng_state)
    u = float(prng_state >> 11) * (1.0 / 9007199254740992.0)
    temp = 0.7 if mode == "TEMP" else 0.8
    vals = logits_q16.astype(np.float64) / 65536.0
    max_v = float(vals.max())

    if mode == "TEMP":
        probs = np.array([math.exp((float(v) - max_v) / temp) for v in vals], dtype=np.float64)
        s = float(probs.sum())
        cdf = 0.0
        for i in range(len(probs)):
            cdf += probs[i] / s
            if cdf >= u:
                return i, prng_state, prng_state
        return len(probs) - 1, prng_state, prng_state

    # Exact descending order by integer logit, ties keep lower ID
    order = sorted(range(len(logits_q16)), key=lambda i: (-int(logits_q16[i]), i))
    if mode == "TOPK":
        top = order[:8]
        probs = [math.exp((float(vals[i]) - max_v) / temp) for i in top]
        s = sum(probs)
        cdf = 0.0
        for idx, p in zip(top, probs):
            cdf += p / s
            if cdf >= u:
                return idx, prng_state, prng_state
        return top[-1], prng_state, prng_state

    # TOPP (P = 0.90)
    probs = [math.exp((float(vals[i]) - max_v) / temp) for i in order]
    s = sum(probs)
    cut_p = 0.0
    k_lim = len(order)
    for i, p in enumerate(probs):
        cut_p += p / s
        if cut_p >= 0.9:
            k_lim = i + 1
            break
    nuc_idx = order[:k_lim]
    nuc_p = probs[:k_lim]
    s_nuc = sum(nuc_p)
    cdf = 0.0
    for idx, p in zip(nuc_idx, nuc_p):
        cdf += p / s_nuc
        if cdf >= u:
            return idx, prng_state, prng_state
    return nuc_idx[-1], prng_state, prng_state


def verify_trace(trace_path: Path, prompt_ids: list, bits: int, mutate_test: bool = False):
    _, tok = load()
    p = checkpoint(assets() / "stories260K.bin")
    lines = trace_path.read_text().splitlines()
    if mutate_test:
        # Flip 1 bit in the very first logit line to verify our checker catches it
        for idx, ln in enumerate(lines):
            if ln.startswith("L 0 "):
                parts = ln.split()
                parts[2] = str(int(parts[2]) ^ 1)
                lines[idx] = " ".join(parts)
                break

    it = iter(lines)
    hdr = next(it).split()
    assert hdr[0] == "CONFIG", f"bad header {hdr}"
    cfg = dict(kv.split("=") for kv in hdr[1:])
    assert int(cfg["bits"]) == bits
    steps = int(cfg["steps"])

    mode_results = {}
    total_logits = 0
    total_steps = 0

    for mode_idx, mode in enumerate(("GREEDY", "TEMP", "TOPK", "TOPP")):
        prng = (0x9E3779B97F4A7C15 ^ (((mode_idx + 1) * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF)) & 0xFFFFFFFFFFFFFFFF
        seq_rtl = list(prompt_ids)
        gen_rtl = []
        gen_fp32_free = []
        kl_sum = 0.0
        rmse_sq = 0.0
        top1_fp32 = 0

        # Independent FP32 free-run using the exact same mode & PRNG
        fp_free = Float(p)
        for tid in prompt_ids:
            _, fp_logits_free = fp_free.step(tid)
        prng_fp = prng
        for _ in range(steps):
            q16_fp = np.round(fp_logits_free * 65536.0).astype(np.int64)
            tok_fp, _, prng_fp = sample_exact(mode, q16_fp, prng_fp)
            gen_fp32_free.append(tok_fp)
            _, fp_logits_free = fp_free.step(tok_fp)

        for s in range(steps):
            step_parts = next(it).split()
            assert step_parts[0] == "STEP" and step_parts[1] == mode and int(step_parts[2]) == s, f"bad step {step_parts}"
            obs_pos = int(step_parts[3])
            obs_am = int(step_parts[4])
            obs_tok = int(step_parts[5])
            obs_rand = int(step_parts[6], 16)
            assert obs_pos == len(seq_rtl) - 1

            obs_logits = np.empty(512, dtype=np.int64)
            for v in range(512):
                lp = next(it).split()
                assert lp[0] == "L" and int(lp[1]) == v
                obs_logits[v] = int(lp[2])

            fixed = Fixed(p, bits)
            fp = Float(p)
            for tid in seq_rtl:
                _, exp_logits = fixed.step(tid)
                _, ref_logits = fp.step(tid)

            bad = np.flatnonzero(obs_logits != exp_logits)
            if len(bad):
                i = int(bad[0])
                raise ValueError(f"{mode} step={s} logit[{i}] got {obs_logits[i]} expected {exp_logits[i]}")

            exp_am = int(np.argmax(exp_logits))
            if obs_am != exp_am:
                raise ValueError(f"{mode} step={s} scaled_argmax got {obs_am} expected {exp_am}")

            exp_tok, exp_rand, prng = sample_exact(mode, exp_logits, prng)
            if obs_rand != exp_rand or obs_tok != exp_tok:
                raise ValueError(f"{mode} step={s} sample got tok={obs_tok}/r={obs_rand:016x} expected {exp_tok}/r={exp_rand:016x}")

            actual_f = obs_logits.astype(np.float64) / 65536.0
            diff = actual_f - ref_logits
            rmse_sq += float(diff @ diff)
            logp = torch.tensor(np.stack([ref_logits, actual_f]), dtype=torch.float64).log_softmax(-1).numpy()
            kl_sum += float(np.exp(logp[0]) @ (logp[0] - logp[1]))
            top1_fp32 += int(exp_am == int(np.argmax(ref_logits)))

            gen_rtl.append(obs_tok)
            seq_rtl.append(obs_tok)
            total_logits += 512
            total_steps += 1

        mode_results[mode] = {
            "steps": steps,
            "bit_exact_logits": steps * 512,
            "fp32_top1_matches": top1_fp32,
            "mean_kl_nats": kl_sum / steps,
            "logit_rmse": math.sqrt(rmse_sq / (steps * 512)),
            "rtl_sampled_ids": gen_rtl,
            "fp32_free_ids": gen_fp32_free,
            "rtl_text": tok.decode(gen_rtl),
            "fp32_text": tok.decode(gen_fp32_free),
        }

    # Verify trailing lines absent
    rem = list(it)
    assert not rem, f"unexpected trailing lines: {rem[:2]}"
    return {
        "head_bits": bits,
        "checkpoint_sha256": CHECKPOINT_SHA,
        "tokenizer_sha256": TOKENIZER_SHA,
        "prompt_ids": prompt_ids,
        "prompt_text": tok.decode(prompt_ids),
        "total_steps": total_steps,
        "total_logits_bit_exact": total_logits,
        "modes": mode_results,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--trace", type=Path, required=True)
    ap.add_argument("--prompt-file", type=Path, required=True)
    ap.add_argument("--bits", type=int, choices=(8, 10), required=True)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()

    nums = list(map(int, args.prompt_file.read_text().split()))
    plen, pids = nums[0], nums[1:]
    assert len(pids) == plen

    res = verify_trace(args.trace, pids, args.bits, mutate_test=False)

    # Negative single-bit flip self-test
    caught = False
    try:
        verify_trace(args.trace, pids, args.bits, mutate_test=True)
    except ValueError as e:
        caught = True
        res["negative_bitflip_caught"] = str(e)
    assert caught, "Negative single-bit flip was NOT caught!"

    args.out.write_text(json.dumps(res, indent=2) + "\n")
    print(f"SAMPLING_VERIFY_PASS bits={args.bits} steps={res['total_steps']} logits={res['total_logits_bit_exact']} neg_caught=True")
    for m, d in res["modes"].items():
        print(f"  {m:6s}: top1_fp32={d['fp32_top1_matches']}/{d['steps']} kl={d['mean_kl_nats']:.6f} rmse={d['logit_rmse']:.5f} text={d['rtl_text']!r}")


if __name__ == "__main__":
    main()

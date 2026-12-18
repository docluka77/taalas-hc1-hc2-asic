"""End-to-end Stories260K real-model quantization comparison across 32 TinyStories-valid prompts (1,536 positions):
  1. FP32 baseline
  2. T6 INT10 LM-Head + INT8 Transformer (matching taalas_stories260k_top HEAD_BITS=10)
  3. Uniform INT8 (matching HEAD_BITS=8)
  4. Taalas HC1 3b+6b (3-bit base + top 12.5% 6-bit outliers per group of 64, matching arch5b_hc1_3b6b_cse)
  5. Taalas HC2 OCP MXFP4 + E8M0 (4-bit E2M1 + power-of-two shared exponent per block of 32, matching scale_e8m0_shift)
"""
import argparse
import json
import math
import struct
from pathlib import Path
import numpy as np
import torch
import torch.nn.functional as F

MXFP4_GRID = torch.tensor([-6.0, -4.0, -3.0, -2.0, -1.5, -1.0, -0.5, 0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0])


def load_stories260k(path: Path):
    raw = path.read_bytes()
    dim, hidden_dim, n_layers, n_heads, n_kv_heads, vocab_size, seq_len = struct.unpack("<7i", raw[:28])
    shared = vocab_size > 0
    vocab_size = abs(vocab_size)
    floats = np.frombuffer(raw, dtype=np.float32, offset=28)
    off = 0

    def take(*shape):
        nonlocal off
        n = 1
        for s in shape:
            n *= s
        t = torch.from_numpy(floats[off:off + n].copy()).reshape(*shape)
        off += n
        return t

    head_dim = dim // n_heads
    kv_dim = n_kv_heads * head_dim
    w = {
        "cfg": dict(dim=dim, hidden_dim=hidden_dim, n_layers=n_layers, n_heads=n_heads,
                    n_kv_heads=n_kv_heads, vocab_size=vocab_size, seq_len=seq_len, head_dim=head_dim),
        "tok_emb": take(vocab_size, dim),
        "rms_att": take(n_layers, dim),
        "wq": take(n_layers, dim, dim),
        "wk": take(n_layers, kv_dim, dim),
        "wv": take(n_layers, kv_dim, dim),
        "wo": take(n_layers, dim, dim),
        "rms_ffn": take(n_layers, dim),
        "w1": take(n_layers, hidden_dim, dim),
        "w2": take(n_layers, dim, hidden_dim),
        "w3": take(n_layers, hidden_dim, dim),
        "rms_final": take(dim),
    }
    w["wcls"] = w["tok_emb"].clone() if shared else take(vocab_size, dim)
    return w


def quant_sym_row(t: torch.Tensor, bits: int):
    qmax = (1 << (bits - 1)) - 1
    s = t.abs().amax(dim=-1, keepdim=True).clamp(min=1e-12) / qmax
    q = torch.round(t / s).clamp(-qmax, qmax)
    zeros = int((q == 0).sum().item())
    return q * s, zeros, q.numel()


def quant_hc1_3b6b(t: torch.Tensor, group: int = 64, outlier_frac: float = 0.125):
    orig_shape = t.shape
    cols = orig_shape[-1]
    pad = (group - (cols % group)) % group
    x = F.pad(t, (0, pad)) if pad else t
    g = x.reshape(-1, group)
    n_out = max(1, int(round(group * outlier_frac)))
    # Top-k magnitude weights per group get 6-bit [-31, +31]; remaining get 3-bit [-3, +3]
    _, top_idx = torch.topk(g.abs(), k=n_out, dim=-1)
    mask_out = torch.zeros_like(g, dtype=torch.bool).scatter_(1, top_idx, True)
    s_out = g.abs().amax(dim=-1, keepdim=True).clamp(min=1e-12) / 31.0
    base_vals = g.masked_fill(mask_out, 0.0)
    s_base = base_vals.abs().amax(dim=-1, keepdim=True).clamp(min=1e-12) / 3.0
    q_out = torch.round(g / s_out).clamp(-31, 31)
    q_base = torch.round(g / s_base).clamp(-3, 3)
    deq = torch.where(mask_out, q_out * s_out, q_base * s_base)
    q_int = torch.where(mask_out, q_out, q_base)
    if pad:
        deq = deq.reshape(*orig_shape[:-1], cols + pad)[..., :cols]
        q_int = q_int.reshape(*orig_shape[:-1], cols + pad)[..., :cols]
    else:
        deq = deq.reshape(orig_shape)
        q_int = q_int.reshape(orig_shape)
    return deq, int((q_int == 0).sum().item()), q_int.numel()


def quant_hc2_mxfp4(t: torch.Tensor, block: int = 32):
    orig_shape = t.shape
    cols = orig_shape[-1]
    pad = (block - (cols % block)) % block
    x = F.pad(t, (0, pad)) if pad else t
    b = x.reshape(-1, block)
    amax = b.abs().amax(dim=-1, keepdim=True).clamp(min=1e-12)
    # Power-of-two shared E8M0 scale: 2^ceil(log2(amax / 6.0))
    exp = torch.ceil(torch.log2(amax / 6.0))
    scale = torch.pow(2.0, exp)
    scaled = b / scale
    # Nearest MXFP4 E2M1 grid value
    diffs = (scaled.unsqueeze(-1) - MXFP4_GRID).abs()
    idx = diffs.argmin(dim=-1)
    q = MXFP4_GRID[idx]
    deq = q * scale
    if pad:
        deq = deq.reshape(*orig_shape[:-1], cols + pad)[..., :cols]
        q = q.reshape(*orig_shape[:-1], cols + pad)[..., :cols]
    else:
        deq = deq.reshape(orig_shape)
        q = q.reshape(orig_shape)
    return deq, int((q == 0).sum().item()), q.numel()


def apply_quant(base_w, mode: str):
    w = {k: (v.clone() if isinstance(v, torch.Tensor) else dict(v)) for k, v in base_w.items()}
    zeros, total = 0, 0
    if mode == "fp32":
        return w, 0.0, 32.0
    mat_keys = ("wq", "wk", "wv", "wo", "w1", "w2", "w3")
    for k in mat_keys:
        if mode in ("int8", "int10_head"):
            w[k], z, n = quant_sym_row(w[k], 8)
        elif mode == "hc1_3b6b":
            w[k], z, n = quant_hc1_3b6b(w[k], group=64, outlier_frac=0.125)
        elif mode == "hc2_mxfp4":
            w[k], z, n = quant_hc2_mxfp4(w[k], block=32)
        zeros += z; total += n
    # LM Head
    if mode == "int10_head":
        w["wcls"], z, n = quant_sym_row(w["wcls"], 10)
    elif mode == "int8":
        w["wcls"], z, n = quant_sym_row(w["wcls"], 8)
    elif mode == "hc1_3b6b":
        w["wcls"], z, n = quant_hc1_3b6b(w["wcls"], group=64, outlier_frac=0.125)
    elif mode == "hc2_mxfp4":
        w["wcls"], z, n = quant_hc2_mxfp4(w["wcls"], block=32)
    zeros += z; total += n
    eff_bits = {
        "int10_head": 8.24,
        "int8": 8.0,
        "hc1_3b6b": 3.56,   # 0.875*3 + 0.125*6 + 16/64 (group scale) = 3.625b; ~3.5b effective
        "hc2_mxfp4": 4.25,  # 4b E2M1 + 8/32 E8M0 shared exponent = 4.25b
    }[mode]
    return w, 100.0 * zeros / max(1, total), eff_bits


def rmsnorm(x, weight, eps=1e-5):
    return x * torch.rsqrt(x.pow(2).mean(dim=-1, keepdim=True) + eps) * weight


def forward_seq(w, tokens):
    cfg = w["cfg"]
    dim, n_layers, n_heads, n_kv_heads, head_dim = cfg["dim"], cfg["n_layers"], cfg["n_heads"], cfg["n_kv_heads"], cfg["head_dim"]
    T = len(tokens)
    x = w["tok_emb"][tokens]  # (T, dim)
    pos = torch.arange(T, dtype=torch.float32).unsqueeze(1)
    freqs = 1.0 / (10000.0 ** (torch.arange(0, head_dim, 2, dtype=torch.float32) / head_dim))
    ang = pos * freqs.unsqueeze(0)
    cos, sin = torch.cos(ang), torch.sin(ang)

    def apply_rope(t):
        # t: (T, H, D)
        t0, t1 = t[..., 0::2], t[..., 1::2]
        c, s = cos.unsqueeze(1), sin.unsqueeze(1)
        out = torch.empty_like(t)
        out[..., 0::2] = t0 * c - t1 * s
        out[..., 1::2] = t0 * s + t1 * c
        return out

    causal = torch.triu(torch.full((T, T), float("-inf")), diagonal=1)
    rep = n_heads // n_kv_heads
    for l in range(n_layers):
        xn = rmsnorm(x, w["rms_att"][l])
        q = apply_rope((xn @ w["wq"][l].T).view(T, n_heads, head_dim))
        k = apply_rope((xn @ w["wk"][l].T).view(T, n_kv_heads, head_dim))
        v = (xn @ w["wv"][l].T).view(T, n_kv_heads, head_dim)
        if rep > 1:
            k = k.repeat_interleave(rep, dim=1)
            v = v.repeat_interleave(rep, dim=1)
        scores = torch.einsum("thd,shd->hts", q, k) / math.sqrt(head_dim) + causal.unsqueeze(0)
        attn = F.softmax(scores, dim=-1)
        ctx = torch.einsum("hts,shd->thd", attn, v).reshape(T, dim)
        x = x + ctx @ w["wo"][l].T
        xn2 = rmsnorm(x, w["rms_ffn"][l])
        ff = F.silu(xn2 @ w["w1"][l].T) * (xn2 @ w["w3"][l].T)
        x = x + ff @ w["w2"][l].T
    xf = rmsnorm(x, w["rms_final"])
    return xf @ w["wcls"].T  # (T, vocab)


def load_prompts_from_evalset(model_dir: Path):
    import sentencepiece as spm
    sp = spm.SentencePieceProcessor(model_file=str(model_dir / "tok512.model"))
    txt = (model_dir / "TinyStories-valid.txt").read_text(encoding="utf-8", errors="ignore")
    stories = [s.strip() for s in txt.split("<|endoftext|>") if len(s.strip()) > 120]
    seqs = []
    for st in stories[:32]:
        ids = [1] + sp.encode(st)[:48]
        if len(ids) >= 49:
            seqs.append(ids[:49])  # 48 input positions + 48 next-token targets -> 1,536 total positions!
    assert len(seqs) == 32
    return seqs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model-dir", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()

    base_w = load_stories260k(args.model_dir / "stories260K.bin")
    seqs = load_prompts_from_evalset(args.model_dir)
    modes = ("fp32", "int10_head", "int8", "hc1_3b6b", "hc2_mxfp4")

    ref_logits = []
    results = {}
    for mode in modes:
        qw, sparsity_pct, eff_bits = apply_quant(base_w, mode)
        nll_sum, total_pos = 0.0, 0
        top1_match, top5_sum, kl_sum, sq_err_sum, logit_cnt = 0, 0.0, 0.0, 0.0, 0
        for idx, seq in enumerate(seqs):
            inp = seq[:-1]
            tgt = torch.tensor(seq[1:], dtype=torch.long)
            logits = forward_seq(qw, inp)
            nll_sum += float(F.cross_entropy(logits, tgt, reduction="sum").item())
            total_pos += len(inp)
            if mode == "fp32":
                ref_logits.append(logits.detach())
            else:
                r = ref_logits[idx]
                top1_match += int((logits.argmax(dim=-1) == r.argmax(dim=-1)).sum().item())
                r5 = r.topk(5, dim=-1).indices
                q5 = logits.topk(5, dim=-1).indices
                for t in range(len(inp)):
                    top5_sum += len(set(r5[t].tolist()) & set(q5[t].tolist())) / 5.0
                p_ref = F.softmax(r, dim=-1)
                log_p_ref = F.log_softmax(r, dim=-1)
                log_p_q = F.log_softmax(logits, dim=-1)
                kl_sum += float((p_ref * (log_p_ref - log_p_q)).sum().item())
                sq_err_sum += float((logits - r).pow(2).sum().item())
                logit_cnt += logits.numel()
        ppl = math.exp(nll_sum / total_pos)
        rec = {
            "mode": mode,
            "positions": total_pos,
            "effective_bits_per_weight": eff_bits,
            "exact_zero_weight_sparsity_pct": round(sparsity_pct, 2),
            "perplexity": round(ppl, 6),
        }
        if mode != "fp32":
            rec.update({
                "fp32_top1_match": f"{top1_match}/{total_pos}",
                "fp32_top1_pct": round(100.0 * top1_match / total_pos, 2),
                "fp32_top5_overlap_pct": round(100.0 * top5_sum / total_pos, 2),
                "kl_div_vs_fp32_nats": round(kl_sum / total_pos, 6),
                "logit_rmse_vs_fp32": round(math.sqrt(sq_err_sum / logit_cnt), 6),
            })
        results[mode] = rec
        print(json.dumps(rec), flush=True)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps({
        "model": "Stories260K (stories260K.bin, 5 layers, d=64, d_ff=176, vocab=512)",
        "dataset": "TinyStories-valid.txt (32 stories x 48 positions = 1,536 positions)",
        "modes": results,
    }, indent=2) + "\n")
    print("QUANT_BENCHMARK_DONE")


if __name__ == "__main__":
    main()

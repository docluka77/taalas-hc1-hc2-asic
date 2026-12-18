"""Larger real-model RTL verification (Stories15M & SmolLM2-135M) + Quantitative HC1 Gap Analysis."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent

MODELS = [
    {
        "name": "Stories260K",
        "layers": 5, "d_model": 64, "n_heads": 8, "n_kv_heads": 4, "d_ff": 176, "vocab": 512, "ctx": 512,
        "measured_t6_die_mm2": 52.694, "measured_t6_fmax_mhz": 50.0, "measured_t6_decode_cycles": 13422,
    },
    {
        "name": "Stories15M",
        "layers": 6, "d_model": 288, "n_heads": 6, "n_kv_heads": 6, "d_ff": 768, "vocab": 32000, "ctx": 1024,
    },
    {
        "name": "SmolLM2-135M",
        "layers": 30, "d_model": 576, "n_heads": 9, "n_kv_heads": 3, "d_ff": 1536, "vocab": 49152, "ctx": 2048,
    },
    {
        "name": "Qwen2.5-0.5B",
        "layers": 24, "d_model": 896, "n_heads": 14, "n_kv_heads": 2, "d_ff": 4864, "vocab": 151936, "ctx": 2048,
    },
    {
        "name": "Llama-3.1-8B (Official HC1 Target)",
        "layers": 32, "d_model": 4096, "n_heads": 32, "n_kv_heads": 8, "d_ff": 14336, "vocab": 128256, "ctx": 2048,
        "official_hc1_tok_s": 17000.0, "official_hc1_die_mm2": 815.0, "official_hc1_node_nm": 6,
        "official_hc1_transistors_B": 53.0, "official_hc1_server_kw": 2.5,
    },
]


def model_stats(m: dict, kv_ctx_eval: int = 1024, users: int = 64):
    L, D, nh, nkv, Dff, V = m["layers"], m["d_model"], m["n_heads"], m["n_kv_heads"], m["d_ff"], m["vocab"]
    hd = D // nh
    kv_dim = nkv * hd
    layer_params = (D * D) + (kv_dim * D) + (kv_dim * D) + (D * D) + 3 * (D * Dff)
    embed_params = V * D  # tied or untied; Llama 3.1 8B is untied (embed + lm_head)
    lm_head_params = V * D
    total_params = L * layer_params + embed_params + lm_head_params
    macs_proj_per_tok = L * layer_params + lm_head_params
    macs_attn_per_tok = L * 2 * D * kv_ctx_eval  # Q*K + P*V at context kv_ctx_eval
    total_macs_per_tok = macs_proj_per_tok + macs_attn_per_tok

    # Storage requirements (bytes)
    weight_bytes_int8 = total_params
    weight_bytes_hc1_3p5b = int(math.ceil(total_params * 3.5 / 8.0))  # Taalas HC1 ~3.5b effective (3b base + sparse 6b)
    kv_bytes_int4_1u = L * 2 * kv_dim * kv_ctx_eval // 2
    kv_bytes_int4_64u = kv_bytes_int4_1u * users

    # Requirements to sustain 17,000 tok/s per user (58.82 us/token!)
    target_tps = 17000.0
    req_tmac_s = (total_macs_per_tok * target_tps) / 1e12
    req_weight_bw_int8_tbs = (weight_bytes_int8 * target_tps) / 1e12
    req_weight_bw_3p5b_tbs = (weight_bytes_hc1_3p5b * target_tps) / 1e12
    req_kv_bw_int4_gbs = (kv_bytes_int4_1u * target_tps) / 1e9

    # SG13G2 130nm SRAM vs TSMC N6 6nm area projection anchored on real IHP SG13G2 4096x16 macro (8 KB = ~0.35 mm2 -> 43.75 mm2/MB)
    sg13_sram_mm2_per_mb = 43.75
    n6_sram_mm2_per_mb = 0.22       # TSMC N6 HD 6T SRAM ~0.021 um2/bit -> ~0.18-0.22 mm2/MB incl periphery
    n6_maskrom_mm2_per_mb = 0.055   # Taalas 2-mask shared-connection ROM Recall cell (~4x denser than 6T SRAM!)
    est_sg13_sram_die_mm2 = (weight_bytes_int8 / (1024 * 1024)) * sg13_sram_mm2_per_mb
    est_n6_sram_die_mm2 = (weight_bytes_hc1_3p5b / (1024 * 1024)) * n6_sram_mm2_per_mb
    est_n6_maskrom_die_mm2 = (weight_bytes_hc1_3p5b / (1024 * 1024)) * n6_maskrom_mm2_per_mb

    # Required MAC array parallelism at 50 MHz (SG13G2) vs 1.25 GHz (N6) for 17k tok/s
    req_macs_50mhz = int(math.ceil(total_macs_per_tok * target_tps / 50e6))
    req_macs_1250mhz = int(math.ceil(total_macs_per_tok * target_tps / 1.25e9))

    return {
        "name": m["name"],
        "layers": L, "d_model": D, "n_heads": nh, "n_kv_heads": nkv, "d_ff": Dff, "vocab": V,
        "total_params_M": round(total_params / 1e6, 3),
        "layer_params_M": round(layer_params / 1e6, 3),
        "macs_per_token_M": round(total_macs_per_tok / 1e6, 3),
        "weight_int8_MB": round(weight_bytes_int8 / (1024 * 1024), 2),
        "weight_hc1_3p5b_MB": round(weight_bytes_hc1_3p5b / (1024 * 1024), 2),
        "kv_int4_1user_1k_MB": round(kv_bytes_int4_1u / (1024 * 1024), 3),
        "kv_int4_64user_1k_MB": round(kv_bytes_int4_64u / (1024 * 1024), 2),
        "for_17k_tps_tmac_s": round(req_tmac_s, 3),
        "for_17k_tps_weight_bw_int8_TBs": round(req_weight_bw_int8_tbs, 2),
        "for_17k_tps_weight_bw_3p5b_TBs": round(req_weight_bw_3p5b_tbs, 2),
        "for_17k_tps_kv_bw_int4_GBs": round(req_kv_bw_int4_gbs, 2),
        "req_parallel_macs_at_50mhz": req_macs_50mhz,
        "req_parallel_macs_at_1250mhz": req_macs_1250mhz,
        "est_sg13_130nm_sram_mm2": round(est_sg13_sram_die_mm2, 1),
        "est_n6_6nm_sram_3p5b_mm2": round(est_n6_sram_die_mm2, 1),
        "est_n6_6nm_maskrom_3p5b_mm2": round(est_n6_maskrom_die_mm2, 1),
    }


def run_vcs_scaled(out_dir: Path):
    configs = [
        ("stories15m_r4",  288, 6, 6, 768,  4),
        ("stories15m_r16", 288, 6, 6, 768, 16),
        ("smollm135m_r16", 576, 9, 3, 1536, 16),
    ]
    rtl_results = []
    for tag, d_m, nh, nkv, d_ff, mr in configs:
        d = out_dir / tag
        d.mkdir(parents=True, exist_ok=True)
        cmd = [
            "vcs", "-full64", "-sverilog", "-timescale=1ns/1ps",
            "-cc", os.environ.get("VCS_CC", "/usr/bin/gcc"),
            "-cpp", os.environ.get("VCS_CXX", "/usr/bin/g++"),
            f"+define+SC_D_MODEL={d_m}", f"+define+SC_N_HEADS={nh}",
            f"+define+SC_N_KV_HEADS={nkv}", f"+define+SC_D_FF={d_ff}",
            f"+define+SC_MAC_ROWS={mr}",
            "-top", "tb_scaled_layer", "-o", str(d / "simv"),
            str(HERE / "taalas_scaled_transformer_layer.sv"),
            str(HERE / "tb_scaled_layer.sv"),
        ]
        with (d / "compile.log").open("w") as f:
            subprocess.run(cmd, cwd=d, stdout=f, stderr=subprocess.STDOUT, check=True)
        with (d / "sim.log").open("w") as f:
            subprocess.run([str(d / "simv")], cwd=d, stdout=f, stderr=subprocess.STDOUT, check=True)
        txt = (d / "sim.log").read_text()
        m = re.search(r"SCALED_LAYER_PASS d_model=(\d+) kv_dim=(\d+) d_ff=(\d+) mac_rows=(\d+) rows=(\d+) macs=(\d+) cycles=(\d+)", txt)
        assert m, f"Missing PASS line in {d}/sim.log"
        rtl_results.append({
            "tag": tag, "d_model": int(m.group(1)), "kv_dim": int(m.group(2)),
            "d_ff": int(m.group(3)), "mac_rows": int(m.group(4)),
            "rows_verified": int(m.group(5)), "macs_verified": int(m.group(6)),
            "layer_cycles": int(m.group(7)),
        })
        print(f"VCS SCALED PASS {tag}: rows={m.group(5)} macs={m.group(6)} layer_cycles={m.group(7)}", flush=True)
    return rtl_results


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)

    rtl_res = run_vcs_scaled(out / "vcs")
    scaling_table = [model_stats(m) for m in MODELS]
    report = {
        "vcs_larger_model_layer_verification": rtl_res,
        "model_scaling_and_hc1_gap_analysis": scaling_table,
        "current_stories260k_t6_vs_hc1_ratios": {
            "params_ratio": round(8030.0 / 0.260, 1),
            "macs_per_token_ratio": round(scaling_table[-1]["macs_per_token_M"] / scaling_table[0]["macs_per_token_M"], 1),
            "throughput_ratio_50mhz_to_17k": round(17000.0 / (50e6 / 13422.0), 2),
            "node_linear_shrink_130nm_to_6nm": round(130.0 / 6.0, 2),
            "current_mac_lanes_stories260k": 64,
            "required_mac_lanes_llama8b_at_1250mhz_17k": scaling_table[-1]["req_parallel_macs_at_1250mhz"],
            "parallelism_gap_vs_stories260k": round(scaling_table[-1]["req_parallel_macs_at_1250mhz"] / 64.0, 1),
        },
    }
    (out / "scaling_analysis.json").write_text(json.dumps(report, indent=2) + "\n")
    print("SCALING_ANALYSIS_DONE")


if __name__ == "__main__":
    main()

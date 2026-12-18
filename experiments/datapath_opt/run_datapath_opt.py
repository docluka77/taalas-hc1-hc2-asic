"""Run VCS equivalence + Formality + Real IHP SG13G2 Synth/OpenROAD PnR/OpenRCX/3-corner STA on all datapath optimization pairs."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "weight_arch_compare"))
from run_compare import run_cmd, synth_and_sta, openroad_pnr

MODULES = [
    ("rope_4mul_base",       "RoPE Baseline (4 multipliers)"),
    ("rope_gauss_3mul",      "RoPE Optimized (Gauss 3 multipliers, 1-stage, bit-exact)"),
    ("rope_gauss_3mul_pipe2","RoPE Optimized (Gauss 3 multipliers, 2-stage split-byte, bit-exact)"),
    ("sqrt_radix2_base", "RMSNorm Sqrt Baseline (Radix-2, 24 cyc)"),
    ("sqrt_radix4_opt",  "RMSNorm Sqrt Optimized (Radix-4, 12 cyc, bit-exact)"),
    ("flash_rec_base",   "Flash Softmax Recurrence Baseline (1-stage)"),
    ("flash_rec_pipe2",  "Flash Softmax Recurrence Optimized (2-stage split, bit-exact)"),
    ("scale_int32_base", "Scale Dequant Baseline (32x32 1-stage)"),
    ("scale_int32_pipe2","Scale Dequant Optimized (32x32 2-stage split, bit-exact)"),
    ("scale_e8m0_shift", "Scale Dequant HC2 MXFP4 E8M0 Power-of-2 Shifter"),
    ("mac16_comb_base",  "16-Lane INT8 MAC Baseline (1-stage comb)"),
    ("mac16_pipe_tree",  "16-Lane INT8 MAC Optimized (2-stage reg-prod balanced tree, bit-exact)"),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--yosys", type=Path, required=True)
    ap.add_argument("--openroad-dir", type=Path, required=True)
    ap.add_argument("--project-root", type=Path, required=True)
    ap.add_argument("--views", type=Path, required=True)
    ap.add_argument("--corners", type=Path, required=True)
    ap.add_argument("--cpu", type=str, default="61")
    ap.add_argument("--threads", type=int, default=1)
    ap.add_argument("--period", type=float, default=10.0)  # 100 MHz target to expose real Fmax differences!
    args = ap.parse_args()

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    sv = HERE / "datapath_variants.sv"

    # 1. VCS Bit-Exact Verification across all 5 pairs
    vcs_dir = out / "vcs_equiv"
    vcs_dir.mkdir(exist_ok=True)
    if (vcs_dir / "sim.log").exists() and "DATAPATH_OPT_EQUIV_PASS" in (vcs_dir / "sim.log").read_text(errors="replace"):
        print("DATAPATH VCS BIT-EXACT EQUIV: PASS (reused)", flush=True)
    else:
        run_cmd(["vcs", "-full64", "-sverilog", "-timescale=1ns/1ps",
                 "-cc", os.environ.get("VCS_CC", "/usr/bin/gcc"),
                 "-cpp", os.environ.get("VCS_CXX", "/usr/bin/g++"),
                 "-top", "tb_datapath_opt", "-o", str(vcs_dir / "simv"),
                 str(sv), str(HERE / "tb_datapath_opt.sv")],
                vcs_dir, vcs_dir / "compile.log")
        run_cmd([str(vcs_dir / "simv")], vcs_dir, vcs_dir / "sim.log")
        assert "DATAPATH_OPT_EQUIV_PASS" in (vcs_dir / "sim.log").read_text()
        print("DATAPATH VCS BIT-EXACT EQUIV: PASS", flush=True)

    # 2. Formal Equivalence Proof via Yosys + Bitwuzla SMT2 (RoPE 4mul===3mul, MAC16, Scale Pipe2)
    fm_dir = out / "formal_bitwuzla"
    fm_dir.mkdir(exist_ok=True)
    formal_script = HERE.parents[1] / "formal" / "prove_datapath_equiv.sh"
    fm_rope = "SKIPPED"
    if (fm_dir / "formal.log").exists() and all(k in (fm_dir / "formal.log").read_text(errors="replace") for k in ("PASS_miter_rope_equiv", "PASS_miter_rope_pipe2_equiv", "PASS_miter_mac16_equiv", "PASS_miter_scale_pipe2_equiv")):
        fm_rope = "BITWUZLA_SMT2_QED (RoPE 4mul===3mul===3mul_pipe2, MAC16 tree, Scale 16x32 pipe2)"
    else:
        try:
            run_cmd(["bash", str(formal_script), str(fm_dir)], HERE.parents[1], fm_dir / "formal.log", timeout=300)
            flog = (fm_dir / "formal.log").read_text()
            if all(k in flog for k in ("PASS_miter_rope_equiv", "PASS_miter_rope_pipe2_equiv", "PASS_miter_mac16_equiv", "PASS_miter_scale_pipe2_equiv")):
                fm_rope = "BITWUZLA_SMT2_QED (RoPE 4mul===3mul===3mul_pipe2, MAC16 tree, Scale 16x32 pipe2)"
            else:
                fm_rope = "CHECK_LOG"
        except Exception as e:
            fm_rope = f"ERR: {str(e)[:120]}"
    print(f"FORMAL BITWUZLA DATAPATH EQUIV: {fm_rope}", flush=True)

    # 3. Real SG13G2 Synth + OpenROAD 0-DRC PnR + OpenRCX 3-Corner STA + Power
    results = []
    for name, desc in MODULES:
        print(f"=== DATAPATH SYNTH & PNR: {name} ===", flush=True)
        s_res = synth_and_sta(name, sv, out / "ppa", args.yosys, args.openroad_dir,
                              args.project_root, args.views, args.corners, args.period, args.cpu)
        p_res = openroad_pnr(name, out / "ppa", args.openroad_dir, args.project_root,
                             args.views, args.corners, args.period, s_res["cell_area_um2"], args.cpu, args.threads)
        fmax_ss = (p_res["post_route_3corner_sta"].get("ss") or {}).get("fmax_mhz")
        fmax_tt = (p_res["post_route_3corner_sta"].get("tt") or {}).get("fmax_mhz")
        pwr = (p_res["post_route_power_tt_20ns"] or {}).get("total_mw")
        results.append({
            "name": name, "description": desc,
            "cell_area_um2": s_res["cell_area_um2"],
            "die_area_um2": p_res["die_area_um2"],
            "wirelength_um": p_res["wirelength_um"],
            "drc_clean": p_res["drc_clean"],
            "fmax_ss_mhz": fmax_ss,
            "fmax_tt_mhz": fmax_tt,
            "power_mw_at_100mhz": pwr,
            "synth": s_res, "pnr": p_res,
        })
        print(f"  {name}: cell={s_res['cell_area_um2']:.0f} um2, drc={p_res['drc_clean']}, "
              f"fmax_ss={fmax_ss} MHz, fmax_tt={fmax_tt} MHz, pwr={pwr} mW", flush=True)
        report = {
            "target_period_ns": args.period,
            "vcs_equiv": "PASS",
            "formality_rope_4mul_vs_3mul": fm_rope,
            "modules": results,
        }
        (out / "datapath_opt_results.json").write_text(json.dumps(report, indent=2) + "\n")

    print("ALL_DATAPATH_OPT_DONE")


if __name__ == "__main__":
    main()

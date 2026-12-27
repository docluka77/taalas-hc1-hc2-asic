# Open ASAP7 7nm FinFET Physical Implementation & Signoff Flow

For the **three-clock 77-SRAM SoC**, see the [mapped design and GPL report](../../docs/taalas_soc77_20261227.md), [SoC build sequence](../../docs/taalas_soc_map_20261224.md#build), [index regression](test_soc_indices.py) and [physical stage driver](soc_stage.py). The driver checks the parent database, top, source and physical inputs before starting each stage.

For the specialized controller at 600 ps, use the [native driver](run_mb600.sh), [report and instructions](../../docs/taalas_mb600_20261223.md), [receipt](../../results/taalas_20261223_mb600.json) and [evidence checks](test_mb600.py). The original MBIST run below is the comparison baseline.

Use the [post-DRT driver](run_post.py) with the original detailed-route receipt. The [MBIST validation and commands](../../docs/taalas_post_route_20261223.md) describe extracted timing, VCS, Formality, direct VCD activity and PDNSim. The [negative tests](test_post_guards.py) use private copies of the reports.

After a successful full-netlist floorplan, use the [staged OpenROAD driver](run_stages.py), [Tcl entry point](stories_stage.tcl) and [run instructions](../../docs/taalas_staged_route_20261223.md). Stages have independent processes and receipts. See the [replay checks](test_stage_guards.py) for the failure cases.

For the current Stories260K INT10 run, see the [macro placement and independent corner checks](../../docs/taalas_macro_preflight_20261223.md) and [machine-readable receipt](../../results/taalas_20261223_macro_preflight.json). Use one OpenROAD process per timing corner. The macro fixture cannot generate a full-design checkpoint.

This directory documents the reproducible **open ASAP7 7nm FinFET** (`RVT 7.5-track`, `asap7sc7p5t_28_R_1x`) physical implementation and hardened signoff flow used alongside our foundry-tapeout-ready **IHP SG13G2 130nm** flow.

> **No PDK files are committed to this repository.** All Liberty (`.lib`), LEF (`.lef`), Verilog timing/behavioral models, RC extraction rules, and `fakeram` macros are fetched directly from the official open-source [OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts) repository (`flow/platforms/asap7`, BSD/Apache-2.0).

---

## 1. Fetching the Official Open ASAP7 7nm PDK

```bash
git clone --depth 1 --filter=blob:none --sparse \
  https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts.git orfs_asap7
cd orfs_asap7
git sparse-checkout set flow/platforms/asap7
```

Reference commit pinned during our 2026-12-20 signoff campaign:
- `The-OpenROAD-Project/OpenROAD-flow-scripts` @ `67451f6d240b9b2f66367c4e80b6fbc99d8d62b9`
- Standard-cell corners used (5 NLDM libraries per corner):
  - **SS**: `0.63 V / 100 °C` (`*RVT_SS_nldm_*.lib`)
  - **TT**: `0.70 V / 25 °C` (`*RVT_TT_nldm_*.lib`)
  - **FF**: `0.77 V / 0 °C` (`*RVT_FF_nldm_*.lib`, using `asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib`)
- Official 7nm `fakeram` SRAM macros used by `taalas_stories_sram.sv` under `-DTAALAS_STORIES_ASAP7`:
  - `fakeram_2048x128` (`66.50 × 166.60 µm`, 17 instances: weights, KV depth-0, RoPE phases)
  - `fakeram7_2048x39` (`20.33 × 166.60 µm`, 20 instances: embeddings, row scales, RMSNorm gamma, SiLU/sigmoid LUT)
  - `fakeram_512x128` (`66.50 × 42.00 µm`, 8 instances: KV depth-1)
  - `fakeram7_256x32` (`8.36 × 42.00 µm`, 8 instances: INT10 LM-head high planes)
  - Total for full-chip 5-layer `Stories260K` INT10 (`MAC_ROWS=4, HEAD_BITS=10`): **53 macros (`0.2812 mm²`)**, down from 118 macros (`~40.2 mm²`) in 130nm SG13G2 (**143× SRAM silicon shrink**).

---

## 2. Critical Bug Caught & Fixed: Yosys `dfflibmap` Polarity Swap on `DFFASRHQNx1_ASAP7_75t_R`

During initial ASAP7 bring-up of `taalas_c2c_link_trainer`, our mandatory **3-corner real-SDF gate simulation + Zero-Waiver Synopsys Formality** gate caught a severe Yosys 0.53 mapping defect:

- In ASAP7 Liberty, `DFFASRHQNx1_ASAP7_75t_R` models an inverting internal storage node `ff(IQN, IQNN)` with `next_state: !D`, `clear: !SETN`, `preset: !RESETN`, and `pin(QN): IQN`.
- Yosys `dfflibmap` swapped `SETN` and `RESETN` when mapping active-low async-reset flip-flops (`$_DFF_PN0_`), driving `RESETN=rst_n, SETN=1'b1` instead of `SETN=rst_n, RESETN=1'b1`, which caused every async-reset register to reset to `1` instead of `0`.

**Permanent Fix**: [`asap7_dff_techmap.v`](./asap7_dff_techmap.v) replaces `dfflibmap` with:

```tcl
dfflegalize -cell $_DFF_P_ 01 -cell $_DFF_N_ 01 -cell $_DFF_PN0_ 01 \
            -cell $_DFF_PN1_ 01 -cell $_DFFSR_PNN_ 01
techmap -map pnr/asap7/asap7_dff_techmap.v
opt_clean -purge
```

Because `asap7_dff_techmap.v` inserts gate-level `$_NOT_` on the `D` input before ABC, ABC absorbs the inversion into upstream combinational cones with zero Q-side inverter penalty, non-inverted `Q` polarity, and **100% automatic Zero-Waiver Synopsys Formality equivalence directly from RTL to post-route `routed.v`** (e.g., `1,888 / 1,888` on `taalas_c2c_link_trainer` and `208 / 208` on `taalas_sram_mbist_ctrl`).

---

## 3. Hardened Signoff Gate Standards

Every ASAP7 7nm block is gated by the same strict, zero-shortcut physical verification standards established in our 130nm SG13G2 campaign:

1. **Multi-Corner OCV STA**: 3 corners (`SS 0.63V/100°C`, `TT 0.70V/25°C`, `FF 0.77V/0°C`), `0.95 / 1.05` OCV derates, `35 ps` setup / `15 ps` hold uncertainty, authentic `M2–M7` ASAP7 routing capacities (no capacity inflation), OpenRCX `rcx_patterns.rules` SPEF extraction.
2. **Hardened Physical Closure**: Official `M1/M2/M5/M6` (+ `M4–M5` macro `CORE_macro_grid_1`) PDN with `check_power_grid` VDD/VSS verification, `TAPCELL` + `DECAP` + `FILLER` insertion, and **0 detailed-route DRC violations** (`drc.rpt = 0 bytes`).
3. **Real 100fs SDF Timing GLS**: Synopsys VCS compiled with `-timescale=1ns/100fs -negdelay +sdfverbose` (real `specify` + `$setuphold` + `$recrem` checks ON; deduplicated ASAP7 RVT timing model from official PDK `.v` files) across FF, TT, and SS corners.
4. **100%-Netlist Real-SDF VCD Power & PDNSim IR/EM**: Real post-route SDF simulation VCD parsed across every internal net and annotated onto all internal driver pins + primary ports (`set_power_activity -pins` + `read_vcd`), driving `analyze_power_grid -enable_em` on both `VDD` (`0.70V`) and `VSS` (`0.0V`). We explicitly distinguish real-SDF VCD power from OpenSTA vectorless defaults.
5. **Zero-Waiver Formality LEC**: Synopsys Formality with `0` waivers and `0` `set_user_match` overrides.

---

## 4. Honest Predictive-PDK Scope Note

ASAP7 is an **open predictive 7nm FinFET PDK** (ASU + Arm) with abstract black-box `fakeram` SRAM views (single nominal `0.70V / 25°C` Liberty corner, M4 pin/power LEF abstracts) and no foundry signoff DRC/LVS/antenna deck. It provides realistic GHz-class 7nm FinFET area, frequency, energy-per-MAC, and macro-floorplan closure, **complementing rather than replacing** our foundry-tapeout-ready IHP SG13G2 130nm physical signoff (which uses real foundry SRAMs, 3-corner SRAM Liberty, and foundry antenna/DRC rules).

See [`docs/taalas_asap7_7nm_physical_signoff_20261220.md`](../../docs/taalas_asap7_7nm_physical_signoff_20261220.md) and [`results/taalas_20261220_asap7_7nm_signoff.json`](../../results/taalas_20261220_asap7_7nm_signoff.json) for the complete verified metrics across all 6 ASAP7 7nm targets.

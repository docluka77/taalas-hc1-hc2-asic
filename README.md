# Taalas HC1 & HC2 — Model-Specific AI Accelerator ASIC

[![SystemVerilog RTL](https://img.shields.io/badge/SystemVerilog_RTL-38_Modules_(33_v3_%2B_5_HC2)-0066cc?style=for-the-badge)](rtl_v3/)
[![Real Model RTL](https://img.shields.io/badge/Stories260K_INT8%2FINT10-1,146,880_Logits_%7C_0_Bit_Errors-2ea44f?style=for-the-badge)](docs/taalas_engineering_closure_20261218.md)
[![Commercial SoC Signoff](https://img.shields.io/badge/Commercial_SoC_X--Prop-93.1%25_Line_Cov_%7C_35%2F35_CSR_HIL-2ea44f?style=for-the-badge)](docs/taalas_commercial_readiness_audit_20261219.md)
[![Formal & DFT LEC](https://img.shields.io/badge/Bitwuzla_%2B_DC_DFT_%2B_Formality-100%25_Scan_%7C_0_Waivers-8a2be2?style=for-the-badge)](results/taalas_20261219_commercial_readiness.json)
[![IHP SG13G2 130nm](https://img.shields.io/badge/IHP_SG13G2_130nm-21_0--DRC_Blocks_%7C_1.324_pJ%2FMAC-ff6f00?style=for-the-badge)](results/taalas_20261218_weight_arch_sg13g2.json)
[![Open ASAP7 7nm](https://img.shields.io/badge/ASAP7_7nm_FinFET-5_0--DRC_Blocks_%7C_58.7_fJ%2FMAC_(34.1_TOPS%2FW)-00897b?style=for-the-badge)](results/taalas_20261220_asap7_7nm_signoff.json)
[![License: MIT](https://img.shields.io/badge/License-MIT-37474f?style=for-the-badge)](LICENSE)

An independent, engineering-first open-source hardware reproduction of the **Taalas HC1** and **HC2** model-specific Transformer inference architecture — spanning **38 synthesizable SystemVerilog modules**, bit-exact real pretrained LLM execution (`Stories260K` INT8/INT10), a multi-clock commercial-grade SoC wrapper (AXI4-Lite, AXI4-Stream DMA + CRC-32/SECDED, March C- MBIST on real SRAM macros, IEEE 1149.1 JTAG TAP, Watchdog, foundry/7nm ICG, closed-loop DVFS/PVT), full-scale `64-user × 32-layer × 4-die × 1,024-depth` verification, unbounded Bitwuzla formal proofs, Synopsys DC DFT scan synthesis + zero-waiver Formality LEC, dual-node **IHP SG13G2 130nm (foundry)** & **Open ASAP7 7nm FinFET (predictive)** hardened physical implementation (`58.7 fJ/MAC` / `34.1 TOPS/W` real-SDF VCD), and a complete host C/Python HAL stack (`sw/`).

**24 December 2026 · ASAP7 implementation queue.** The 53-macro INT10 decoder mapped to 964,513 cells. The [77-macro SoC flow](docs/taalas_soc_map_20261224.md) uses the same DFF techmap and light ABC script, verifies macro names and gates each OpenROAD handoff on the preceding artifacts. The [snapshot](results/taalas_20261224_soc_map.json) distinguishes queued stages from measured results. Full-chip routing and signoff remain open.

**23 December 2026 · 77-macro ASAP7 SoC.** The [MBIST and floorplan report](docs/taalas_soc77_20261223.md) and [placement diagram](docs/taalas_soc77_20261223.svg) cover 61 ECC-enabled compute SRAMs and 16 dedicated MBIST macros. VCS checked both full-depth March sweeps and T1–T8 inference. OpenROAD verified the [macro coordinates](pnr/asap7/soc_macros.tsv) and [three-clock constraints](pnr/asap7/soc.sdc) on a geometry fixture across three RVT corners. The [receipt](results/taalas_20261223_soc77.json) includes negative reset removal slack on the probe flops. Actual mapped SoC timing and physical signoff remain open.

**23 December 2026 · ASAP7 INT10 front end and SoC verification.** [DC elaboration and VCS results](docs/taalas_commercial_front_20261223.md) cover all 53 baseline SRAM interfaces and all 61 ECC-enabled compute SRAM paths. VCS matched 4,096 decoder logits, passed T1 through T8 on the three-clock SoC and delivered 96 of 96 C2C frames. The [receipt](results/taalas_20261223_commercial_front.json) records the missing Library Compiler and the unmapped DC checkpoint. Full-chip scan insertion and post-route signoff remain open.

**23 December 2026 · MBIST at 600 ps.** The [specialized controller](docs/taalas_mb600_20261223.md) reached zero DRT markers, positive setup, hold, recovery and removal across SS/TT/FF, and 247/247 Formality points. All three VCS 100 fs runs passed with one rounding warning per compile. The same SDF passed at 1 fs without warnings. [Timing, negative controls and TT VCD power](results/taalas_20261223_mb600.json) cover the predictive ASAP7 block.

**23 December 2026 · Original MBIST baseline.** The [extracted timing and power report](docs/taalas_post_route_20261223.md) and [receipt](results/taalas_20261223_post_route.json) cover the routed controller. Formality passed 208 points. That baseline missed SS setup, hold and removal and TT removal. Stories260K is awaiting the routed checkpoint.

**23 December 2026 · Staged route.** The [post-PDN flow](docs/taalas_staged_route_20261223.md) verifies independent GPL, CTS, GRT, corner estimates and DRT handoffs. The [receipt](results/taalas_20261223_staged_route.json) separates the small MBIST regression from the pending Stories260K run.

**23 December 2026 · P1 physical preflight.** The [53-macro check](docs/taalas_macro_preflight_20261223.md) and [run receipt](results/taalas_20261223_macro_preflight.json) cover 9,174 aligned M4 signal pins, a failing legacy placement control and separate SS/TT/FF diagnostic paths. Whole-chip mapping was pending at this snapshot.

**22 December 2026 · rgsver update.** The [server bring-up report](docs/taalas_rgsver_bringup_20261222.md) and [JSON receipt](results/taalas_20261222_rgsver_bringup.json) cover a scale-SRAM stall fix, all 4,096 INT10 logits checked under backpressure and live T1–T8 SoC simulation. The SG13G2 timing models reported 4,966,144 hold events. Full-chip timing remains open. Legacy Nangate45 flows now use an [external, checksum-pinned library](synth/lib/README.md).

> [!IMPORTANT]
> **Honest Engineering Scope & Verification Boundaries**
> - **What IS proven in this repository**: Bit-exact end-to-end Transformer inference on a real pretrained checkpoint (`Stories260K` INT8/INT10, `0` bit errors across `1,146,880` logits), multi-clock commercial SoC RTL verified under VCS X-Prop (`tmerge`) on real IHP SG13G2 SRAM/ICG behavioral macros, `64u × 32L × 4-Die × 1,024-depth` live Attention Sink wrap + SECDED fault retirement, zero-shortcut Bitwuzla formal proofs, Synopsys DC 100% DFT scan insertion + zero-waiver Formality, hardened **IHP SG13G2 130nm** (`21` `0`-DRC blocks, `1.324 pJ/MAC` 49k-pin real-SDF VCD) and **Open ASAP7 7nm FinFET** (`5` `0`-DRC blocks, `58.7 fJ/MAC` / `34.1 TOPS/W` 41.7k-pin real-SDF VCD, 3-corner 100fs SDF GLS `0` active viols, plus `1.1664 mm²` / `0.4221 mm²`-active 53-`fakeram` full-chip `Stories260K` GRT + `1.064M`-gate real-model VCS inference), and live HIL software bring-up.
> - **What is NOT claimed**: This repository does **not** reproduce full **Llama-3.1-8B** at **17,000 tok/s** on TSMC N6 (`815 mm²`, `53B` transistors), does **not** include proprietary foundry analog IP (PLLs, 112G PAM4 SerDes / UCIe / PCIe PHYs, ESD IO rings) or commercial/open PDK files in Git, treats **ASAP7 7nm** honestly as an academic predictive PDK (single-corner `0.70V` `fakeram` black boxes, no foundry Calibre/Pegasus deck) complementing foundry SG13G2 130nm, and both full-chip `Stories260K` prototypes (`52.694 mm²` 130nm `T6` and `0.4221 mm²` 7nm ASAP7) are GRT-closed checkpoints pending multi-day full-chip DRT extraction. See [Section 5](#5-official-taalas-hc1--hc2-comparison--commercial-readiness-boundaries) for exact quantitative gaps.

---

## Table of Contents

1. [System Architecture](#1-system-architecture)
   - [1.1 Four-Tier Hardware Hierarchy](#11-four-tier-hardware-hierarchy)
   - [1.2 Why Hardwired Weights (`WO2025217724A1`) Beat Programmable 6T SRAM](#12-why-hardwired-weights-wo2025217724a1-beat-programmable-6t-sram)
   - [1.3 Complete RTL Module Inventory (All 38 SystemVerilog Modules)](#13-complete-rtl-module-inventory-all-38-systemverilog-modules)
   - [1.4 Architecture & Historical Floorplan Gallery](#14-architecture--historical-floorplan-gallery)
2. [Real-Model End-to-End Verification (`Stories260K` INT8 / INT10)](#2-real-model-end-to-end-verification-stories260k-int8--int10)
3. [Commercial SoC, Full-Scale Multi-Die UVM, Formal & DFT Signoff](#3-commercial-soc-full-scale-multi-die-uvm-formal--dft-signoff)
4. [Dual-Node Physical Implementation: IHP SG13G2 130nm & Open ASAP7 7nm FinFET](#4-dual-node-physical-implementation-ihp-sg13g2-130nm--open-asap7-7nm-finfet)
5. [Official Taalas HC1 / HC2 Comparison & Commercial-Readiness Boundaries](#5-official-taalas-hc1--hc2-comparison--commercial-readiness-boundaries)
6. [Host Software Stack (`sw/`) & Reproducible Quickstart](#6-host-software-stack-sw--reproducible-quickstart)
7. [Repository Directory Map & Documentation Index](#7-repository-directory-map--documentation-index)
8. [License](#8-license)

---

## 1. System Architecture

### 1.1 Four-Tier Hardware Hierarchy

The codebase is organized into **four complementary architectural tiers** that cleanly decouple real-model silicon bring-up, commercial SoC integration, Taalas HC1 hardwired reticle physics, and Taalas HC2 multi-die scaling:

```mermaid
flowchart TB
    subgraph HOST["Host / SoC Boundary (host_clk_i & jtag_tck_i)"]
        SW["sw/ Host Stack (taalas_regs.h + taalas_driver.py + TALA CRC-32 Packer)"]
        AXI_L["AXI4-Lite Slave (35 CSRs 0x00-0x88, AW/W Decoupled, SLVERR)"]
        AXI_S["128-bit AXI4-Stream Weight DMA (Dual 72/64 SECDED + IEEE CRC-32)"]
        JTAG["IEEE 1149.1 JTAG TAP (IDCODE 0x154A154B, MBIST_CTRL, CSR_ACCESS)"]
    end

    subgraph SOC["Commercial SoC Shell — taalas_stories260k_soc_top.sv (3 Async Clocks)"]
        CDC["5x Gray Async CDC FIFOs + Toggle-Handshake MCP Bridges + Reset Sync (DFT Bypass)"]
        MBIST["March C- + Bit-Mask SRAM MBIST (Drives Real SG13G2 _bm_bist Macros)"]
        WDT["Hardware Watchdog (Auto Glitch-Free Soft Reset & Hang Recovery)"]
        DVFS["M19 Closed-Loop DVFS / PVT Governor + Real sg13g2_lgcp_1 ICG"]
    end

    subgraph CORE["Tier 1: Real-Model Transformer Silicon — taalas_stories260k_top.sv (core_clk_i)"]
        EMB["Token Embedding SRAM"] --> LYR["5x Transformer Layers (RMSNorm -> QKV MAC4 -> RoPE -> 4-Group Flash Decode -> SwiGLU)"]
        LYR <--> KV["4-Group KV Cache SRAM (OPT_KV_ECC=1: 18x16b SG13G2 Inline 72/64 SECDED)"]
        LYR --> LMH["INT8 / INT10 LM Head + Scaled ArgMax / 4-Mode Sampler"]
    end

    subgraph RETICLE["Tier 3 & 4: Taalas HC1 32-Layer Reticle & HC2 Multi-Die Cluster"]
        HC1["HC1 32-Layer Reticle (M01-M19): WO2025217724A1 Hardwired 3b+6b CSE + 64u x 1024 KV Ring + Wave Clock Gating"]
        HC2["HC2 4-Die Cluster (H1-H4 + C2C Link Trainer): Disaggregated 3D-SRAM + MLA 8:1 KV + MXFP4 E8M0 + MoE + UCIe LTSSM/LLR"]
    end

    SW --> AXI_L
    SW --> AXI_S
    AXI_L --> CDC
    AXI_S --> CDC
    JTAG --> CDC
    CDC --> CORE
    MBIST --> KV
    WDT --> CDC
    DVFS --> CORE
    CORE -. "Architectural Scaling Path (260K -> 8B)" .-> HC1
    HC1 -. "Disaggregated KV & Multi-Die C2C" .-> HC2
```

| Architectural Tier | Top-Level RTL | Architectural Role | Primary Verification Anchor |
|---|---|---|---|
| **Tier 1 — Real-Model Decoder Core** | [`rtl_v3/taalas_stories260k_top.sv`](rtl_v3/taalas_stories260k_top.sv) | Complete 5-layer real Transformer (`d=64`, `d_ff=176`, `V=512`, `L=512`, 4-row parallel MAC, pipelined RoPE, 4-group Flash Decode, INT8/INT10 LM head, 118 SG13G2 SRAM macros, optional `OPT_SQRT_RADIX4` & `OPT_KV_ECC`) | `2,240` pos / `1,146,880` logits bit-exact vs PyTorch FP32/fixed-point; `52.694 mm²` IHP SG13G2 `T6` full-top |
| **Tier 2 — Commercial Multi-Clock SoC** | [`rtl_v3/taalas_stories260k_soc_top.sv`](rtl_v3/taalas_stories260k_soc_top.sv) | Production SoC shell wrapping Tier 1 with 3 async clocks (`host`, `core`, `jtag`), AXI4-Lite/Stream, CRC-32/SECDED DMA, inline KV SECDED, March C- MBIST, JTAG TAP, Watchdog, foundry ICG, and closed-loop DVFS/PVT | VCS X-Prop (`tmerge`) + `urg` `93.10%` line cov on real SG13G2 SRAM/ICG + `35/35` CSR live HIL bring-up |
| **Tier 3 — HC1 32-Layer Reticle & Hardwired Core** | [`rtl_v3/taalas_hc1_32layer_reticle_top.sv`](rtl_v3/taalas_hc1_32layer_reticle_top.sv) & [`experiments/weight_arch_compare/`](experiments/weight_arch_compare/) | 32-layer spatial token ring (`64u × 1,024` KV Attention Sink, wave clock gating, C2C RX/TX split, `M01–M19`) + real-weight `arch5b_hc1_3b6b_cse` (`WO2025217724A1` hardwired CSE) | 4-Die×8-Layer live `1,024`-depth wrap UVM, Bitwuzla unbounded k-induction, hardened `0`-DRC SG13G2 signoff (`1.324 pJ/MAC` real-SDF VCD) |
| **Tier 4 — HC2 Multi-Die Disaggregated Cluster** | [`rtl_hc2/taalas_hc2_multichip_cluster_top.sv`](rtl_hc2/taalas_hc2_multichip_cluster_top.sv) & [`rtl_hc2/taalas_c2c_link_trainer.sv`](rtl_hc2/taalas_c2c_link_trainer.sv) | 4-die cluster with bijective 65,536-slot disaggregated 3D-SRAM, DeepSeek `8:1` MLA KV, OCP `MXFP4 + E8M0`, Top-2 MoE routing, and UCIe/SerDes Link Training FSM + exact CRC-16-CCITT Go-Back-N LLR | `262,144`-word 4-die UVM, Bitwuzla formal, DC `100%` DFT scan (`0` DRC), hardened `0`-DRC SG13G2 signoff + 3-corner SDF GLS + Formality `1,888/1,888` |

### 1.2 Why Hardwired Weights (`WO2025217724A1`) Beat Programmable 6T SRAM

A core architectural question for reproducing Taalas HC1 is **why permanent hardwired weights outperform programmable 6T SRAM** on the same foundry process. Rather than relying on analytical spreadsheets, we extracted real trained Layer-0 $W_Q$ weights (`16 × 64 = 1,024` weights) from `stories260K.bin`, proved all 6 hardware architectures bit-identical (VCS + Synopsys Formality `2,564/2,564`), and implemented them through **0-DRC IHP SG13G2 130nm PnR + OpenRCX SPEF**:

1. **Weight-Store vs. Compute Fusion**: In our programmable `Stories260K` `T6` silicon top, 130nm 6T SRAM (`RM_IHPSG13_1P_4096x16_c3_bm_bist`) costs `32.2 mm²/MB` and time-multiplexes weights over 64 MAC lanes (`13,422` cycles/token). Under Taalas patent **WO2025217724A1** (*Mask Programmable ROM Using Shared Connections*), base weights are etched directly into upper metal/via recall fabrics so only upper photomasks change per model while on-chip 6T SRAM is reserved strictly for dynamic **KV cache** and **LoRA adapters**.
2. **Quantization-Driven Structural Sparsity (`1.07% -> 25.78%` zeros)**: Moving real Layer-0 $W_Q$ weights from uniform INT8 to Taalas HC1 **3-bit base + 6-bit outlier** increases exact zero weights by **24×** (`11 -> 264 / 1,024`), eliminating entire shift-add cones physically in silicon.
3. **Hardwired Common Subexpression Elimination (CSE)**: Sharing odd-multiple input shifts (`3x`, `5x`, `7x`) across output rows cuts logic area `-14.1%` and boosts $F_{\max}$ `+14.0%` over per-weight CSD while remaining bit-exact (`Formality 2,564/2,564`).
4. **Measured 130nm Silicon Payoff (`arch5b_hc1_3b6b_cse` vs. `arch1_sram_mac`)**: **31.2% smaller routed die** (`2.280` vs. `3.312 mm²`), **166.6× higher compute density** (`25.74` vs. `0.154 GMAC/s/mm²`), and **`1.324 pJ/MAC`** measured with 49,228-pin full-netlist real-SDF VCD switching (including real 130nm glitching).

### 1.3 Complete RTL Module Inventory (All 38 SystemVerilog Modules)

Every single SystemVerilog source file across [`rtl_v3/`](rtl_v3/) (`33` files) and [`rtl_hc2/`](rtl_hc2/) (`5` files) is accounted for below — zero omitted modules, zero stale counts:

#### A. Commercial SoC Infrastructure & UCIe Link Layer (8 New / Hardened Modules — `Verilator -Wall` 0 Warnings)

| Module | File | Commercial Specification & Verification Status |
|---|---|---|
| **`S01`** | [`rtl_v3/taalas_stories260k_soc_top.sv`](rtl_v3/taalas_stories260k_soc_top.sv) | 3-clock Commercial SoC Top (`host`/`core`/`jtag`), ARM IHI 0022E AXI4-Lite 35-CSR slave (`0x00–0x88`, `SLVERR`), 128b AXI4-Stream DMA (SECDED + CRC-32), `OPT_KV_ECC=1` core, `sg13g2_lgcp_1` ICG, live `M19` DVFS, WDT, 4-bank MBIST, JTAG TAP · **VCS X-Prop T1–T8 PASS, `87.84%` line cov, `35/35` HIL** |
| **`S02`** | [`rtl_v3/taalas_reset_sync.sv`](rtl_v3/taalas_reset_sync.sv) | Async-assert / 2-FF sync-deassert reset synchronizer + `dft_rst_bypass_i` + glitch-free sync soft reset · **`-Wall` 0-warn, Bitwuzla BMC(12) 5/5 Q.E.D., `100%` line cov** |
| **`S03`** | [`rtl_v3/taalas_async_cdc_fifo.sv`](rtl_v3/taalas_async_cdc_fifo.sv) | Dual-clock Gray-coded async CDC FIFO (SNUG-2002) with `ASYNC_REG` & FWFT · **`-Wall` 0-warn, Bitwuzla BMC(16) 4/4 Q.E.D., `100%` line cov** |
| **`S04`** | [`rtl_v3/taalas_sram_mbist_ctrl.sv`](rtl_v3/taalas_sram_mbist_ctrl.sv) | 6-element March C- + Bit-Mask SRAM MBIST controller for real SG13G2 `_bm_bist` macros · **`-Wall` 0-warn, DC DFT 91/91 (`100%`, 0 DRC), Formality `206/206`, `99.26%` line cov** |
| **`S05`** | [`rtl_v3/taalas_jtag_tap_ctrl.sv`](rtl_v3/taalas_jtag_tap_ctrl.sv) | IEEE 1149.1 16-state JTAG TAP (`IDCODE=0x154A154B`, `BYPASS`, `MBIST_CTRL`, `CSR_ACCESS`, `DEBUG_STAT`) + CDC toggle bridges · **`-Wall` 0-warn, `93.86%` line cov** |
| **`S06`** | [`rtl_v3/taalas_sram_secded_ecc.sv`](rtl_v3/taalas_sram_secded_ecc.sv) | `(72,64)` Hsiao SECDED encoder/decoder (`taalas_secded72_enc/dec`) · **`-Wall` 0-warn, Bitwuzla exhaustive $2^{64}$ Q.E.D., `100%` line cov** |
| **`S07`** | [`rtl_v3/taalas_icg_cell.sv`](rtl_v3/taalas_icg_cell.sv) | DFT-safe glitch-free ICG cell (`dft_scan_en_i` bypass); binds foundry `sg13g2_lgcp_1` (`TAALAS_STORIES_SG13`) or native scan-aware `ICGx2_ASAP7_75t_R` (`TAALAS_STORIES_ASAP7`) · **`-Wall` 0-warn, verified live 50.0% thermal gating** |
| **`S08`** | [`rtl_hc2/taalas_c2c_link_trainer.sv`](rtl_hc2/taalas_c2c_link_trainer.sv) | UCIe/SerDes Link Training FSM (`LT_DETECT->POLLING->CONFIG->ACTIVE<->RETRAIN`), registered PHY ACK/NACK, 16-cyc replay timer · **`-Wall` 0-warn, DC DFT 1,627/1,627 (`100%`, 0 DRC), SG13G2 0-DRC + 3-corner SDF GLS + Formality `1,888/1,888`** |

#### B. Real-Model `Stories260K` Silicon Decoder Core (7 Modules in `rtl_v3/`)

| File | Microarchitectural Function |
|---|---|
| [`rtl_v3/taalas_stories260k_top.sv`](rtl_v3/taalas_stories260k_top.sv) | Complete 5-layer real Transformer decoder (`STORIES_BITS=8/10`, `STORIES_ROWS=4`, 272-port `T6` PnR boundary, `OPT_SQRT_RADIX4` `-176` cyc/tok, `OPT_KV_ECC` inline 16-lane SECDED) |
| [`rtl_v3/taalas_stories_sram.sv`](rtl_v3/taalas_stories_sram.sv) | Parameterized multi-bank SRAM wrapper binding behavioral, official IHP SG13G2 (`RM_IHPSG13_1P_4096x16_c3_bm_bist` / `8192x32_c4`), or official ASAP7 7nm `fakeram` (`2048x128` / `512x128` / `2048x39` / `256x32`, 53 macros) |
| [`rtl_v3/taalas_int8_dot.sv`](rtl_v3/taalas_int8_dot.sv) | 16-lane signed INT8 dot-product engine with optional registered product pipeline (closes 20 ns SS STA `+5.14 ns`) |
| [`rtl_v3/taalas_scaled_argmax.sv`](rtl_v3/taalas_scaled_argmax.sv) | Streaming 48-bit scaled score ranker with lowest-ID deterministic tie-break (verified over 128,256-entry Llama-3.1 vocab & 1,728 live Stories260K checks) |
| [`rtl_v3/taalas_vocab_projection.sv`](rtl_v3/taalas_vocab_projection.sv) | Single-bank streaming vocabulary classifier (`128,256 × 4,096` verified bit-exact) |
| [`rtl_v3/taalas_vocab_projection4.sv`](rtl_v3/taalas_vocab_projection4.sv) | 4-bank parallel vocabulary classifier (`4.0000×` exact speedup, `+5.15 ns` SS slack @ 20 ns) |
| [`rtl_v3/taalas_kv_sram_bank_sg13g2.sv`](rtl_v3/taalas_kv_sram_bank_sg13g2.sv) | Physical IHP SG13G2 KV SRAM bank wrapper for routed hard-macro slices |

#### C. Taalas HC1 32-Layer Reticle & Hardwired Datapath (19 Modules `M01–M19` in `rtl_v3/`)

| ID | File | Microarchitectural Specification |
|---|---|---|
| **`M01`** | [`taalas_via_mask_rom_macro.sv`](rtl_v3/taalas_via_mask_rom_macro.sv) | `1T` Via-2 Mask-ROM (`1024×576b`), sleep gating, active-via popcount, `CRC-16-CCITT` BIST |
| **`M02`** | [`taalas_3b6b_wired_mac_array.sv`](rtl_v3/taalas_3b6b_wired_mac_array.sv) | Multiplierless `64×16` (`1,024 MACs/cyc`) `3b` CSD shift-add tree + `4`-slot `6b` outlier adder |
| **`M03`** | [`taalas_mxfp4_hc2_mac_lane.sv`](rtl_v3/taalas_mxfp4_hc2_mac_lane.sv) | OCP `MXFP4` (`32` `E2M1` + shared `E8M0` exponent), `E8M0=0xFF` (`NaN`) guard |
| **`M04`** | [`taalas_group_dequant_scale_unit.sv`](rtl_v3/taalas_group_dequant_scale_unit.sv) | `16`-lane `INT24` to IEEE-754 `FP16`/`BF16` affine group scale ($\alpha_g$) & zero-point ($\beta_g$) RNE |
| **`M05`** | [`taalas_sram_6t_banked_macro.sv`](rtl_v3/taalas_sram_6t_banked_macro.sv) | `16`-bank `6T` dual-phase SRAM with $\text{GF}(2^4)$ XOR swizzle & `(72,64)` SECDED RMW ECC |
| **`M06`** | [`taalas_kv_cache_manager.sv`](rtl_v3/taalas_kv_cache_manager.sv) | `4:1` GQA KV ring-buffer (`64u × 1,024` = `65,536` rows), `4`-token Attention Sink wrap (`1023->4`) · **Bitwuzla unbounded k-induction Q.E.D.** |
| **`M07`** | [`taalas_lora_sram_overlay_engine.sv`](rtl_v3/taalas_lora_sram_overlay_engine.sv) | Zero-stall parallel `6T` SRAM Rank-16 LoRA adapter ($\Delta y = \frac{\alpha}{r}B(Ax)$), `4`-deep deskew FIFO |
| **`M08`** | [`taalas_rope_cordic_unit.sv`](rtl_v3/taalas_rope_cordic_unit.sv) | Llama-3.1 RoPE ($\theta_0=500,000$, piecewise frequency scaling) + `12`-stage `Q2.14` CORDIC |
| **`M09`** | [`taalas_flash_decode_attention.sv`](rtl_v3/taalas_flash_decode_attention.sv) | Streaming online Softmax / Flash Decode with shared weights & exact pipelined normalization ([report](synth/hc1_datapath/online_softmax.md)) |
| **`M10`** | [`taalas_rmsnorm_engine.sv`](rtl_v3/taalas_rmsnorm_engine.sv) | Two-pass streaming RMSNorm ($\mu_2 = \frac{1}{d}\sum x_i^2$), `16`-bin `rsqrt` seed LUT + NR step |
| **`M11`** | [`taalas_swiglu_ffn_pipe.sv`](rtl_v3/taalas_swiglu_ffn_pipe.sv) | Fused Gate/Up projection, `16`-segment PWL $\text{SiLU}(x)=x\sigma(x)$ LUT (`Q4.12`) & Hadamard product |
| **`M12`** | [`taalas_token_pipe_noc_router.sv`](rtl_v3/taalas_token_pipe_noc_router.sv) | `256b` flit wormhole spatial ring router, `4`-credit skid buffer, `CRC-8` (`0x07`) & `2`-VC routing |
| **`M13`** | [`taalas_pcie_csr_ctrl.sv`](rtl_v3/taalas_pcie_csr_ctrl.sv) | Legacy Host `AXI4-Lite` (`32b`) CSR (`CHIP_ID=0x7AA1A501`), `AXI4` (`256b`) LoRA DMA & `8×64b` counters |
| **`M14`** | [`taalas_hc1_layer_tile.sv`](rtl_v3/taalas_hc1_layer_tile.sv) | Complete Transformer Layer Tile integrating `M01–M12`, `10`-state token FSM, `sat_int16` |
| **`M15`** | [`taalas_hc1_chip_top.sv`](rtl_v3/taalas_hc1_chip_top.sv) | Multi-layer HC1 chip top (`N=4/32`), Token Embed ROM with skid buffer, ArgMax & C2C port |
| **`M16`** | [`taalas_hc1_32layer_reticle_top.sv`](rtl_v3/taalas_hc1_32layer_reticle_top.sv) | Full `32`-layer reticle daisy-chain (`64` users, `96.875%` wave clock gating, independent `C2C_RX_EN`/`C2C_TX_EN`, BUG-1/BUG-4 fixed) |
| **`M17`** | [`taalas_stage20_soak_top.sv`](rtl_v3/taalas_stage20_soak_top.sv) | Multi-subsystem `60M`-cycle closed-loop soak harness (Reticle + DVFS + Scrubber + HC2 Cluster) |
| **`M18`** | [`taalas_ecc_bist_scrubber.sv`](rtl_v3/taalas_ecc_bist_scrubber.sv) | Autonomous cycle-stealing `(72,64)` SECDED patrol scrubber (`0%` BW loss) & `8`-entry CAM row repair |
| **`M19`** | [`taalas_dvfs_pvt_controller.sv`](rtl_v3/taalas_dvfs_pvt_controller.sv) | Closed-loop `32`-tile PVT thermal/droop monitor, PI governor, BBM P-state switch & `1`-cyc stretch (wired live into `S01`!) |

#### D. Taalas HC2 Disaggregated 3D-SRAM, MoE/MLA & Multi-Die Cluster (4 Core Modules `H1–H4` in `rtl_hc2/`)

| ID | File | Microarchitectural Specification |
|---|---|---|
| **`H1`** | [`taalas_hc2_disagg_sram_fabric.sv`](rtl_hc2/taalas_hc2_disagg_sram_fabric.sv) | Disaggregated `3D-SRAM` `4×16` $\text{GF}(2^4)$ crossbar + bijective `64u × 1,024` (`65,536`-slot) addressing + persistent 16-bit epoch slot clear + DeepSeek `8:1` MLA KV · **Bitwuzla 9/9 Q.E.D.** |
| **`H2`** | [`taalas_hc2_c2c_llr_serdes_ctrl.sv`](rtl_hc2/taalas_hc2_c2c_llr_serdes_ctrl.sv) | C2C Link-Layer Retransmit controller (`CRC-16-CCITT 0x1021` zero-shortcut, `16`-deep Go-Back-N replay buffer, separated non-reset RAM write for `0` DFT `C26` violations) · **Bitwuzla Q.E.D.** |
| **`H3`** | [`taalas_hc2_moe_mla_router.sv`](rtl_hc2/taalas_hc2_moe_mla_router.sv) | Top-$K$ (`K=2` of `16` routed + `2` shared) MoE tournament gating (`81.25%` expert power gating) |
| **`H4`** | [`taalas_hc2_multichip_cluster_top.sv`](rtl_hc2/taalas_hc2_multichip_cluster_top.sv) | `4`-Die multi-chip pipeline cluster integrating `M03`, `H1`, `H2`, `H3` with cluster-wide pause, slot clear broadcast, and cross-die DED fault quarantine & zeroed retirement |

### 1.4 Architecture & Historical Floorplan Gallery

> *Note: The figures below are conceptual/historical illustrations from the earlier multi-PDK research paper ([`paper/taalas_hc1_arch_verif.pdf`](paper/taalas_hc1_arch_verif.pdf)). For measured, non-extrapolated physical silicon data on official IHP SG13G2 130nm and Open ASAP7 7nm FinFET, see [Section 4](#4-dual-node-physical-implementation-ihp-sg13g2-130nm--open-asap7-7nm-finfet).*

<p align="center">
  <img src="paper/figures/fig_stage13_taalas_815mm2_floorplan.png" width="49%" alt="Conceptual Taalas HC1 815mm2 Reticle Floorplan & Thermal/IR Illustration"/>
  <img src="paper/figures/fig_stage13_openroad_def_layouts.png" width="49%" alt="OpenROAD Post-Route Physical DEF Layouts"/>
</p>
<p align="center">
  <img src="paper/figures/fig_stage14_llm_accuracy_efficiency.png" width="49%" alt="Pretrained LLM Co-Simulation & Rank-16 LoRA"/>
  <img src="paper/figures/fig_stage35_silicon_perf_energy_sim.png" width="49%" alt="Historical throughput and energy scenario with assumed scaling"/>
</p>

---

## 2. Real-Model End-to-End Verification (`Stories260K` INT8 / INT10)

Both INT8 (`STORIES_BITS=8`) and INT10 (`STORIES_BITS=10`) LM-head builds of [`taalas_stories260k_top.sv`](rtl_v3/taalas_stories260k_top.sv) were verified bit-for-bit against an external PyTorch FP32 + fixed-point golden reference across Token ID, Embedding, all 5 Transformer layers, RoPE, 4-group Flash Decode, RMSNorm, KV cache, LM head, full 512-vocab logits, 4-mode sampling, and autoregressive feedback ([receipt](results/taalas_20261218_stories260k_int8_int10.json)):

| Real-Model Verification Metric (`stories260K.bin`, `tok512.model`, `TinyStories-valid.txt`) | Stories260K INT8 | Stories260K INT10 |
|---|---:|---:|
| **Aggregate Verified Positions** (`smoke`, `greedy`, `long` 512-pos, `quality` 32 prompts / 1,536-pos) | **2,240** (`0` bit errors) | **2,240** (`0` bit errors) |
| **Internal Stage Lanes / Full-Vocab Logits Bit-Exact** | `13,950,720` / **`1,146,880`** | `13,950,720` / **`1,146,880`** |
| **`quality` (1,536 pos) FP32 Top-1 Match / Top-5 Overlap** | `99.15%` / `98.07%` | **`99.54%` (`1,529/1,536`) / `98.35%`** |
| **`quality` Perplexity (vs FP32 `3.121736`) / KL Divergence** | `3.121357` / `0.000429 nats` | **`3.120426` / `0.000356 nats`** |
| **Continuous 512-Pos `[BOS]` Free-Run Autoregressive Loop** (zero teacher forcing) | `262,144` logits exact, `61`-tok FP32 prefix | **`262,144` logits exact, `235`-tok FP32 prefix (`3.85×`)** |
| **4-Mode Sampling Closed Loop** (`GREEDY`, `TEMP`, `TOPK`, `TOPP` + live `taalas_scaled_argmax.sv`) | `32,768` logits + `864/864` argmax exact | **`32,768` logits + `864/864` argmax exact** |
| **Negative Mutation Checker (`test_checker.py`)** | `12 / 12` caught | `12 / 12` caught |

### 5-Way Full-Model Weight Quantization Benchmark (`1,536` Positions, All 5 Layers + LM Head)

Code: [`experiments/quant_benchmark/eval_quant_modes.py`](experiments/quant_benchmark/eval_quant_modes.py) · Receipt: [`results/taalas_20261218_stories260k_quant_benchmark.json`](results/taalas_20261218_stories260k_quant_benchmark.json)

| Weight Format | Eff. Bits/Wt | Zero-Wt Sparsity | Perplexity | FP32 Top-1 Match | KL vs FP32 | Logit RMSE |
|---|---:|---:|---:|---:|---:|---:|
| **`FP32` Reference** | 32.00 | 0.00% | 2.789772 | — | — | — |
| **`T6 INT10 Head + INT8`** *(RTL built)* | 8.24 | 0.75% | **2.793125** | **99.35% (`1,526/1,536`)** | **0.000312** | **0.0736** |
| **`Uniform INT8`** *(RTL built)* | 8.00 | 0.88% | 2.792645 | 99.09% (`1,522/1,536`) | 0.000389 | 0.0796 |
| **`Taalas HC2 MXFP4 + E8M0`** *(zero-shot PTQ)* | 4.25 | **11.54%** | 3.443422 | 82.62% (`1,269/1,536`) | 0.205301 | 1.5055 |
| **`Taalas HC1 3b+6b`** *(zero-shot PTQ, 12.5% out)* | **3.56** | **19.84%** | 3.749338 | 79.30% (`1,218/1,536`) | 0.277750 | 1.6872 |

---

## 3. Commercial SoC, Full-Scale Multi-Die UVM, Formal & DFT Signoff

Full signoff receipts: [`docs/taalas_commercial_readiness_audit_20261219.md`](docs/taalas_commercial_readiness_audit_20261219.md) · [`results/taalas_20261219_commercial_readiness.json`](results/taalas_20261219_commercial_readiness.json) · [`docs/taalas_engineering_closure_20261218.md`](docs/taalas_engineering_closure_20261218.md)

| Verification / Signoff Campaign | Engine & Scope | Quantitative Verified Result | Status |
|---|---|---|---|
| **Commercial SoC X-Prop + `urg` (`T1–T8`)** | Synopsys VCS `X-2025.06-SP1` (`tmerge`), 3 async clocks (`13/20/74 ns`), real SG13G2 `RM_IHPSG13_1P_*` SRAMs & `sg13g2_lgcp_1` ICG ([`tb_commercial_soc.sv`](uvm_tb/vcs/commercial_soc/tb_commercial_soc.sv)) | **`COMMERCIAL_SOC_ALL_TESTS_PASS (err=0)`**: AXI4-Lite `SLVERR`, JTAG `0x154A154B`, March C- MBIST + Bank-2 fault catch, `58,905`-word `Stories260K` DMA (`CRC32=0x0f61720f`, 3 SBE/1 DBE), cross-clock `4,096/4,096` logits exact, Watchdog recovery, `M19` DVFS 50% live ICG gating, inline KV `(72,64)` SECDED (`2` SBE / `1` DED) · **`urg` Module LINE `93.10%`, BRANCH `83.35%`, TOGGLE `83.29%`** | **PASS** |
| **UCIe C2C Link Trainer X-Prop + `urg`** | VCS `-xprop=tmerge` ([`tb_c2c_link_trainer.sv`](uvm_tb/vcs/c2c_link_trainer/tb_c2c_link_trainer.sv)) | **`C2C_LINK_TRAINER_PASS`** (`96/96` flits lossless, `6` replays, `5` CRC errs, `1` retrain/die; `urg` **ASSERT `100%`**, **LINE `89.64%`**, **BRANCH `80.23%`**) | **PASS** |
| **4-Die × 8-Layer Live `1,024`-Depth Wrap** | VCS/UVM ([`hc1_multidie4x8_depth1024`](uvm_tb/vcs/hc1_multidie4x8_depth1024/)) | Zero-snapshot live `1,024`-depth + Attention Sink wrap (`1023->4`) across true 4-Die C2C × 64 users (`1,105` tokens, `35,360` layer runs, physical row `65,535` SEC/DED, 4-die slot clear -> recovery), bit-exact vs Python `RingAttention` golden ([receipt](results/taalas_20261218_multidie4x8_depth1024.json)) | **PASS** |
| **HC2 4-Die × 64-User × 1,024-Depth Full-Scale** | VCS/UVM ([`hc2_fullscale64`](uvm_tb/vcs/hc2_fullscale64/)) | **`262,144`** 64-bit KV words written & verified across 4 dies, SEC heal, DED quarantine & zeroed retirement, persistent epoch slot clear, 8 MAC lanes (`UVM_ERROR=0`) | **PASS** |
| **32-Layer × 64-User Deep & SG13G2 Partitions** | VCS/UVM (`partition32_users64`) | **`4,096` tokens / `4,259,840` KV pairs** bit-exact (`--kv-pipeline`); **`20,480` KV pairs + `3/3` negative fault probes** on official SG13G2 SRAM macros ([receipt](results/taalas_20261218_partition32_sg13_pos4.json)) | **PASS** |
| **Zero-Shortcut Bitwuzla Formal Proofs** | Yosys `0.53+81` + Bitwuzla (live SMT2 assert non-vacuity gated) | **100% PASSED Q.E.D.**: `taalas_hc1_kv_ring (64×1024)` unbounded k-induction (`200` asserts); `H1` 65,536-slot bijection (`9` asserts); `H2` unmodified exact `0x1021` CRC-16 (`3` asserts); `taalas_async_cdc_fifo` (`4` asserts); `taalas_reset_sync` (`5` asserts); `taalas_sram_secded_ecc` exhaustive $2^{64}$ (`3` asserts); `OPT_SQRT_RADIX4` (`5` asserts); RoPE/MAC/Scale equivalence miters | **PASS** |
| **Synopsys DC DFT Scan + Zero-Waiver Formality** | DC `X-2025.06-SP4` (`class.db`, OCV/uncertainty/IO) + Formality `X-2025.06` | `taalas_sram_mbist_ctrl`: **`91/91` (100%) scan**, 2 chains (`46+45`), **`0` DRC**, Formality **`206/206` SUCCEEDED** · `taalas_c2c_link_trainer`: **`1,627/1,627` (100%) scan**, 4 chains (`407×3+406`), **`0` DRC** *(after fixing `1,408` `C26` violations)*, Formality **`1,888/1,888` SUCCEEDED** | **PASS** |
| **Historical 23-Module UVM / Mutation / LEC** | Verilator 5.054 + Accellera UVM-2020.3.1 + Yosys SAT | `25,008,003` C++ lockstep txns (`0` err), `51,205` Accellera SV UVM items, `60M`-cycle soak, `21/21` gate-equiv (`9,785` `$equiv`), `200/200` (`100%`) mutants killed | **PASS** |

---

## 4. Dual-Node Physical Implementation: IHP SG13G2 130nm & Open ASAP7 7nm FinFET

All physical runs use **unaltered official routing track capacities**, `OpenROAD v2.0-17598`, `OpenSTA 2.6.0`, `OpenRCX`, and `PDNSim` across **26 `0`-DRC post-DRT routed blocks** (**21** on foundry **IHP SG13G2 130nm** + **5** on predictive **Open ASAP7 7nm FinFET**) plus both full-chip `Stories260K` INT10 prototypes (`118`-SRAM 130nm `T6` and `53`-`fakeram` 7nm ASAP7).

### 4.1 Hardened Commercial Silicon Signoff (`arch5b_hc1_3b6b_cse` & `taalas_c2c_link_trainer`)

Enforces OCV derating (`0.95/1.05`), clock uncertainty (`0.35/0.15 ns`), `4.0 ns` IO budgets, `repair_antennas sg13g2_antennanp`, Decap + Filler placement, OpenRCX SPEF, **real 3-corner SDF back-annotated timing GLS (`specify` + `$setuphold` ON)**, real VCD dynamic power, PDNSim 140 µm bump-grid IR drop, foundry `DCCURRENTDENSITY` EM margins, and **Zero-Waiver Synopsys Formality**:

| Signoff Metric (IHP SG13G2 130nm, 20 ns Clock) | `arch5b_hc1_3b6b_cse` *(HC1 3b+6b Real-Wt Core)* | `taalas_c2c_link_trainer` *(UCIe C2C Link Layer)* |
|---|---|---|
| **Die Size / Total Placed Cells** | `2.3716 mm²` (`1540×1540 µm`) / **`198,976`** | `0.5776 mm²` (`760×760 µm`) / **`39,184`** |
| **Decap / Filler / Antenna Diodes** | **`36,402` / `106,808` / `4,496`** | **`8,000` / `20,633` / `747`** |
| **Detailed-Route DRC / WL / Vias** | **`0 DRC`** / `3.325 m` / `354,247` vias | **`0 DRC`** / `0.521 m` / `64,621` vias |
| **Antenna Net Repair (GRT-0121)** | `1,360 -> 802 -> 544` (`-60.0%`, `0 DRC`) | `80 -> 60` *(upper-metal side-area residual noted)* |
| **Hardened OCV STA (`SS / TT / FF`, reg2reg)** | **`+2.49/+0.28` / `+8.92/+0.11` / `+12.66/+0.02 ns` (6/6 MET; `SS 57.11 MHz`)** *(raw unbuffered `rst_n` rec `-1.01 ns` flagged)* | `FF +6.52/+0.15`, `TT +2.74/+0.31`, `SS Hold +0.60 ns` *(true SS $F_{\max}=39.6\text{ MHz}$ w/ 8 ns dual IO)* |
| **Real 3-Corner SDF Timing GLS (`specify` ON)** | **3/3 PASS (`SS`/`TT`/`FF`, `83,328` bits exact, `0` active-op viols)** | **3/3 PASS (`FF` 50 / `TT` 41.7 / `SS` 20.8 MHz 2-die, `0` viols)** |
| **Real VCD Power (`TT 1.20V`)** | **`67.8 mW` (`1.324 pJ/MAC`)** *(**49,228** internal+port pins annotated incl. real SDF glitches; vs `268 mW` vectorless)* | **`11.7 mW`** *(435 port pins native `read_vcd`; vs `101 mW` vectorless)* |
| **Real VCD PDNSim `VDD` / `VSS` IR Drop** | **`2.85 mV (0.24%)` / `1.87 mV (0.16%)`** (`<< 5%`) | **`9.18 mV (0.765%)` / `4.71 mV (0.393%)`** (`<< 5%`) |
| **Foundry EM Peak (`TM2 22 mA` / `M1 0.44 mA`)** | `VDD 0.061 mA (0.28% / 13.8%)`, `VSS 0.068 mA (0.31% / 15.5%)` | `VDD 0.225 mA (1.02% / 51.1%)`, `VSS 0.275 mA (1.25% / 62.5%)` |
| **Post-Route Zero-Waiver Formality** | **`2,548 / 2,548` SUCCEEDED** (`mapped === routed_hardened`) | **`1,888 / 1,888` SUCCEEDED** (`mapped === routed` & `RTL === routed`) |

### 4.2 6-Way Real-Weight Silicon Study (`Stories260K` Layer-0 $W_Q$, IHP SG13G2 130nm)

Receipt: [`results/taalas_20261218_weight_arch_sg13g2.json`](results/taalas_20261218_weight_arch_sg13g2.json) · All 6 architectures verified bit-exact (`VCS 6-way PASS`, `Formality arch4 === arch5: 2,564/2,564`):

| Architecture | Cyc / Mat | Post-Route Die ($\text{mm}^2$) | DRC & SPEF | Post-Route SS $F_{\max}$ (MHz) | Throughput (GMAC/s) | Density (GMAC/s/$\text{mm}^2$) | Energy (pJ/MAC) |
|---|---:|---:|:---:|---:|---:|---:|---:|
| `arch1_sram_mac` *(Prog. Reg-SRAM + 16-lane)* | 64 | 3.312 | **0 DRC + SPEF** | 31.98 | 0.512 | `0.154` *(1.0×)* | 17,875 *(vec.)* |
| `arch2_mask_rom_mac` *(Mask-ROM + 16-lane)* | 64 | **0.689** | **0 DRC + SPEF** | 38.37 | 0.614 | `0.891` *(5.8×)* | 23,500 *(vec.)* |
| `arch3_fixed_lut4_mac` *(Const LUT + 4-row)* | 16 | 1.563 | **0 DRC + SPEF** | 29.81 | 1.908 | `1.221` *(7.9×)* | 28,375 *(vec.)* |
| **`arch5b_hc1_3b6b_cse`** *(Taalas 3b+6b CSE)* | **1** | 2.280 *(2.372 w/ PDN)* | **0 DRC + SPEF** | **57.32** *(57.11 OCV)* | **58.70** | **`25.74` (`166.6×`)** | **`1.324` *(real VCD)*** |

### 4.3 Datapath Winners (12/12 `0`-DRC) & 4-SRAM Hard-Macro Corridor Study (3/3 `0`-DRC)

- **12-Module Datapath Winners** ([receipt](results/taalas_20261218_datapath_opt_sg13g2.json)): `rope_gauss_3mul_pipe2` (`-7.8%` area, `+39.0%` SS $F_{\max}$ to `81.36 MHz`, `-63.6%` power), `sqrt_radix4_opt` (`2×` lower latency, integrated as `OPT_SQRT_RADIX4` into `taalas_stories260k_top.sv` saving `-176` cyc/tok with `0` bit errors), `flash_rec_pipe2` (`+30.2%` SS $F_{\max}$ closing `54.47 MHz`), `scale_e8m0_shift` (`6.48×` smaller & `55.4×` lower power than INT32 scale), `mac16_pipe_tree` (`+72.7%` SS $F_{\max}$ to `107.21 MHz`, `7.73×` lower power).
- **4-SRAM Hard-Macro Corridor (`2.065 mm²`, 4× `RM_IHPSG13_1P_4096x16_c3_bm_bist`)** ([receipt](results/taalas_20261218_cross_macro_opt_sg13g2.json)): Co-optimizing `±320 nm` macro shift + clustered CTS + registered SRAM-output boundary slices (`cfg3_shift320_cts_piped`) delivers **`0 DRC`**, **6/6 SS/TT/FF Setup & Hold MET** (`SS 69.54 MHz`, `+85.4%` vs unpiped `37.51 MHz`), `-43.8%` fewer initial DRT violations, and `< 0.14%` IR drop.
- **Full-Chip `Stories260K` `T6 shift320/pd` (`52.694 mm²`, 118 SG13G2 SRAM Macros, 43,303 FFs)** ([receipt](results/taalas_20261218_t6_shift320_grt_baseline.json)):
  - **Certified Pre-DRT Baseline**: `0` disconnected nets across `1,000,625` nets (`handshake.connectivity.json`), `VDD`/`VSS` 100% connected, **zero-overflow GRT** (`154.92 m` global WL) closing 20 ns STA across all 3 corners (`SS +0.388/+0.151`, `TT +6.263/+0.120`, `FF +9.596/+0.087 ns`, `rc_estimate_only: true`), and `0`-DRC `kv_group[1]` hotspot corridor closure (`local20`).
  - **Live Detailed-Route Status (Honest)**: Full-chip DRT (`PID 17830`, 2 threads) completed Pin Access, Guide Query, and Track Assignment (`11.35M` wire segments) and is actively executing iteration 0 (`60%` complete; ~10–14 wall-clock days to 0-DRC convergence). Forensic analysis of full-chip Metal2 congestion (`79.3%` markers) and `510 nm : 480 nm` (`17:16`) vendor SRAM pin-pitch beat frequency is archived in [`results/taalas_20261218_fullchip_drc_forensics.json`](results/taalas_20261218_fullchip_drc_forensics.json).

### 4.4 Open ASAP7 7nm FinFET Hardened Signoff & Full-Chip 53-`fakeram` `Stories260K` Closure

To quantify advanced-node 7nm FinFET scaling under the **exact same hardened signoff rules** (`0.95/1.05` OCV, `35/15 ps` uncertainty, authentic `M2–M7` capacities, `DECAP/FILLER/TAPCELL`, `0-DRC` detailed route, OpenRCX SPEF, 3-corner 100fs real-SDF timing GLS, 100%-netlist real-SDF VCD power & PDNSim IR/EM, and Zero-Waiver Formality), we closed **5 post-DRT `0-DRC` blocks** plus the **full-chip 53-`fakeram` `Stories260K` INT10 ASIC** on official open ASAP7 7nm (`ORFS` `67451f6d`, [`pnr/asap7/`](pnr/asap7/), full report [`docs/taalas_asap7_7nm_physical_signoff_20261220.md`](docs/taalas_asap7_7nm_physical_signoff_20261220.md), receipt [`results/taalas_20261220_asap7_7nm_signoff.json`](results/taalas_20261220_asap7_7nm_signoff.json)):

> **Tool Bug Caught & Fixed**: Real 3-corner SDF GLS + Formality caught a Yosys 0.53 `dfflibmap` polarity swap on `DFFASRHQNx1_ASAP7_75t_R` (`SETN`/`RESETN` swapped, causing async-reset FFs to reset to `1`). Fixed permanently via [`pnr/asap7/asap7_dff_techmap.v`](pnr/asap7/asap7_dff_techmap.v), enabling 100% automatic Zero-Waiver `RTL === routed.v` Formality matching.

| ASAP7 7nm FinFET Target | Stage & DRC | Die / Active Area (vs. 130nm) | Hardened OCV $F_{\max}$ (`SS / TT / FF`) | Real-SDF GLS / Gate Inference | Power & PDNSim IR (`VDD / VSS`) | Formality (`0` Waivers) |
|---|---|---|---|---|---|---|
| **`arch5b_hc1_3b6b_cse`** *(1,024-MAC HC1 Core)* | **Post-DRT `0 DRC`** (`422k` vias) | **`0.020612 mm²`** (`115.1×` shrink) / `6,344 µm²` | **`503.6 / 742.9 / 982.3 MHz`** *(1.01 TMAC/s FF; `972×` SS density)* | **3/3 100fs SDF PASS** (`FF 909 / TT 714 / SS 476 MHz`, `83,328b`, **`0` active viols**) | **`42.9 mW` real-SDF VCD (`41,717` pins -> `58.7 fJ/MAC`, `34.1 TOPS/W`, `22.6×` vs 130nm)** · `0.27% / 0.29%` | **`2,548 / 2,548` PASS** |
| **`taalas_c2c_link_trainer`** *(UCIe Link Layer)* | **Post-DRT `0 DRC`** (`98.6k` vias) | **`0.004187 mm²`** (`137.9×` shrink) / `1,337 µm²` | **`542.1 / 770.0 / 951.6 MHz`** *(`13.7×` SS speedup)* | **3/3 100fs SDF PASS** (2-die, `64/64` flits, **`0` viols**) | **`4.12 mW` real-SDF VCD (`7,189` pins @ 1GHz, `56.8×` energy gain)** · `0.34% / 0.35%` | **`1,888 / 1,888` PASS** *(RTL===routed)* |
| **`taalas_sram_mbist_ctrl`** *(`S04` March C-)* | **Post-DRT `0 DRC`** (`7.9k` vias) | **`0.000600 mm²`** / `104 µm²` | **`1.16 / 1.69 / 2.28 GHz`** *(Hold 3/3 MET)* | Pre/Post-PnR verified | `1.17 mW` *(vec. @ 1.67GHz)* · `0.65% / 0.79%` | **`208 / 208` PASS** *(RTL===routed)* |
| **`taalas_jtag_tap_ctrl`** *(`S05` Dual-Async)* | **Post-DRT `0 DRC`** (`12.0k` vias) | **`0.001049 mm²`** / `197 µm²` | **`1.34 / 1.95 / 2.48 GHz`** *(18/18 MET both clks)* | Pre/Post-PnR verified | `0.517 mW` *(vec.)* · `0.12% / 0.12%` | **`336 / 336` PASS** |
| **`taalas_dvfs_pvt_controller`** *(`M19` 32-Tile)* | **Post-DRT `0 DRC`** (`41.7k` vias) | **`0.003293 mm²`** / `677 µm²` | **`241.3 / 362.0 / 509.0 MHz`** *(32-tile max+PI)* | Pre/Post-PnR verified | Vectorless artifact noted *(prod. `10–100 MHz`)* | **`280 / 280` PASS** |
| **`Stories260K` INT10 Full Chip** *(`53` `fakeram`, `1.064M` insts)* | **Pre-DRT GRT-Closed** (`957,326` guided nets, `44,416` clk sinks) | **`1.1664 mm²` die (`69.4×`) / `0.4221 mm²` active (`124.8×` vs 130nm `52.694 mm²`)** | **`234.3 / 348.5 / 479.0 MHz`** *(`4.69×` SS speedup; `rc_estimate_only: true`)* | **`1.064M`-gate post-CTS/GRT VCS PASS** (`58,905` wds, `8/8` tok, `4,096` logits, `0` err) | `111 mW` *(vec. TT @ 400 MHz incl. 53 macros)* | **`48,321 / 48,321` PASS** *(0 unmatched, 0 waivers)* |

---

## 5. Official Taalas HC1 / HC2 Comparison & Commercial-Readiness Boundaries

### 5.1 Quantitative Scaling Gap to Official Taalas HC1 (`Llama-3.1-8B` @ 17,000 tok/s)

Verified in [`experiments/scaling_analysis/`](experiments/scaling_analysis/) (VCS bit-exact scaled layer checks on `Stories15M` `4.000×` speedup and `SmolLM2-135M` `3.54M` MACs; [receipt](results/taalas_20261218_scaling_analysis.json)):

| Model Target | Layers / $d_{\text{model}}$ / $d_{\text{FF}}$ | Total Params | Weights (INT8 / 3.5b) | 64u×1K INT4 KV | Req. @17k tok/s (TMAC/s / Wt BW) | Req. MACs (@50MHz / @1.25GHz) | Weight Area: 130nm SRAM vs N6 Mask-ROM |
|---|---|---:|---:|---:|---:|---:|---:|
| **Stories260K** *(T6 built)* | 5 / 64 / 176 | 0.30 M | 0.28 / 0.12 MB | 10 MB | 0.016 / <0.01 TB/s | 313 / 13 | 12.3 mm² *(52.7 mm² die)* / <0.1 mm² |
| **Stories15M** | 6 / 288 / 768 | 24.4 M | 23.3 / 10.2 MB | 108 MB | 0.318 / 0.18 TB/s | 6,368 / 255 | 1,018 mm² / 0.6 mm² |
| **SmolLM2-135M** | 30 / 576 / 1,536 | 162.8 M | 155.3 / 67.9 MB | 360 MB | 2.888 / 1.21 TB/s | 57,756 / 2,311 | 6,792 mm² / 3.7 mm² |
| **Qwen2.5-0.5B** | 24 / 896 / 4,864 | 630.1 M | 600.9 / 262.9 MB | 192 MB | 9.146 / 4.69 TB/s | 182,921 / 7,317 | 26,290 mm² / 14.5 mm² |
| **Llama-3.1-8B (Official HC1)** | **32 / 4,096 / 14,336** | **8,030 M** | **7,658 / 3,350 MB** | **2,048 MB** | **132.14 / 59.72 TB/s** | **2,642,852 / 105,715** | **335,038 mm² (impossible) / 184.3 mm² (fits 815 mm² N6)** |

### 5.2 Commercial-Readiness Boundary Matrix

| Engineering Layer | Status in This Repository | External Foundry / NRE Prerequisites (Outside Digital RTL) |
|---|---|---|
| **Multi-Clock Commercial SoC RTL & Host HAL (`sw/`)** | **CLOSED** (`-Wall` 0-warn, VCS X-Prop `93.1%` line cov, Bitwuzla Q.E.D., `35/35` CSR HIL) | Board boot ROM & production firmware signing keys |
| **Real-Model Silicon Inference (`Stories260K` INT8/INT10)** | **CLOSED** (`2,240` pos / `1.15M` logits `0` err, 4-mode sampling, real SG13G2 SRAMs) | Llama-3.1-8B (`3.35 GB` weights, `105K` MACs) requires TSMC N6 reticle Mask-ROM (`WO2025217724A1`) |
| **DFT Scan Synthesis, Zero-Waiver LEC & Dual-Node Hardened Block PnR** | **CLOSED** (`21` `0`-DRC SG13G2 130nm + `5` `0`-DRC ASAP7 7nm blocks, `58.7 fJ/MAC` 7nm real-SDF VCD, 3-corner SDF GLS, Formality `0` waivers) | Full-chip DRT convergence (`T6` 130nm & `Stories260K` 7nm); foundry Calibre/Pegasus DRC & LVS on commercial PDK (ASAP7 is predictive) |
| **Analog PHYs, ESD IO Ring, Packaging & ATE** | **NOT INCLUDED** *(Digital-only open-source repo)* | Foundry-licensed PLLs, 112G PAM4 SerDes / UCIe / PCIe Gen5/6 analog PHYs, ESD IO pad ring, dynamic transient IR (RedHawk-SC), TetraMAX ATPG & HTOL silicon qual |

---

## 6. Host Software Stack (`sw/`) & Reproducible Quickstart

### 6.1 Single-Source-of-Truth Host HAL & HIL Bring-Up (`sw/`)

The [`sw/`](sw/) directory eliminates RTL/driver register drift via code generation and live Hardware-in-the-Loop verification (`HIL_BRINGUP_PASS`, **`35/35` CSRs `EXACT_MATCH`** between JSON, C header, and SystemVerilog RTL):

- [`sw/taalas_csr_map.json`](sw/taalas_csr_map.json): Canonical 35-register AXI4-Lite CSR specification (`0x0000`–`0x0088`).
- [`sw/gen_regs_h.py`](sw/gen_regs_h.py) → [`sw/taalas_regs.h`](sw/taalas_regs.h): Auto-generated C99/C11 MMIO HAL with tear-free 64-bit cycle snapshot reader.
- [`sw/taalas_driver.py`](sw/taalas_driver.py): Transport-agnostic Python driver (`probe`, `init_silicon`, `run_mbist`, `load_weight_image`, `submit_inference`, `read_dvfs_telemetry`, binary `TALA` DMA image packer with IEEE 802.3 CRC-32).
- [`sw/run_hil_bringup.py`](sw/run_hil_bringup.py): Verifies `JSON === C HAL === RTL` parity and runs live VCS HIL bring-up.

### 6.2 Prerequisites & Commands

- **Open-Source Core Flow**: Python 3.10+ (`numpy`), Verilator 5.018+, Yosys 0.53+ & Bitwuzla (optional for formal/synth), OpenROAD v2.0+ (optional for PnR).
- **Commercial EDA Flow (Optional)**: Synopsys VCS / URG, Design Compiler, Formality, and official IHP SG13G2 open PDK views.

```bash
# 1. Strict Verilator -Wall (0 warnings, 0 waivers) on all commercial SoC & UCIe RTL
make lint-commercial

# 2. Regenerate C HAL header and verify 35/35 CSR parity (JSON === C HAL === RTL)
make hil-bringup

# 3. Full RTL lint across all 38 SystemVerilog modules (rtl_v3/ + rtl_hc2/)
make lint

# 4. Run 23-Module Python Golden Reference Model (131,384 vectors, 0 mismatches)
make ref-model

# 5. Run C++17 Lockstep UVM (25,008,003 txns) & Accellera SV UVM (51,205 items)
make uvm-lockstep
make uvm-sv UVM_HOME=/path/to/uvm-core-2020.3.1

# 6. Run Unbounded Formal SAT, Gate-Level Equivalence & 200-Mutant Campaign
make formal
make gate-equiv
make mutants

# 7. Run P1 Bitwuzla Formal Proofs (incl. 64x1024 KV Ring k-induction & datapath miters)
bash formal/run_p1_formal.sh
bash formal/prove_datapath_equiv.sh
```

For VCS/UVM suites (`stories_rtl`, `stories_sampling`, `commercial_soc`, `c2c_link_trainer`, `hc1_multidie4x8_depth1024`, `hc2_fullscale64`) and real IHP SG13G2 physical reproduction, see [`uvm_tb/vcs/README.md`](uvm_tb/vcs/README.md), [`pnr/ihp-sg13g2/stories/README.md`](pnr/ihp-sg13g2/stories/README.md), and [`docs/official_benchmark_comparison.md`](docs/official_benchmark_comparison.md).

---

## 7. Repository Directory Map & Documentation Index

### 7.1 Directory Structure

```text
taalas-hc1-hc2-asic/
├── Makefile                        # Lint (-Wall), SW HAL/HIL, UVM, Formal, Gate-Equiv, Mutants, Synth, PnR
├── README.md                       # Master architectural overview & verified signoff summary
├── MARATHON_STATE.md               # Historical Stages 1–31 engineering execution ledger
├── rtl_v3/                         # 33 SystemVerilog modules: Commercial SoC (S01–S07), Stories260K (7), HC1 (M01–M19)
├── rtl_hc2/                        # 5 SystemVerilog modules: HC2 Disagg 3D-SRAM/MoE/Cluster (H1–H4) + UCIe Link Trainer (S08)
├── sw/                             # Single-source CSR JSON (35 regs), auto-generated C HAL, Python driver & HIL runner
├── uvm_tb/                         # C++ Lockstep UVM, Accellera SV UVM & 50+ Synopsys VCS/UVM suites (incl. commercial_soc)
├── formal/                         # Bitwuzla unbounded k-induction, zero-shortcut SMT2 proofs, 21/21 LEC & 200-mutant suite
├── experiments/                    # Reproducible engineering studies:
│   ├── weight_arch_compare/        #   6-way real-weight SG13G2 comparison (SRAM vs Mask-ROM vs LUT vs CSD/CSE 3b+6b)
│   ├── datapath_opt/               #   12-module 0-DRC SG13G2 datapath optimization & OPT_SQRT_RADIX4 parity
│   ├── cross_macro_opt/            #   4-SRAM hard-macro corridor CTS & boundary-pipelining SG13G2 study
│   ├── quant_benchmark/            #   5-way Stories260K quantization benchmark (FP32/INT10/INT8/MXFP4/3b+6b)
│   └── scaling_analysis/           #   Parameterized multi-row Transformer scaling (Stories15M, SmolLM2-135M -> Llama-8B)
├── pnr/                            # Dual-node OpenROAD flows: IHP SG13G2 130nm (pnr/ihp-sg13g2/) & ASAP7 7nm (pnr/asap7/)
├── synth/                          # IHP SG13G2 datapath synthesis (synth/hc1_datapath/) & multi-PDK Yosys/ABC scripts
├── golden_model/                   # Bit-exact Python & C++17 golden reference models
├── compiler/                       # Taalas Two-Mask (Via-2 / Metal-3) ROM & MXFP4 weight compiler
├── results/                        # 54 structured JSON verification, formal, DFT, HIL, SG13G2 130nm & ASAP7 7nm receipts
├── docs/                           # 35 engineering signoff reports, architecture specs & 120-source literature audits
├── paper/                          # 16-page IEEE-format manuscript (taalas_hc1_arch_verif.pdf) & figures
├── rtl/ & rtl_v2/                  # Archived early RTL revisions for PPA & bug-fix ablation
└── scripts/                        # End-to-end LLM co-sim, multi-PDK drivers & repository integrity checkers
```

### 7.2 Key Engineering Reports & Receipts Index

- **Open ASAP7 7nm FinFET Hardened Signoff & Full-Chip 53-`fakeram` `Stories260K` Closure (2026-12-20)**: [`docs/taalas_asap7_7nm_physical_signoff_20261220.md`](docs/taalas_asap7_7nm_physical_signoff_20261220.md) · [`results/taalas_20261220_asap7_7nm_signoff.json`](results/taalas_20261220_asap7_7nm_signoff.json) · [`pnr/asap7/README.md`](pnr/asap7/README.md)
- **Commercial-Readiness Audit & Hardened SG13G2 / DFT / HIL Closure (2026-12-19)**: [`docs/taalas_commercial_readiness_audit_20261219.md`](docs/taalas_commercial_readiness_audit_20261219.md) · [`results/taalas_20261219_commercial_readiness.json`](results/taalas_20261219_commercial_readiness.json)
- **Full Engineering Closure: Real Stories260K, 4-Die 1024-Depth, 6-Way Hardwired Silicon & 19 0-DRC SG13G2 Blocks (2026-12-18)**: [`docs/taalas_engineering_closure_20261218.md`](docs/taalas_engineering_closure_20261218.md)
- **Official Benchmark Comparison & Measurement Boundaries**: [`docs/official_benchmark_comparison.md`](docs/official_benchmark_comparison.md)
- **Stories260K Architecture, Pipelining, Feedback & Physical Closure**: [`docs/stories_pipeline.md`](docs/stories_pipeline.md) · [`docs/stories_feedback.md`](docs/stories_feedback.md) · [`pnr/ihp-sg13g2/stories/README.md`](pnr/ihp-sg13g2/stories/README.md) · [`pnr/ihp-sg13g2/stories/clock_repair.md`](pnr/ihp-sg13g2/stories/clock_repair.md)
- **Host Software Stack & HIL Bring-Up**: [`sw/README.md`](sw/README.md) · [`sw/taalas_csr_map.json`](sw/taalas_csr_map.json)
- **VCS/UVM Verification Suites & Routed KV Slice**: [`uvm_tb/vcs/README.md`](uvm_tb/vcs/README.md) · [`synth/hc1_datapath/sg13_kv/README.md`](synth/hc1_datapath/sg13_kv/README.md) · [`synth/hc1_datapath/online_softmax.md`](synth/hc1_datapath/online_softmax.md) · [`synth/hc1_datapath/scale64.md`](synth/hc1_datapath/scale64.md)
- **Historical 120-Source Literature Reconciliation & IEEE Manuscript**: [`docs/TAALAS_120SOURCES_AND_ULTRA_UVM_BIBLE.md`](docs/TAALAS_120SOURCES_AND_ULTRA_UVM_BIBLE.md) · [`paper/taalas_hc1_arch_verif.pdf`](paper/taalas_hc1_arch_verif.pdf)

---

## 8. License

Released under the [MIT License](LICENSE). No proprietary foundry PDK files, commercial tool binaries, or third-party model weights are distributed in this repository.

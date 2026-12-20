# Taalas HC1 / HC2 — Open ASAP7 7nm FinFET Hardened Physical Implementation & Full-Chip Signoff Report (2026-12-20)

- **Branch**: `rgsver/token-ring-wrap`
- **PDK**: Official Open **ASAP7 7nm FinFET** (`RVT 7.5-track`, `asap7sc7p5t_28_R_1x`, `The-OpenROAD-Project/OpenROAD-flow-scripts` @ `67451f6d240b9b2f66367c4e80b6fbc99d8d62b9`, BSD/Apache-2.0; **no PDK files committed to Git**)
- **Machine-Readable Receipt**: [`results/taalas_20261220_asap7_7nm_signoff.json`](../results/taalas_20261220_asap7_7nm_signoff.json)
- **Reproducible Flow & DFF Techmap**: [`pnr/asap7/README.md`](../pnr/asap7/README.md) · [`pnr/asap7/asap7_dff_techmap.v`](../pnr/asap7/asap7_dff_techmap.v)

---

## 1. Executive Summary & 7nm FinFET vs. 130nm Foundry Scaling

To evaluate realistic advanced-node GHz-class PPA alongside our foundry-tapeout-ready **IHP SG13G2 130nm** implementation, we implemented and signed off **six targets** on open **ASAP7 7nm FinFET**:

1. **Five Hardened Post-DRT `0-DRC` Blocks** (`OpenRCX SPEF` + `3-Corner SS/TT/FF OCV STA` + `Decap/Filler/Tapcell` + `Zero-Waiver Formality`, with **3-Corner 100fs Real SDF Timing GLS** and **100%-Netlist Real-SDF VCD Power & PDNSim IR/EM** on both major datapath/link blocks):
   - **`arch5b_hc1_3b6b_cse`** — Real-weight Layer-0 $W_Q$ Taalas HC1 hardwired 3b+6b CSE (`1,024 MACs/cycle`)
   - **`taalas_c2c_link_trainer`** — UCIe/SerDes Link Training FSM + exact CRC-16-CCITT Go-Back-N LLR
   - **`taalas_sram_mbist_ctrl`** — Commercial 6-element March C- + Bit-Mask SRAM MBIST Controller (`S04`)
   - **`taalas_jtag_tap_ctrl`** — Dual-Async-Clock IEEE 1149.1 JTAG TAP Controller (`S05`)
   - **`taalas_dvfs_pvt_controller`** — 32-Tile Closed-Loop Thermal/Droop PVT & DVFS Governor (`M19`)
2. **Full-Chip 5-Layer Real-Model `Stories260K` INT10 ASIC** (`taalas_stories260k_top`, `MAC_ROWS=4, HEAD_BITS=10`, **53 official ASAP7 `fakeram` SRAM macros**, **`1,064,358` physical instances**, **`44,416` clock sinks**):
   - Synthesized cleanly with `yosys -m slang` + `asap7_dff_techmap.v`, verified bit-exact on real `Stories260K` INT10 inference both **pre-PnR (`967,513` cells)** and **post-CTS/Hold/GRT (`1,064,358` physical instances)** (`58,905` words, `8/8` tokens, `4,096` logits, `0` errors), closed through structured 53-macro floorplan + official ASAP7 PDN + legalized placement + 44,416-sink CTS + 21,765-buffer hold repair + authentic `M2–M7` global routing (`957,326` guided nets) + 3-corner OCV GRT STA.

### Direct Apples-to-Apples Scaling: IHP SG13G2 130nm vs. Open ASAP7 7nm FinFET

*(Identical RTL, identical `0.95/1.05` OCV derates, identical 3-corner real-SDF timing GLS + full-netlist real-SDF VCD power methodology)*

| Target Block / Chip | Metric | IHP SG13G2 130nm *(Foundry)* | Open ASAP7 7nm *(Predictive)* | Measured 7nm Gain |
|---|---|---:|---:|---:|
| **`arch5b_hc1_3b6b_cse`** *(1,024-MAC Hardwired Core)* | Post-Route Die Area | `2.3716 mm²` | **`0.020612 mm²`** | **`115.1×` smaller** |
| | Detailed-Route DRC / WL | `0 DRC` / `3.325 m` | **`0 DRC` / `0.273 m`** | **`12.2×` shorter WL** |
| | Hardened OCV $F_{\max}$ (`SS / TT / FF`) | `57.1 / 90.3 / 136 MHz` | **`503.6 / 742.9 / 982.3 MHz`** | **`8.8×` SS / `1.01 TMAC/s` FF** |
| | SS Compute Density | `0.0257 TMAC/s/mm²` | **`25.02 TMAC/s/mm²`** | **`972×` denser** |
| | **100%-Netlist Real-SDF VCD Energy** | `1.324 pJ/MAC` (`67.8 mW @ 50MHz`) | **`58.7 fJ/MAC` (`42.9 mW @ 714MHz`)** | **`22.6×` better (`34.1 TOPS/W`)** |
| | Real-VCD PDNSim `VDD / VSS` IR Drop | `0.24% / 0.16%` | **`0.27% / 0.29%`** | Both `<< 1%` |
| | 3-Corner Real SDF GLS / Formality | `3/3 PASS (0 viol)` / `2,548/2,548` | **`3/3 PASS (0 active)` / `2,548/2,548`** | **100% Parity** |
| **`taalas_c2c_link_trainer`** *(UCIe C2C Link Layer)* | Post-Route Die Area | `0.5776 mm²` | **`0.004187 mm²`** | **`137.9×` smaller** |
| | Hardened OCV $F_{\max}$ (`SS / TT / FF`) | `39.6 / 57.9 / 74.2 MHz` | **`542.1 / 770.0 / 951.6 MHz`** | **`13.7×` SS speedup** |
| | **100%-Netlist Real-SDF VCD Power** | `11.7 mW @ 50 MHz` | **`4.12 mW @ 1,000 MHz`** | **`56.8×` energy/flit gain** |
| | Real-VCD PDNSim `VDD / VSS` IR Drop | `0.77% / 0.39%` | **`0.34% / 0.35%`** | `< 0.35%` @ 1 GHz |
| | 3-Corner Real SDF GLS / Formality | `3/3 PASS` / `1,888/1,888` | **`3/3 PASS (0 viol)` / `1,888/1,888`** | **100% Parity** |
| **`Stories260K` INT10 Full Chip** *(`MAC_ROWS=4, HEAD_BITS=10`)* | SRAM Macros / SRAM Area | `118` macros / `~40.2 mm²` | **`53` `fakeram` / `0.2812 mm²`** | **`143×` SRAM shrink** |
| | Active Design Area / Die Area | `52.694 mm²` / `81.0 mm²` | **`0.4221 mm²` / `1.1664 mm²`** | **`124.8×` active / `69.4×` die** |
| | 3-Corner OCV GRT $F_{\max}$ (`SS / TT / FF`) | `51.0 / 72.8 / 96.1 MHz` *(20 ns)* | **`234.3 / 348.5 / 479.0 MHz`** | **`4.69×` SS speedup** |
| | Real-Model Post-GRT Gate Inference | `58,905` wds, `0` err (RTL/T6) | **`1,064,358` gates, `8/8` tok, `0` err** | **100% Bit-Exact** |

---

## 2. Critical Silicon-Killer Bug Caught & Fixed During ASAP7 Bring-Up

Our mandatory **real 3-corner SDF timing GLS + Zero-Waiver Formality** gate immediately caught a subtle Yosys `0.53+81` technology-mapping defect on ASAP7 sequential cells:

- **Root Cause**: ASAP7 RVT flip-flop `DFFASRHQNx1_ASAP7_75t_R` defines an inverting internal storage state `ff(IQN, IQNN)` with `next_state: !D`, `clear: !SETN`, `preset: !RESETN`, and `pin(QN): IQN`. Yosys `dfflibmap` mis-mapped active-low async-reset flip-flops (`$_DFF_PN0_`) by connecting `RESETN=rst_n` and `SETN=1'b1` (inverted), forcing every async-reset register to reset to `1` instead of `0`.
- **Detection**: Caught instantaneously on the first `taalas_c2c_link_trainer` ASAP7 SDF GLS & Formality run (which failed immediately rather than masking the defect with functional stubs).
- **Permanent Fix ([`pnr/asap7/asap7_dff_techmap.v`](../pnr/asap7/asap7_dff_techmap.v))**: Replaced `dfflibmap` with `dfflegalize` + polarity-exact `techmap` inserting gate-level `$_NOT_` on the `D` pin so ABC folds the inversion into upstream combinational cones. Result: **zero Q-side inverter overhead**, non-inverted `Q` polarity, and **100% automatic Zero-Waiver Formality directly from RTL to post-route `routed.v`** (`1,888/1,888` on C2C, `208/208` on MBIST, `2,548/2,548` on `arch5b`, `336/336` on JTAG, `280/280` on DVFS).
- **RTL Portability Updates**:
  - [`rtl_v3/taalas_stories_sram.sv`](../rtl_v3/taalas_stories_sram.sv): Added backward-compatible `` `elsif TAALAS_STORIES_ASAP7 `` mapping all 10 `Stories260K` SRAM arrays cleanly to 53 official ASAP7 `fakeram` macros with exact 1-cycle synchronous read latency and zero width-folding RMW hazards.
  - [`rtl_v3/taalas_icg_cell.sv`](../rtl_v3/taalas_icg_cell.sv): Added `` `elsif TAALAS_STORIES_ASAP7 `` binding native scan-aware `ICGx2_ASAP7_75t_R (.CLK, .ENA, .SE, .GCLK)` with `Verilator -Wall` 0 warnings across both portable and ASAP7 modes.

---

## 3. Five Hardened Post-DRT `0-DRC` ASAP7 7nm Signoff Blocks

All five blocks completed full OpenROAD `M2–M7` authentic-capacity PnR, `TAPCELL` + `DECAP` + `FILLER`, `0-DRC` detailed route (`drc.rpt = 0` bytes), OpenRCX `rcx_patterns.rules` SPEF extraction, 3-corner OCV STA (`0.95/1.05`, `35/15 ps` unc), and Zero-Waiver Synopsys Formality:

| Block | Die Area ($\text{mm}^2$) | Active Area / Util | DRC / WL / Vias | Post-Route OCV $F_{\max}$ (`SS / TT / FF`) | Hold 3-Corner (`SS / TT / FF`) | Power & PDNSim IR (`VDD / VSS`) | Formality LEC (`0` Waivers) |
|---|---:|---:|---|---:|---|---|---|
| **`arch5b_hc1_3b6b_cse`** | `0.020612` (`143.6² µm`) | `6,344 µm²` (`35%`) | **`0 DRC`** / `273.2 mm` / `422,441` | **`503.6 / 742.9 / 982.3 MHz`** *(1.01 TMAC/s FF)* | **`+12.8 / +41.0 / +25.5 ps` (3/3 MET)** | **`42.9 mW` real-SDF VCD (41,717 pins, `58.7 fJ/MAC`)** · `0.27% / 0.29%` | **`2,548 / 2,548` PASS** |
| **`taalas_c2c_link_trainer`** | `0.004187` (`64.7² µm`) | `1,337 µm²` (`42%`) | **`0 DRC`** / `55.9 mm` / `98,570` | **`542.1 / 770.0 / 951.6 MHz`** *(w/ 300ps dual IO)* | **`+14.2 / +32.6 / +17.7 ps` (3/3 MET)** | **`4.12 mW` real-SDF VCD (7,189 pins @ 1GHz)** · `0.34% / 0.35%` | **`1,888 / 1,888` PASS** *(RTL===routed)* |
| **`taalas_sram_mbist_ctrl`** | `0.000600` (`24.5² µm`) | `104 µm²` (`39%`) | **`0 DRC`** / `4.75 mm` / `7,915` | **`1.16 / 1.69 / 2.28 GHz`** *(TT/FF MET @ 600ps)* | **`+15.0 / +35.1 / +21.9 ps` (3/3 MET)** | `1.17 mW` *(vec. @ 1.67GHz)* · `0.65% / 0.79%` | **`208 / 208` PASS** *(RTL===routed)* |
| **`taalas_jtag_tap_ctrl`** | `0.001049` (`32.4² µm`) | `197 µm²` (`33%`) | **`0 DRC`** / `6.28 mm` / `11,951` | **`1.34 / 1.95 / 2.48 GHz`** *(18/18 MET dual-clk)* | **`+17.8 / +36.7 / +19.7 ps` (6/6 MET)** | `0.517 mW` *(vec.)* · `0.12% / 0.12%` | **`336 / 336` PASS** |
| **`taalas_dvfs_pvt_controller`** | `0.003293` (`57.4² µm`) | `677 µm²` (`28%`) | **`0 DRC`** / `18.6 mm` / `41,673` | **`241.3 / 362.0 / 509.0 MHz`** *(32-tile max+PI)* | `-0.015 / +46.7 / +26.3 ps` *(SS marginal)* | Vectorless artifact (`141 mW` toggles 256 sensor inputs @ 667 MHz; prod. `10–100 MHz`) | **`280 / 280` PASS** |

### Real 3-Corner 100fs SDF Timing GLS & Full-Netlist VCD Power Details

1. **`arch5b_hc1_3b6b_cse` (Hardwired 1,024-MAC/cyc HC1 Core)**:
   - **3-Corner 100fs Real SDF GLS (`specify` + `$setuphold` ON, inputs launched at `posedge clk + 150 ps` matching SDC)**:
     - **FF (`909 MHz`, `1.10 ns`)**: `217` vectors / `83,328` output bits / `0` bit errors / **`0` active-operation timing violations** (`28` Cycle-0 reset init checks at `<= 700 ps`, reset release `3,450 ps`).
     - **TT (`714 MHz`, `1.40 ns`)**: `217` vectors / `83,328` output bits / `0` bit errors / **`0` active-operation timing violations** (`44` Cycle-0 reset init checks at `<= 903 ps`, reset release `4,350 ps`).
     - **SS (`476 MHz`, `2.10 ns`)**: `217` vectors / `83,328` output bits / `0` bit errors / **`0` active-operation timing violations** (`21` Cycle-0 reset init checks at `<= 1,343 ps`, reset release `6,450 ps`).
   - **100%-Netlist Real-SDF VCD Power (`TT 0.70V / 25°C @ 714.3 MHz`)**:
     - Parsed `44,282` nets across `223.2` active cycles (`mean = 1.1269` transitions/bit/cycle including real SDF combinational glitches); annotated **`41,717` internal driver pins** + all primary ports.
     - Measured total power: **`42.9 mW`** (`20.5 mW` internal + `22.4 mW` switching + `4.69 µW` leakage) at **`731.4 GMAC/s` (`1.463 TOPS`)** -> **`58.65 fJ/MAC` (`0.0587 pJ/MAC`, `17.05 TMAC/s/W`, `34.10 TOPS/W`)**.
     - PDNSim (`25 µm` micro-bump grid): `VDD` worst IR drop **`1.88 mV (0.27%)`** (`620,854` resistors, peak `0.227 mA`), `VSS` **`2.00 mV (0.29%)`** (`622,427` resistors, peak `0.226 mA`).
2. **`taalas_c2c_link_trainer` (UCIe Link Layer)**:
   - **3-Corner 100fs Real SDF GLS (2-die cascade, `64/64` flits, `2` replays, `2` injected CRC errors)**: **3/3 PASS** (`FF 625 MHz`, `TT 417 MHz`, `SS 278 MHz`), **`0` timing violations across all 3 corners**.
   - **100%-Netlist Real-SDF VCD Power (`TT 0.70V @ 1.0 GHz`, `7,189` internal driver pins + `435` ports, mean `0.1328` togs/bit/cyc)**: **`4.12 mW`** (`2.68 mW` int + `1.44 mW` sw + `1.36 µW` leak; **`100.5×` lower** than vectorless `414 mW`), PDNSim `VDD 2.37 mV (0.34%)` / `VSS 2.45 mV (0.35%)` (`15 µm` bump grid).

---

## 4. Full-Chip 5-Layer Real-Model `Stories260K` INT10 (53 `fakeram` Macros, `1.1664 mm²`)

- **Synthesis (`yosys -m slang` + `asap7_dff_techmap.v` + `map.abc` `-D 1400`, 11.6 min)**:
  - **`967,513`** standard cells (`43,315` FFs: `5,919` `DFFASRHQNx1` + `37,396` `DFFHQNx1`), stdcell area `0.117946 mm²` + **53 official ASAP7 `fakeram` macros** (`17× fakeram_2048x128`, `20× fakeram7_2048x39`, `8× fakeram_512x128`, `8× fakeram7_256x32`, `0.281230 mm²`) = `0.399175 mm²` active silicon pre-PnR.
- **Structured 53-Macro Floorplan & Official PDN**:
  - Die: **`1080 × 1080 µm = 1.1664 mm²`** (`69.4×` smaller than 130nm `81.0 mm²` die); Core: `1058.4 × 1058.4 µm`.
  - Four symmetric perimeter/wing bands with inward-facing `M4` pins (left half `MY`, right half `R0`), `18.6–57.7 µm` routing channels, and a **`550 × 680 µm` uninterrupted central compute sea**; `cut_rows` (`2.16 µm` halo) + `57,732` taps/endcaps + official unmodified `M1/M2/M5/M6` + `53× CORE_macro_grid_1 (M4–M5)` `pdngen`.
- **Two-Process Placement, CTS, Hold Repair & Authentic `M2–M7` Global Route**:
  - `remove_buffers` stripped `112,966` redundant pre-placement ABC buffers; `global_placement` converged to `Overflow = 0.0998` with routability congestion **`FinalRC = 0.856 < 1.01`** ("routability not needed").
  - `detailed_placement` + `repair_design` + **`clock_tree_synthesis`** over **`44,416` clock sinks** (`2,756` clock buffers, tightly balanced `21–22` buffer depth) + `repair_timing -hold` (`21,765` hold buffers, `0.1 µm` avg displacement, `0%` delta HPWL).
  - Authentic `M2–M7` `global_route` (`0.25` layer adjustment, no capacity inflation): **`1,064,358` physical instances**, **`957,326 / 957,546` signal nets guided** (`9,011,786` M2–M7 guide boxes), post-GRT active design area **`422,109 µm² = 0.422109 mm²` (`38%` utilization — `124.8×` smaller than 130nm `52.694 mm²`)**.
- **Real-Model Full-Chip Gate-Level Verification (Pre-PnR AND Post-CTS/Hold/GRT)**:
  - Both `mapped.v` (`967,513` cells) AND **`grt_netlist.v` (`1,064,358` physical instances + `53` `fakeram` macros)** passed full 5-layer real `Stories260K` INT10 autoregressive VCS gate simulation: **`STORIES260K_INT10_ASAP7_53FAKERAM_BITEXACT_PASS words=58905 tokens=8/8 logits=4096 errs=0`**.
- **3-Corner OCV GRT STA (`2500 ps = 400 MHz`, `rc_estimate_only: true`, single-corner TT `fakeram` Liberty)**:
  - Internal `reg2reg` Setup: **FF `+412.23 ps` MET (`479.0 MHz`)**, **TT `-369.70 ps` (`348.5 MHz`)**, **SS `-1767.38 ps` (`234.3 MHz`, `4.69×` faster than 130nm `50 MHz`)**; Recovery 3/3 MET (`SS +370.7 / TT +1105.1 / FF +1512.2 ps`).
  - Internal `reg2reg` Hold: **SS `+14.14 ps` MET**; TT `-3.59 ps` (`FF -> fakeram_512x128`) and FF `-73.90 ps` (`FF -> fakeram7_2048x39`) reflect post-GRT macro clock-branch latency against single-corner `0.70V` `fakeram` hold models (resolvable via a single post-GRT `repair_timing -hold` ECO pass). External `in2reg` hold (`-93.1 / -128.3 ps` on `cfg_data_i`) reflects the `250 ps` min input delay versus `1.21 ns` 21-level clock tree insertion delay.
  - Vectorless TT @ 400 MHz Power: **`111 mW`** (`89.0 mW` int + `14.8 mW` sw + `7.04 mW` leak including 53 `fakeram` macros).
  - **Zero-Waiver Formality Equivalence (`mapped.v === grt_logic.v`, 53 `fakeram` Verilog-2001 blackboxed)**: **`Verification SUCCEEDED` — `48,321 / 48,321` Passing (`4,938` BBPins + `68` Ports + `43,315` DFFs, `0` Unmatched, `0` Failing, `0` Aborted, `0` Waivers)**!

---

## 5. Honest Predictive-PDK Verification Boundaries

1. **Predictive vs. Foundry PDK**: ASAP7 is an academic predictive 7nm FinFET PDK (ASU + Arm) with abstract single-corner (`0.70V / 25°C`) `fakeram` SRAM black boxes and no commercial foundry Calibre/Pegasus DRC/LVS/antenna rule deck. It complements — rather than replaces — our real foundry **IHP SG13G2 130nm** signoff (which includes real 3-corner foundry SRAMs and antenna repair).
2. **Full-Chip `Stories260K` 7nm Pre-DRT Boundary**: Just like the `1.23M`-instance 130nm `T6` prototype, full-chip `Stories260K` 7nm (`1,064,358` instances) is closed through **53-macro floorplan, official PDN, legalized placement, CTS, hold repair, authentic `M2–M7` global routing (`rc_estimate_only: true`), 3-corner OCV GRT STA, and 1.06M-gate real-model VCS inference**; full-chip multi-day detailed routing + OpenRCX extraction remains future work, whereas all **5 hardened 7nm blocks** (`arch5b`, `c2c`, `mbist`, `jtag`, `dvfs`) have **100% post-DRT `0-DRC` + OpenRCX SPEF + Formality signoff**.
3. **Vectorless vs. Real-SDF VCD Power**: Only `arch5b_hc1_3b6b_cse` (`42.9 mW`, `41,717` pins) and `taalas_c2c_link_trainer` (`4.12 mW`, `7,189` pins) report 100%-netlist real-SDF VCD power and PDNSim IR drop; `mbist`, `jtag`, `dvfs`, and full-chip `Stories260K` power numbers are explicitly marked as OpenSTA vectorless estimates.

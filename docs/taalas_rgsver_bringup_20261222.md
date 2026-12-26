# Stories260K on rgsver, 22 December 2026

The [machine-readable receipt](../results/taalas_20261222_rgsver_bringup.json) records the tests on `rgsver` against the changes from GitHub commit `f8c4acf`. The run used one logical CPU (49), one thread per numerical library and no GPU. Two OpenROAD jobs were active at admission. The earlier 130 nm route was left running.

## Backpressure exposed a scale read hazard

The 39-bit ASAP7 SRAM behavioral model drives an unknown output after a disabled clock edge. A stalled output can prevent the next row from issuing for many cycles. The old decoder stopped reading the scale in that interval, so the first issue after a stall could sample an invalid scale. The [decoder](../rtl_v3/taalas_stories260k_top.sv) now reads the current address on each blocked EMIT cycle, including on the last lane. Address advancement still requires an accepted issue.

The [pin-level checker](../uvm_tb/vcs/stories_rtl/tb_asap7_logits.sv) loads 58,905 INT10 words and supplies BOS only. The reference IDs and fixed-point logits stay in the scoreboard. On the first answer it blocks every vocabulary row for 17 cycles and checks its ID and signed 32-bit value throughout the stall. Across eight answers it compared 4,096 logits, checked position, answer and last flags, and saw 8,704 blocked cycles. Zero values mismatched. Changing only the reference at zero-based index 317 produced the expected mismatch (838410 versus 1000000000). VCS returned zero on that fatal path, so the launcher checks the diagnostics and the exact pass marker.

The two 128-bit ORFS simulation declarations contain no behavior. The [simulation adapters](../uvm_tb/vcs/stories_rtl/asap7_fakeram_sim.sv) parameterize the official synchronous model for both depths and retain its unknown-state behavior. These adapters provide functional RTL evidence only. The 39-bit and 32-bit views are checked by digest after newline normalization. The previous gate test counted logit handshakes and compared tokens. The new per-logit result applies to this RTL build. A mapped or routed netlist needs its own run.

## Commercial simulation

| Check | Observed result |
|---|---|
| Verilator 5.018 | 8/8 commercial modules passed strict lint |
| C2C VCS tmerge | 96/96 flits, six replays, five CRC errors, one retrain per endpoint, zero scoreboard errors |
| SG13G2 SoC VCS tmerge | T1–T8 passed, zero assertion failures, 35/35 CSR offsets, CRC-32 `0x0f61720f` |
| Generated tokens | 403, 407, 261, 378, 432, 383, 286, 261 |
| Instrumented assignments | C2C 110/114, SoC 1198/1227, pin-level core 561/561 |
| URG module definition line coverage | C2C suite 89.60%, SoC suite 94.88%, individual SoC top 87.84% |
| Timing diagnostics | **4,966,144 hold messages** from the SG13G2 macro timing models |

The C2C replay array now has a single sequential writer and no simulated initialization of unwritten entries. The decoder observation point uses a pure function. Saturation and division priority branches use single-exit assignments so VCS can instrument the surrounding logic. Flash checks sample registered state on rising edges for each head. Previously, combinational checks fired eight times during the initial reset delta cycle. The suite still contains non-instrumentable testbench operations and foundry model diagnostics. No project RTL block was marked NO in the final X-Prop logs.

The SG13G2 simulation connects zero-delay RTL to SRAM timing checks. Data, address and enables can change on the same edge as the macro clock. Checks remained enabled. This run is functionally passing and **timing is unresolved**. The 4,966,144 messages are simulation events, not a count of distinct failing physical paths. Resolving timing requires actual routed delays and STA.

The [HIL runner](../sw/run_hil_bringup.py) validates the CSR map and exercises a scripted host transport. With a simulator it also invokes the SystemVerilog SoC bench and checks all eight tests and token values. A T1–T3 run without weights has a distinct marker. A missing reference file, a seven-token reference and missing simulation arguments were rejected.

## Reproduction

Use the installed VCS/URG X-2025.06-SP1 environment, PyTorch, NumPy and SentencePiece. Set `STORIES_MODEL` to the directory containing the three inputs in the receipt. Set `IHP_REF` to `ihp-sg13g2/libs.ref` at IHP Open PDK `e73adb4045731ddec21634146d536380057f6a26`. Set `ASAP7` to the [pinned ORFS platform](../pnr/asap7/README.md) and `RUN` to a fresh external run root. This host used a project-only GCC 14 wrapper forwarding `-Wno-incompatible-pointer-types -Wno-implicit-function-declaration` for VCS-generated C.

```bash
make -j1 lint-commercial hil-bringup
scripts/run_commercial_vcs.sh "$RUN/commercial"
scripts/run_asap7_logits.sh "$RUN/commercial" "$RUN/pins"
pnr/asap7/synth_stories.sh "$RUN/elaboration" elaborate
```

The [full UVM runner](../scripts/run_stories_asap7_uvm.sh) takes a head width and fresh output directory. The [Yosys mapping flow](../pnr/asap7/synth_stories.sh) takes a new directory and defaults to mapping. Run these longer jobs separately when resources permit.

## Physical implementation boundary

Slang elaboration found 17 large 128-bit macros, 20 narrow 39-bit macros, eight small 128-bit macros and eight 32-bit macros. It retained 20 verification checks. ABC loaded 169 combinational cells from the merged SS view. Mapping excludes simulation monitors only from the physical netlist and uses the [polarity-specific techmap](../pnr/asap7/asap7_dff_techmap.v). STA must read the original separate corner views.

DC X-2025.06-SP4 returned LCSH-3 reading real SS Liberty. ICC2 and Fusion Compiler reported X-2025.06-SP1-T-20250922 at version inquiry. Version discovery establishes neither licensing for a design run nor availability of a qualified physical library. The initial server receipt stops at elaboration. It makes no new full-chip DFT, routed equivalence, detailed-route, extracted STA, SDF, VCD power or IR/EM claim. ASAP7 is predictive, with a single nominal SRAM corner.

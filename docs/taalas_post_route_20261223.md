# ASAP7 post-route evidence, 23 December 2026

**MBIST timing remains open.** The routed four-bank controller demonstrates the post-DRT tools. The Stories260K run is still upstream of detailed routing. The [machine-readable receipt](../results/taalas_20261223_post_route.json) keeps the two scopes separate.

## Routed input and extracted timing

The [driver](../pnr/asap7/run_post.py) checks the routed database, Verilog, coverage table, DRC report and router log against the [earlier checkpoint](../results/taalas_20261223_staged_route.json). It requires the expected top, a routed design, a zero-length DRC report and a final zero marker count. The existing MBIST run went from 249 to 27 to 21 to 0 markers. No placement or routing was repeated.

[OpenRCX](../pnr/asap7/post_route.tcl) extracted one nominal network from the physical wires with the platform rules. The SPEF contains 720 nets, 6,734 resistance segments, 6,734 capacitances and 8,511 coupling capacitances. Each OpenSTA process loads that same SPEF with a separate RVT cell corner. The clock is propagated, period 600 ps, I/O budgets 90 ps, setup and hold uncertainty 35 and 15 ps, early and late derates 0.95 and 1.05. The three library corners share the same RC model.

| Corner | Worst max (ps) | Worst min (ps) | Max TNS (ps) | VCS selection | Scoreboard at 600 ps | Runtime timing messages |
|---|---:|---:|---:|---|---|---:|
| SS | −231.8166 | −68.0475 | −12826.9111 | max | Failed | 172 |
| TT | +33.0045 | −15.6291 | 0 | max | Passed | 0 |
| FF | +179.6528 | +13.0856 | 0 | min | Passed | 0 |

The minimum slack across path groups comes from asynchronous reset removal at `rst_n_i → _958_/SETN` in all three corners. The TT data-path minimum is positive. The SS setup path starts at bank_q[1] and ends at the D pin of the flop driving fail_exp_o[7]. SS also has a synchronous hold failure on max_addr_i[7] to last_addr_q[7]. These are separate fixes. A longer clock period alone cannot clear removal and hold.

| Corner | Clocked setup (ps) | Clocked hold (ps) | Recovery (ps) | Removal (ps) |
|---|---:|---:|---:|---:|
| SS | −231.8166 | −33.8594 | +460.6701 | −68.0475 |
| TT | +33.0045 | +1.1797 | +462.4778 | −15.6291 |
| FF | +179.6528 | +19.2913 | +452.4202 | +13.0856 |

Every corner reports seven unannotated outputs and zero partially annotated drivers. In this netlist the seven outputs are clkload0/Y through clkload6/Y. The corresponding CTS loads have only an input connected. The annotation reports are retained. The TT removal check remains active regardless of the reset release time used by the testbench.

## Dynamic and logical checks

The [VCS build](../pnr/asap7/compile_post.sh) uses a 1 ns unit and 100 fs precision including the cell models, negative delay and timing checks, and verbose SDF annotation. The override controls library precision. The VCD header independently reports 100 fs. [The testbench](../pnr/asap7/tb_mbist_post.sv) models external synchronous SRAM over the first 16 addresses of each of four banks. It checks March C-, checkerboard, byte masks, and an injected LSB error at bank 2, address 3, stage 1. Passing runs check 972 reads, 984 writes, 12 masked writes and one injected error.

SS reported setup/hold violations and failed the first status check even though the simulator exited with zero. The same SS executable completed the cases at 2 ns in a separate diagnostic run. That result does not change the nominal failure. All corners reported 647 annotated instances out of 651 and 2,046 annotated timing checks. VCS also reported missing timing checks, negative limits, ignored upward interconnect delays and delay rounding. SDF entry and elaborated check counts have different semantics. The raw warning counts are in the receipt. Neither coverage nor timing closure is complete.

[Formality](../pnr/asap7/post_fm.tcl) compared the original controller RTL directly with the routed netlist. All 208 points passed, comprising 115 ports and 93 flops. No points were unmatched. No explicit matches, cuts, waived compare points or active MBIST black boxes were used. The undriven implementation net reported by FM-399 was the cell model notifier. This proof checks logic, independently of SDF and STA.

## Activity, static IR and EM data

The [activity converter](../pnr/asap7/post_activity.py) measures edges per cycle and time high for scalar and vector signals over the post-reset TT window. Its 2,167 cycles cover all three tests. All 749 dumped bits were known throughout. The [power step](../pnr/asap7/post_power.tcl) maps 640 driven nets and 79 non-clock inputs directly. The remaining clock is controlled by SDC and checked against 4,334 VCD edges and 50% duty. Missing required activity blocks the power step. The measured workload drives a Liberty power estimate of **0.344 mW** at 0.70 V, including about 0.171 mW internal and 0.173 mW switching power. External test memories are outside the chip boundary.

PDNSim used the connected grids, 12 µm pitch, 3 µm bumps and interval 2. The following values are static estimates. The current column is the largest absolute value from the per-resistor CSV.

| Rail | Worst drop | Fraction of supply | Segments | Peak current | Layers |
|---|---:|---:|---:|---:|---|
| VDD | 1.55 mV | 0.22% | 8,555 | 147.3 µA | M5–M6 |
| VSS | 1.87 mV | 0.27% | 8,767 | 154.9 µA | M5–M6 |

Predictive ASAP7 provides no qualified EM limits in this flow. The current files support further review. The run does not establish lifetime, dynamic droop or foundry signoff.

## Running the handoff

Use the pinned external ASAP7 platform with the prepared RVT VCS timing and Formality views. Set `ASAP7` to its absolute path. Use a fresh external output directory on the EDA host. Supply the routed attempt and its original receipt. The standalone entry point assumes OpenROAD, VCS, the configured C/C++ compiler and Formality are in the environment. The server adapter runs OpenROAD in a network-isolated container with read-only inputs. One thread and one stage are active at a time.

```bash
python3 -B pnr/asap7/run_post.py mbist "$ROUTE" \
  results/taalas_20261223_staged_route.json "$OUT"
python3 -B pnr/asap7/test_post_guards.py "$ROUTE" "$OUT" "$SCRATCH"
python3 -B pnr/asap7/run_post.py stories "$ROUTED_ATTEMPT" "$ROUTE_ROOT/drt.json" \
  "$STORIES_OUT" --plan "$MACRO_PLAN" --vectors "$VECTORS"
```

The CLI exits with 2 when evidence has gaps. Inspect `receipt.json` for the failing corner or blocked measurement. The [replay tests](../pnr/asap7/test_post_guards.py) perturb copies in a private temporary directory. The driver refuses stale input hashes and existing output directories. A bad TT simulation blocks use of the VCD for power. STA violations stay in the receipt while independent checks continue.

The full-chip configuration keeps MAC_ROWS=4, HEAD_BITS=10, the 2,500 ps constraint, 53 single-corner fakeram views and all 4,885 non-clock SRAM input endpoints. It uses the existing [pin scoreboard](../uvm_tb/vcs/stories_rtl/tb_asap7_logits.sv) for 58,905 model words, 8 tokens, 4,096 logits and 8,704 backpressure cycles. The TT VCD is limited to 64 cycles following acceptance of the prompt. It samples early inference activity only. The RAM simulation models are behavioral and Formality treats the four RAM types as paired interfaces. VCS parsed the gated testbench and RAM simulation views. Formality read the four RTL files and interface stubs, warning about the initial block that rejects unsupported geometry. No full-chip elaboration was performed in that check. The full-chip SDF, macro timing, VCD coverage, equivalence and rail results remain unverified until routed artifacts exist.

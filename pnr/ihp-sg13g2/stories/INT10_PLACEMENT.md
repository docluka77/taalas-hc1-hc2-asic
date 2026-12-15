# Stories260K INT10 physical implementation at 20 ns

This is a checkpoint of the 4-row top on SG13G2, with propagated clocks,
after legalization and before signal routing. The 9 mm by 9 mm outline,
20 ns period, input and output delays, reset exception and Liberty inputs
are unchanged. The placement estimate cannot establish a silicon frequency.

## Controlled comparison

Both variants start from the same ports.odb and SS timing report. They
differ only in the local branch repair during the handshake stage.

| Handshake variant | SS setup | TT setup | FF setup | SS hold | TT hold | FF hold | Failing setup pins |
|---|---:|---:|---:|---:|---:|---:|---:|
| Existing branches | -0.3971 | 4.8673 | 6.4498 | 0.1567 | 0.0879 | 0.0435 | 2 |
| Shortened local branches | 1.0590 | 4.8673 | 6.4498 | 0.1567 | 0.0879 | 0.0435 | 0 |

Slack values are in ns. All six extrema come from full-top reports.
The two detours span 4557.503 and 6606.337 microns along the placed
buffer chains. Their endpoints are 15.743 and 17.663 microns apart in
Manhattan distance. Removing eight private repeaters kept both branches
of each shared fork driven. The post-ECO area reported by OpenROAD is
52.693804 square mm, including macros. See the accompanying JSON for
clock checks and input hashes. VDD and VSS connectivity was checked
again. No IR drop or EM conclusion follows from this check.

## Reproduction

Use the same mapping and physical run environment as the four-row top.
Run through batch3, strengthen and ports. Use an isolated output directory
with the same floor.inputs.json, ports.odb and ports.ss.max.rpt for the
second run. Retain repair.odb and retap.odb for the connectivity audit.

```bash
bash run.sh 10 handshake fold_local
python3 -B endpoint_budget.py "$OUT" handshake
bash audit_releaf.sh 10 handshake
bash run.sh 10 audit_power handshake
cp "$OUT/audit_power.log" "$OUT/handshake.power.log"
bash run.sh 10 route_global handshake
python3 -B endpoint_budget.py "$OUT" route_global
python3 -B routed_receipt.py "$OUT" handshake "$OUT" "$VIEWS" "$CORNERS"
```

Omit fold_local for the baseline. The optional pass uses the slow setup
report only to select candidates, verifies each chain against OpenDB and
skips shared or ambiguous removals. The configuration pass identifies
the mapped mux data input on either polarity, verifies the source bit
and moves private delay cells from the common tail. The pass remeasures
the four input buses separately. The ready output keeps its original
driver. The internal load can receive a shorter identity-buffer branch.

Global routing and routed-RC timing now use two OpenROAD processes. If
the second process fails, copy the intact export, its manifest, inputs
and floor.inputs.json to a fresh OUT, retain the original logs, then run
`bash run.sh 10 replay_global`. The export includes route_global.odb,
route.guide, route.segments, route_global.inputs.json and
route_global.export.log. Keep route_global.export.sha256 with those
files. Routing guides alone are insufficient for replay.

## Evidence boundaries

OpenROAD v2.0-17598-ga008522d8 used one CPU for this candidate, with
17 GiB for handshake and 21 GiB for the supply audit. The library checks
cover 118 SRAM clocks and 43,303 register clocks at SS, TT and FF.
The fast corner combines -40 C standard cells with -55 C SRAMs.
The connectivity check contracts identity buffers and delay cells. It
does not replace logic equivalence, DRC, LVS or extracted timing.
Clock uncertainty, board-level I/O and asynchronous reset release need
separate budgets. The existing flow excludes rst_n and uses nominal I/O
delays. A clean detailed route and parasitic extraction remain necessary.

Use `route_progress.py` to distinguish the router's complete iteration
totals from the truncated per-type marker lists. Use `track_pins.py`
to compare SRAM landing rectangles against preferred Metal2 track
centers. Off-track access can still be legal.


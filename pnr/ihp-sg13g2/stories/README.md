# Stories260K physical implementation on IHP SG13G2

See the [revised INT10 placement and routing study](revised_route.md).

See the [revised datapath and full-model replay](datapath.md).

See the [global routing and input hold experiments](routing.md).

See the [INT10 spatial tree and Flash path measurements](spatial.md), the [clock distribution and hold repair follow-up](clock_repair.md) and [measured results](clock_results.json).

The starting point is the [four-row pipeline](../../../docs/stories_pipeline.md).
Use one mapped netlist and one output directory per LM head precision. The
scripts implement the full Stories top with the real SRAM abstracts. They
do not include package pads, a board, or the 32-layer HC1 reticle.

## Measured results

[Machine-readable results](results.json) include the mapped input hashes,
per-suite event hashes, timing endpoints and connectivity checks. Both
precisions passed VCS/UVM replay against the independent integer model.
Each ran smoke (30 positions), greedy (162), long (512) and quality
(1,536). Per precision that covers 11,200 layer outputs, 412,016,640
intermediate bits and 36,700,160 logit bits. All eight event files also
matched their previous same-precision runs byte for byte.

| LM head | FP32 top-1 agreement, quality | Mean KL, nats | FP32 top-1 agreement, long | Mean decode cycles, long |
|---|---:|---:|---:|---:|
| INT8 | 1523/1536 | 0.00042939 | 503/512 | 14059.5 |
| INT10 | 1529/1536 | 0.00035645 | 501/512 | 14059.5 |

The 512-position case includes a 256-position prompt and measures 256
successive decode intervals. INT10 improves aggregate quality agreement
but loses two agreements on this particular long case. The cycle counts
come from simulation. At 50 MHz they would imply roughly 3,556 decode
tokens/s. None of the placements met that clock target.

### Physical measurements

The chosen outline is 81 mm². Area below sums cell and macro footprints.
INT8 has 110 SRAM macros and INT10 has 118. Each has 272 signal ports.
At floorplan PDN generation both supply grids passed connectivity with
zero reported failed vias. Both INT10 post-CTS audits also passed VDD and VSS connectivity with placed cells.

Each slack triplet is SS / TT / FF in ns at a 20 ns period. All rows
use placement RC. Only the CTS rows use propagated clocks.

| Checkpoint | Area (mm²) | Setup | Hold |
|---|---:|---|---|
| INT8 legal | 42.8144 | −161.9616 / −74.4247 / −44.0494 | +0.3226 / +0.2034 / +0.1361 |
| INT8 repair 1500 µm | 46.1404 | −21.5382 / −10.4948 / −3.6694 | +0.2857 / +0.1838 / +0.1214 |
| INT10 legal | 45.2122 | −319.3853 / −258.1819 / −207.8656 | +0.3067 / +0.1938 / +0.1297 |
| INT10 repair 350 µm | 52.4700 | −28.9318 / −14.7407 / −6.2344 | +0.1675 / +0.1211 / +0.0893 |
| INT10 repair 1500 µm | 48.7910 | −16.2677 / −5.8528 / −0.4760 | −0.0609 / −0.0219 / −0.0016 |
| INT10 restore three delays | 48.7910 | −16.2677 / −5.8528 / −0.4760 | +0.1591 / +0.1291 / +0.1040 |
| INT10 CTS | 49.2506 | −16.3959 / −7.9459 / −5.3048 | −14.3454 / −13.1769 / −12.4558 |
| INT10 clustered CTS | 49.3670 | −16.3467 / −6.7229 / −4.1126 | −18.1176 / −17.2612 / −16.6285 |

The two INT10 repair trials started from the same legal placement.
The longer limit inserted 80,689 buffers versus 223,721 and saved
3.679 mm². Thread counts also differed (three versus four). Both trials
moved the worst slow setup path away from the KV SRAM controls. With
the longer limit it runs through the [Flash accumulator](../../../rtl_v3/taalas_flash_decode_attention.sv)
from the rescale decision to the next accumulator. INT8 still has a
history-valid to partial-dot-product path. Both need work at 20 ns.

All three repairs changed delay masters, so the strict comparison failed
in each case. Contracting the verified identity delays gave matching
logic signatures. The targeted INT10 edit restored three SRAM data delays
and displaced cells by 7.6 µm in total. All 1,115,188 exported records
matched the preceding placement apart from those three master names.

### What changed after clock insertion

Both trees passed detailed placement. An independent traversal reached
all 40,177 flop clocks and 118 SRAM clocks from `clk`. All original
masters and non-clock signal connections matched the pre-tree export.
The checker verifies non-inverting drivers in the three libraries and
counts balancing loads separately. Each load must have a clock input
and an open output. Supply pins are outside this comparison.

| Tree | Buffers | Balancing loads | Buffers traversed per functional sink |
|---|---:|---:|---|
| Default | 9474 | 5097 | 15 for all 40,295 |
| Clustered | 10342 | 6390 | 16 for 1,150 and 17 for 39,145 |

Keep the default tree as the comparison point. Clustering buys only
0.0492 ns of slow setup slack and makes the worst hold slack 3.7722 ns
more negative. The endpoints differ. On the default tree, the worst slow
hold path starts at `token_i[2]`. Data arrives at 1.2078 ns, the capture
clock arrives at 15.4635 ns and the library requires another 0.0897 ns.
The external timing budget needs a specified host launch clock, board
delays and I/O cells. The zero-delay constraint remains unchanged here.

On the clustered tree the worst slow hold path is internal. It ends on
KV group 0, bank 0, address bit 7. The launch and capture clock delays
are 14.5427 and 21.3115 ns. STA reports an unusually large 18.6731 ns
library hold term. The slow SRAM address constraint table ends at
0.5952 ns on both transition axes. The expanded clock paths below explain the large term.

### Internal paths and SRAM transition limits

A separate pass reloaded each placed database, propagated the clock and
restricted both ends to the 40,295 sequential instances, including SRAM.
The clock period, wire model and I/O constraints stayed the same.

| Tree | Internal setup SS / TT / FF (ns) | Internal hold SS / TT / FF (ns) |
|---|---|---|
| Default | −16.3959 / −6.6148 / −0.9997 | −4.2382 / −4.7248 / −4.9129 |
| Clustered | −16.3467 / −6.1737 / −0.5508 | −18.1176 / −17.2612 / −16.6285 |

For the worst internal slow hold path in each trial, an independent
bilinear calculation used the SRAM address hold table and the printed
clock and data slews. Both axes span 0.0080 to 0.5952 ns.

| Tree | KV group, bank, address bit | Clock slew (ns) | Data slew (ns) | STA hold term (ns) | Recomputed (ns) |
|---|---|---:|---:|---:|---:|
| Default | 1, 5, 6 | 7.3836 | 0.0882 | 7.6250 | 7.624941 |
| Clustered | 0, 0, 7 | 18.5467 | 0.1097 | 18.6731 | 18.672454 |

Both clock slews are far outside characterization. The calculation
explains the reported values. Physical hold requirements at those
slews remain unknown. In the default tree the last buffer output has
0.0997 ns slew, rising to 7.3836 ns at the macro clock pin. The clustered
case goes from 0.2973 to 18.5467 ns. Prioritize local clock drivers at
the macro pins, limit leaf wire length and recheck with routed RC before
adding SRAM data delays. Also review the root connection and external
launch assumptions. The default slow path already spends 11.49 ns
reaching the root buffer output in this placement model.

The worst default internal slow setup path now runs from `es[9]` to
`key[511]`. Recheck that path and the Flash recurrence after clock repair.
Both trees still fail the 20 ns target. No signal route, extraction,
IR/EM analysis, or gate simulation is claimed for this full top.

### Run integrity

An early INT8 run encountered a script error after writing the timing
reports. Reloading the legal database reproduced all six reports byte
for byte. Some pin exports also needed reruns. The runner now snapshots
Tcl files and parses the entire shell stage before invoking OpenROAD.
On the clustered power audit the outer shell failed at its trailing
log check after OpenROAD had completed. The independent log check
confirmed both grid messages, the completion marker, matching inputs
and no reported grid errors for both trees. The updated runner also
re-exported the default CTS pins byte for byte.

## Reproduce the physical run

Use OpenROAD v2.0-17598-ga008522d8 or a compatible build. Set `VIEWS` to
the directory with the typical Liberty files, technology, standard cell
and SRAM LEFs, `make_tracks.tcl` and `setRC.tcl`. Set `CORNERS` to the
directory with the slow and fast Liberty files. Use the maps produced by
`stories_map.py` at 20 ns. The runner checks the mapping input hashes
against the current RTL and library files and records the netlist hashes.

```bash
set -euo pipefail
flow=$PWD/pnr/ihp-sg13g2/stories
bits=10
export MAP=$BASE/map$bits OUT=$RUN/int$bits THREADS=2
export MAX_WIRE_UM=1500
for stage in floor pdn place legal repair spread; do
    bash "$flow/run.sh" "$bits" "$stage"
done
python3 -B "$flow/audit_floor.py" "$bits" "$OUT/floor.log" "$OUT/pdn.log" "$OUT"
python3 -B "$flow/check_reports.py" "$bits" "$OUT/floor.log" "$OUT/pdn.log"
python3 -B "$flow/timing.py" "$OUT" legal
python3 -B "$flow/timing.py" "$OUT" repair
```

Repeat with `bits=8`. Keep the output directories separate. The floorplan
uses a 9 mm square outline with about 100 µm edge clearance. The four KV
groups occupy paired rows with data pins facing the channel. Weight banks
and auxiliary memories occupy the next four rows. The four wide embedding
macros sit above them. The row origins follow the 25.2 µm supply pitch so
the short Metal4 power landings overlap TopMetal2. Check actual snapped
rectangles, terminal assignments, both grid connectivity reports and the
failed via report. These checks alone do not quantify IR drop or EM.

The placement target density is 0.43 with a stopping overflow of 0.12.
The legal checkpoint retains the buffers already in the mapped
netlist. Repair limits signal fanout to 24 and wire length to 350 µm
by default, with 5% slew and capacitance margins. The example overrides
that length to 1500 µm. Keep one output directory per wire limit. Always inspect the post-repair
reports. Meeting a placement density target does not establish routability.

The STA comparison keeps the map's 20 ns clock, zero external delays,
buf_2 input drive, 5 fF output load and asynchronous reset exception.
SS and TT use matching cell and SRAM temperatures. FF combines −40 °C
cells with −55 °C SRAM. Placement RC is estimated using the platform
wire model. Legal and repair use ideal clock arrival. The
`cts` stage builds an obstruction-aware tree and uses propagated clocks.
Review the six worst paths with `timing.py`. A negative slack is retained
as a result and sets `all_reported_paths_met` to false. The report does
not check recovery/removal, exhaustive exception coverage, or extracted
routing parasitics.

## Reproduce the functional checks

Run the [VCS suite](../../../docs/stories_pipeline.md#reproduction) in
a fresh directory for each precision. The ordinary checker replays the
event stream against the independent fixed-point and PyTorch models.
The extra comparison below also requires identical image and dataset
hashes, completion and clean UVM counts, and every event byte matching
a previous verified run of the same precision.

```bash
python3 -B -m unittest discover -s "$flow"
python3 -B "$flow/verify.py" --bits "$bits" --views "$VIEWS" --corners "$CORNERS" \
    --mapped "$MAP" --new "$RUN/v$bits/stories_rtl" --old "$BASE/v$bits/stories_rtl"
```

These are RTL simulations using synchronous SRAM models. Physical repair
changes the placed netlist. A matching RTL trace does not validate the
inserted buffers or clock tree. Gate equivalence and timing simulation
remain separate checks.

## Compare physical connectivity

The repair checkpoint precedes legalization. Direct legalization of the
350 µm INT10 trial failed, so the reported trials use the `spread` stage
to run incremental placement at density 0.52 and overflow target 0.08,
followed by legalization and placement checks. The `legal_repair` stage
is an alternative for trying direct legalization. Each launcher invocation
takes a private copy of its Tcl files before running OpenROAD.

```bash
python3 -B "$flow/test_graph.py"
for checkpoint in legal repair; do
    bash "$flow/run.sh" "$bits" pins "$checkpoint"
done
args=("$VIEWS/sg13g2_stdcell_typ_1p20V_25C.lib"
      "$OUT/legal.pins.tsv" "$OUT/repair.pins.tsv"
      --cross-lib "$CORNERS/sg13g2_stdcell_slow_1p08V_125C.lib"
      --cross-lib "$CORNERS/sg13g2_stdcell_fast_1p32V_m40C.lib")
python3 -B "$flow/delays.py" "$OUT/legal.pins.tsv" "$OUT/repair.pins.tsv" > "$OUT/delays.json"
# A strict mismatch returns a failure status. Inspect it before continuing.
if ! python3 -B "$flow/graph.py" "${args[@]}" > "$OUT/strict.json"; then
    python3 -B -c 'import json,sys; assert json.load(open(sys.argv[1]))["match"] is False' "$OUT/strict.json"
    echo "Review the delay substitutions before the relaxed comparison."
fi
```

Run the relaxed check separately after examining the expected nonzero strict exit.
The strict graph keeps the identity and family of delay cells. It contracts
ordinary non-inverting buffers and permits drive changes within a named
standard-cell family when the parsed logical declarations match. It hashes
the sorted terminal sets, port directions, disconnected terminals and
remaining cell identities. Signal net names can change. Power and ground
terminals are excluded. The second comparison also contracts two specific
delay families, after checking the Liberty pin directions and identity
function at all three corners. Report both outcomes. A match in this mode
can coexist with changes in hold margin.

```bash
python3 -B "$flow/graph.py" "${args[@]}" --allow-identity-delays > "$OUT/logic.json"
python3 -B "$flow/collect.py" "$bits" "$OUT" repair "$OUT/spread.log" \
    --completed spread --repair-log "$OUT/repair.log" \
    --graphs "$OUT"/{strict,logic,delays}.json
```

This check is limited to the transformations above. It does not replace
formal equivalence, post-CTS timing, power-grid verification after cell
insertion, detailed routing, extraction, or gate-level simulation.

## Restore a replaced SRAM data delay

The 1500 µm INT10 placement exposed three short data paths. For that
checkpoint the following sequence selects only negative min paths in the
three reports, checks the original and resized masters by exact instance
name, restores one delay per affected data bit, legalizes, and reloads the
saved database in a fresh process for STA. The selection is limited to the
reported paths. Recheck all corners after each edit. The selector refuses
a different path shape or an empty target set.

```bash
python3 -B "$flow/test_hold.py"
bash "$flow/run.sh" 10 hold
bash "$flow/run.sh" 10 hold_sta
bash "$flow/run.sh" 10 pins hold
python3 -B "$flow/check_hold.py" "$OUT"
python3 -B "$flow/timing.py" "$OUT" hold
```

The final connectivity check compares every exported signal pin and net
name against the preceding repaired checkpoint, allowing only the selected
master replacements. Use `bash "$flow/run.sh" 10 cts hold` to start the
optional clock-tree stage from this checkpoint. Without the last argument
CTS starts from the pre-ECO repair checkpoint.


## Audit a clock tree

Use separate output directories for the two clock-tree trials. Start each
with the same `hold.odb` and `floor.inputs.json`. The plain `cts` stage
uses an obstruction-aware tree. The `cts_cluster` variant also enables
sink clustering. Both save `cts_prelegal.odb` before detailed placement.
Only use `cts.odb` after checking the completion marker. Set `PRE` to
the directory containing the pre-tree export, and `OUT` to the selected
trial. The audit reloads the saved placement, exports signal pins and
checks both grids without the floorplanning option.

```bash
trial=cts_cluster
bash "$flow/run.sh" 10 "$trial" hold
python3 -B "$flow/collect.py" 10 "$OUT" cts "$OUT/$trial.log" --completed "$trial"
bash "$flow/run.sh" 10 internal
python3 -B "$flow/timing.py" "$OUT" internal
# This diagnosis requires the worst SS min path to end on the narrow SRAM address bus.
python3 -B "$flow/slew.py" "$OUT/internal.ss.min.rpt" \
    "$CORNERS/RM_IHPSG13_1P_4096x16_c3_bm_bist_slow_1p08V_125C.lib"
bash "$flow/run.sh" 10 audit_cts
python3 -B "$flow/check_cts.py" "$PRE/hold.pins.tsv" "$OUT/cts.pins.tsv" \
    "$CORNERS/sg13g2_stdcell_slow_1p08V_125C.lib" \
    "$VIEWS/sg13g2_stdcell_typ_1p20V_25C.lib" \
    "$CORNERS/sg13g2_stdcell_fast_1p32V_m40C.lib"
```

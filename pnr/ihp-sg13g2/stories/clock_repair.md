# Stories260K clock distribution and feedback arithmetic

## Which design each result measures

The physical experiment starts at the INT10 default CTS checkpoint of
`a169678c`. Its fixed 9 mm outline, original port locations, 20 ns clock,
zero external delays, reset exception and three Liberty corners stay
unchanged. This isolates the clock edits. The new RTL requires a fresh
map and placement. Keep its results separate from the old ODB files.

## Clock experiment

The original clock port and root are about 8.44 mm apart in Manhattan
distance. Nineteen non-inverting repeaters follow two channels between
macro rows and columns. Each of 118 SRAMs gets a dedicated buffer near
its actual A_CLK pin. Its upstream tap minimizes distance plus a fanout
penalty over existing default-tree leaves. Re-legalize and estimate wires
again after insertion. The waypoints and tap names are specific to this
floorplan and tree. Inspect them before reuse on another placement.

For each clock pin, read both polarities and both min/max bounds at
SS, TT and FF. The checker requires exactly 1,416 distinct observations.
It intersects the clock transition ranges in the pulse, input constraint
and delay templates of both SRAM types. The bounds are in ns.

| Corner | Allowed | Original pins outside | Original maximum | Local minimum | Local maximum | Local pins outside |
|---|---|---:|---:|---:|---:|---:|
| SS | 0.010–0.5952 | 52 | 7.383576 | 0.033505 | 0.185420 | 0 |
| TT | 0.010–0.4760 | 60 | 7.360915 | 0.021475 | 0.147006 | 0 |
| FF | 0.010–0.3800 | 70 | 7.382958 | 0.014991 | 0.114644 | 0 |

The area sum grew by 0.006216 mm². On the slow token input path, capture
arrival fell from 15.4635 to 7.4356 ns. Its hold slack improved from
−14.3454 to −6.3175 ns. The slow setup path still runs from the RoPE
product register to a key bit. Its slack remains −16.3959 ns.

### Hold repair

A default incremental repair trial reported 794 affected endpoints at
a 30 ps margin. It was stopped during iteration zero without a saved
repair. The batch alternative collects one worst min path per endpoint
and corner below 25 ps. It inserts delay cells only on the selected
sink branches. The first estimate uses 0.53, 0.34 and 0.235 ns per
cell at SS, TT and FF, respectively, with a 60 ps target. The largest
count across corners wins. Always inspect both setup and hold after
legalization. Added delay can consume setup margin.

## Reproduction

Use the [base flow](README.md) and the default tree. For an archived
netlist, set `RTL_DIR` to the exact three source files' directory.
The hash check remains active. Keep a separate OUT per map. Start with
`cts.odb` and `floor.inputs.json` from that map. The baseline intentionally
returns a nonzero status at the range check on the old tree.

```bash
flow=$PWD/pnr/ihp-sg13g2/stories
bash "$flow/run.sh" 10 baseline_clock
# Inspect baseline_clock.limits.json before proceeding.
bash "$flow/run.sh" 10 local_clock
bash "$flow/run.sh" 10 batch1
python3 -B "$flow/clock_receipt.py" "$OUT" batch1 "$VIEWS" "$CORNERS"
```

Use batch2 or batch3 only if the preceding reports require more work.
Pass the chosen checkpoint explicitly to route_global. A congestion
failure prevents a clean global checkpoint. Detailed routing requires
the guide file. Extraction requires full routing and an empty DRC
report. The available extraction model gives one nominal interconnect
SPEF shared by the three cell corners. Inspect macro clock transitions
and all six worst-path reports again at each parasitic stage.

```bash
bash "$flow/run.sh" 10 route_global "$checkpoint"
bash "$flow/run.sh" 10 route_detail
bash "$flow/run.sh" 10 extracted
```

### Measured first batch on the original INT10 map

479 SS, 442 TT and 627 FF paths entered the 25 ps selection. The union
covered 777 sinks. Adding 3,234 delay cells and re-legalizing increased
area by 0.052808 mm². All 1,416 macro observations remained in range.

| Placement estimate | Area sum (mm²) | Setup SS / TT / FF (ns) | Hold SS / TT / FF (ns) |
|---|---:|---|---|
| Original CTS | 49.250568 | −16.3959 / −7.9459 / −5.3048 | −14.3454 / −13.1769 / −12.4558 |
| New clock distribution | 49.256784 | −16.3959 / −6.6150 / −0.9997 | −6.3175 / −5.0039 / −4.1896 |
| First delay batch | 49.309592 | −16.3959 / −6.6150 / −0.9997 | +0.0273 / +0.0856 / +0.0268 |

The narrowest hold margin is 26.8 ps. Routing can reverse it. All three
setup checks still fail. The floorplan remains 81 mm². Neither the
footprint sum nor the clock target is a measured silicon result.

Tracing the exported pins reached all 40,177 register clocks through
34 buffers and all 118 macro clocks through 35. Original non-clock
signal connections matched. After the delay batch, the signal graph
signatures matched after contracting verified non-inverting buffers
and identity delays. Balancing loads with open outputs were retained
as named terminals. This check excludes power and ground. It has no
timing semantics and does not prove general gate equivalence.

To reproduce the connectivity checks, export both checkpoints with
`run.sh 10 pins local_clock` and `run.sh 10 pins batch1`. Run
`check_cts.py` between the original pre-CTS hold export and local_clock.
Run `graph.py` between local_clock and batch1 using the three standard
cell libraries and `--allow-identity-delays` as in the base flow.

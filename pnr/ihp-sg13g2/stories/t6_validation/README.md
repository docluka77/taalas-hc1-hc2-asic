# Stories260K INT10 routing, retirement and T6 qualification

## Nine-buffer parent at 20 ns

The [full-top global route](split.json) finished with zero overflow on all seven layers at the original capacities. OpenROAD routed 1,229,999 nets with 155,234,526 µm of global wire. Total demand was 20,416,809 of 68,553,480 units. The Flash tree accounts for 5,796 µm and 167 layer transitions across ten nets. The shortest setup margin on the tracked SS feedback path is 0.5875 ns.

| Corner | Worst setup (ns) | Worst hold (ns) | Failing setup / hold pins |
| --- | ---: | ---: | ---: |
| SS | +0.4865 | +0.1053 | 0 / 0 |
| TT | +5.9608 | +0.0821 | 0 / 0 |
| FF | +9.1096 | +0.0553 | 0 / 0 |

These checks use the exported global segments, estimated RC and propagated clocks. There were 1,416 macro and 519,636 register clock observations. The route used a single worker on rgsver with a 16 GiB memory cap and file-backed allocation. The wall time includes pauses. The result applies to the parent before moving KV banks. The single-buffer comparison, T6 full routing, extracted slack and full-chip power require separate results.

The [last two transient markers](edge.json) both overlap the north edge of KV group 1, depth 0, width bank 9. Overflow fell to 2 at iteration 45, climbed to 18 at 55 and returned to 2 at 60. The final export reached zero. All four named nets cross the two marker latitudes east of their original boxes. The nearest offsets from each box centerline span 12.6 to 113.4 µm across Metal2, Metal4 and TopMetal1. The marker report provides no layer assignment. The measured offsets describe final global segments. Detailed Metal2 shorts require a separate DRC check.

To reproduce, pass the placed parent geometry and a matching validated route receipt. The script checks the segment digest. Match the geometry digest to the correct parent as well. Coordinates are in nm. The low and high fields give the nearest crossing at each side of the marker along its axis. Positive offsets point east for vertical congestion and north for horizontal congestion.

```bash
python3 -B edge_routes.py "$SPLIT_PD" "$CELLS" split.json
python3 -B -m unittest test_choose test_retire test_edge_routes
```

## Model and formal evidence

[The regression receipt](regression.json) records the model image, event and activity digests. On rgsver VCS X-2025.06-SP1 and UVM 1.2 replayed 40 requests across 30 smoke, 162 greedy, 512 long and 1,536 quality positions. The four traces match archived fixed-point results over 11,200 layer outputs, 13,950,720 stage lanes and 1,146,880 logits. Quality contains 32 requests of 48 positions. Its last retirement occurred at cycle 18,891,069. The check reuses the reference streams and makes no new PyTorch accuracy measurement.

Formality X-2025.06 and Yosys SAT verified four comparison points for each Flash cut and detected the injected errors. The RTL proofs cover 15 checks on six blocks. Their scope excludes full-chip equivalence and post-layout simulation.

## T6 placement before signal routing

The input is the four-row Stories260K design with 118 SG13G2 SRAMs, propagated clocks and a 20 ns core constraint. The nine-buffer Flash tree is the parent of this T6 placement. The two complete signal pin tables have identical SHA-256 digests. The move plan covers all 64 KV banks and 3,008 data and control leaves and keeps 64 clock drivers fixed. The minimum measured side gap is 5.10 µm. OpenROAD reports continuous VDD and VSS. The mapped instance area is 52.694212 mm² in each placement.

| Corner | Parent setup / hold (ns) | T6 setup / hold (ns) |
| --- | --- | --- |
| SS | 1.0590 / 0.1567 | 1.0590 / 0.1601 |
| TT | 4.8673 / 0.0879 | 4.8673 / 0.0909 |
| FF | 6.4498 / 0.0435 | 6.4498 / 0.0462 |

These are placement RC estimates. See [the placement receipt](top_verified.json) for database hashes, clock observations and per-corner endpoint counts. Supply continuity does not quantify IR drop. Full-chip T6 signal routing, extraction and EM analysis remain separate milestones.

Run the existing [T6 placement](../kv_t6/README.md), preserve the parent connectivity JSON and use the same views and corners. The following commands assume the working directory contains this README. Use fresh output directories.

```bash
(cd "$OUT" && bash "$STORIES/run.sh" 10 audit_power handshake >audit_power.console 2>&1)
cp "$OUT/audit_power.log" "$OUT/handshake.power.log"
cp "$PARENT/handshake.connectivity.json" "$OUT/handshake.connectivity.json"
python3 -B verify_top.py "$PARENT" "$OUT" "$VIEWS" "$CORNERS"
```

## What caused the recurring Metal2 markers?

A first-repair DRC report repeatedly named the address bit 0 net and BIST enable of the second test SRAM. We held both macros, route controls, 134 fixture cells and 93 other physical leaves fixed, then moved one address buffer left by four 480 nm sites. The two-macro exercise includes synthetic boundary ports and BIST drivers. The modified location passed an occupancy check against the full parent placement and plan. Only the two-macro fixture was rerouted with this edit.

| Routing order | Initial M2 shorts, original → moved | After first repair | SS bank arrival, original → moved (ns) | VDD drop, original → moved (µV) |
| --- | --- | --- | --- | --- |
| Default | 37 → 36 | 9 → 10 | 9.26414 → 9.27381 | 22.1 → 25.7 |
| 1701 | 33 → 32 | 9 → 6 | 9.26627 → 9.27762 | 22.1 → 26.3 |
| 1702 | 27 → 23 | 12 → 8 | 9.29368 → 9.29770 | 23.8 → 25.3 |
| 1703 | 38 → 34 | 13 → 9 | 9.29187 → 9.29738 | 23.8 → 25.8 |

In each of the four first-repair reports the targeted pair went from four markers to zero. Across all nets, initial shorts fell from 135 to 125, then first-repair shorts fell from 43 to 33. Both alternatives had five remaining shorts in aggregate after the second repair and zero after the third. All eight runs ended with zero final DRC markers, 456 annotated signals and identical routing capacity. The extra move worsened SS arrival time and both rail drops for every seed. We retained the original T6 placement.

[The eight-run receipt](eight.json) includes detailed wire lengths, extracted capacitance, the three bank arrival times, static TT rail estimates and branch currents. A bank arrival time in this fixture cannot predict top-level setup slack. The peak current alone gives no pass/fail result without geometry and EM limits.

Use the original T6 corridor output as BASE, the full placed-parent cells.tsv as CELLS and the corresponding plan's moves.tsv as MOVES. VIEWS, CORNERS and OPENROAD follow the parent flow. Supply a fresh OUT. The input-only mode reconstructs the eight manifests without running the router.

```bash
bash run_pairs.sh --inputs-only
# Select a different fresh OUT before routing.
bash run_pairs.sh
python3 -B pairs.py "$OUT" "$CELLS" "$MOVES"
```

OpenROAD v2.0-17598-ga008522d8 ran single-threaded. All seeded runs used zero capacity perturbation. Each detailed-route check reparses the actual DEF, activity, full router totals, iteration DRC reports, SPEF, timing and rail data.

## Gating a new top-level route

Use the corresponding placed cells.tsv and pin table from the exact GRT checkpoint. The two marker reports below count transient grid edges. A net can occur at many markers. The endpoint classification measures bounding-box distance and does not infer a detailed path.

```bash
python3 -B hotspots.py "$SPLIT_PD" "$CELLS"
python3 -B crossing.py "$SPLIT_PD" "$CELLS"
python3 -B choose.py "$SPLIT_PD" "$BEND_PD"
python3 -B -m unittest test_choose test_retire
```

Each candidate must have a complete route export with a matching segment digest, RC replay, propagated 20 ns paths, endpoint reports, original seven layer capacities and a normalized connectivity graph. An accepted run also needs its combined and global timing receipts and a zero grt.exit in its parent directory. The selector checks overflow before timing violations, then ranks setup margin, hold margin, Flash tree length, layer transitions and total routed length. A diagnostic choice only nominates a parent for a new T6 experiment. It cannot enter detailed routing without rechecking capacity, clocks, connectivity and all endpoint groups. A new single-buffer parent requires a fresh geometry export and move plan.

## Retirement checks

Use an independent, previously validated fixed-point event file with the same model, seed, configuration and workload. The live comparison checks every available byte including lane values, token IDs, timestamps and logits. It counts only complete retirements and separately checks ordered logit indices and cumulative KV reads. Final mode requires exact file length and the requested position count. Pair this check with the VCS/UVM status and the model image checks from the parent flow.

```bash
python3 -B retire.py "$LIVE" "$GOLD" 512
python3 -B retire.py "$LIVE" "$GOLD" 512 --final
```

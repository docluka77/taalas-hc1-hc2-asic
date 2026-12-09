# Routing the revised four-row INT10 datapath

Use the RTL and full-model replay in [datapath.md](datapath.md). The
older [balance study](routing.md) uses a different netlist. Both target
20 ns on a 9 mm by 9 mm outline. The clock is propagated after the
spatial tree is installed. The reported area sums cell and macro areas.

## Placement

The first two hold passes repaired 318 and 64 sinks. The critical stage
uses slow setup reports to identify costly identity-buffer trees even
when their depth is small. It checked each component before reconnecting
loads, rebuilt 349 trees and left clock and port trees intact. The third
hold pass added no delays. Strengthen isolated 681 weak outputs after
the tree changes. Ports applies the earlier input delay budget in one
legalization. The signal graph check contracts identity delays and
compares cell functions and connectivity. Both supply graphs connected.

| Placement stage | Worst SS setup (ns) | MAC group | Flash feedback | Flash first pair |
|---|---:|---:|---:|---:|
| shorten | −7.8248 | −2.0115 | −7.8248 | +2.7612 |
| critical | −3.9359 | −3.0148 | −3.9359 | +2.7370 |
| strengthen and ports | −3.5359 | −2.6603 | −2.5040 | +2.7370 |

The initial shorten attempt exited after writing an ODB because the Tcl
reader rejected a file-level return. The flow now uses an explicit else
branch. All results use a successful rerun from batch2.

## Global routing

The ports checkpoint had positive placement hold at all three corners.
Global routing exposed 46 SS and four TT violating endpoints, all from
in_valid_i and logit_ready_i. Their worst SS slacks were −0.94750 and
−0.91221 ns. The minimum SS setup slack across input paths was +4.62356 ns.
The handshake stage inserts three delay cells at each of the two inputs
before fanout, adds 96 µm² and repeats legalization. No input delay,
false path or cycle constraint changed.

The [two route receipts](revised_route_results.json) use the same hashed
INT10 map as the full-model replay. Both have zero global overflow.
The second run routed 1,228,022 nets with 148,701,583 µm of wire.
The cell and macro area was 52.537768 mm² in the 81 mm² outline.
Both runs passed the register and macro clock slew checks, covering
41,239 register clocks and 118 memory clocks across corners, polarities
and early/late bounds. Signal connectivity matched in both runs.

| Global route | SS setup / hold (ns) | TT setup / hold | FF setup / hold | Violating hold endpoints SS / TT / FF |
|---|---:|---:|---:|---:|
| Earlier RTL, balance | −5.0546 / +0.1647 | +4.0137 / +0.1287 | +9.3928 / +0.0948 | 0 / 0 / 0 |
| Revised RTL, ports | −2.8678 / −0.9475 | +5.5206 / −0.1878 | +10.3914 / +0.1022 | 46 / 4 / 0 |
| Revised RTL, handshake | −2.8678 / +0.1863 | +5.5206 / +0.1334 | +10.3914 / +0.1022 | 0 / 0 / 0 |

At SS the square input and square now have +12.7463 and +0.1664 ns.
The first Flash pair improved from −2.5002 to +3.4727 ns. The partial
remainder group has +2.0122 ns. The row sum and selected total have
+3.0466 and +2.0692 ns. The four-product group still misses by 2.5157 ns
and Flash feedback by 2.5636 ns. The worst path now runs from root_bit[1]
to root[4] in the RMS integer square-root loop. Its −2.8678 ns slack
leaves the 20 ns target open. A digit-by-digit square root with a
registered remainder could replace trial squaring in a future revision.
Check reciprocal rounding and the cycle trace again if the loop changes.

These figures use global-route RC estimates. Detailed routing, extracted
timing and independent physical signoff remain open. The raw route
segments are retained with the ODB on the implementation host.

## Reproduction

Set MAP to the verified INT10 map, VIEWS and CORNERS to the same IHP
views, OPENROAD to the executable or container runner, and OUT to a fresh
absolute directory. The run used OpenROAD v2.0-17598-ga008522d8 and two
threads. The route runner used tcmalloc and a 26 GiB peak memory limit.
The first global run started at 21 GiB and increased to 24 then 26 GiB.
Both runs shared the host with the old detailed route. The collective CPU
affinity narrowed from six to four and then three logical CPUs as other
jobs started. Wall time varies with host load.

```sh
set -eu
flow="$PWD/pnr/ihp-sg13g2/stories"
export THREADS=2 MAX_WIRE_UM=1500
step() { bash "$flow/run.sh" 10 "$@"; }
for stage in floor pdn place legal_db repair spread_db spatial drive; do
  step "$stage"
done
step batch1 drive
step span batch1
step fanout
step batch2 fanout
step shorten
step critical shorten
step batch3 critical
step strengthen
step ports
base=$OUT
for stage in ports handshake; do
  if [ "$stage" = handshake ]; then
    export OUT="$base-handshake"
    mkdir "$OUT"
    for file in floor.inputs.json repair.odb retap.odb ports.odb; do
      cp "$base/$file" "$OUT/"
    done
    step handshake
  fi
  bash "$flow/audit_releaf.sh" 10 "$stage"
  step audit_power "$stage" > "$OUT/$stage.power.log"
  step route_global "$stage"
  python3 -B "$flow/routed_receipt.py" "$OUT" "$stage" "$OUT" "$VIEWS" "$CORNERS" > "$OUT/combined.json"
done
```

Keep the route segments, guides and ODB with the timing reports. Use
`bash "$flow/close.sh" 10 route_global` on the selected checkpoint to
run detailed routing and extraction. Extraction requires a connected
route and empty router DRC file. Then repeat the receipt command with
`--extracted`. The single nominal interconnect SPEF is shared across
three Liberty corners. Router checks do not establish foundry signoff.

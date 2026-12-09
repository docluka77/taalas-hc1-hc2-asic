# Stories INT10 global routing and input hold repair

The [placement study](spatial.md) uses the same four-row Stories260K
top, 20 ns clock, zero input/output delays, output load and reset exception.
The numbers below use propagated clocks and OpenROAD global-route RC
estimates. See the [stage receipts](routed_results.json) for the map,
ODB and guide hashes, signal checks, clock limits and endpoint counts.

## Why placement hold reopened

After global routing, every short endpoint on the batch2 comparison
started at an input port. The worst SS path started at cfg_space_i[2].
The matrix-tree change moved the worst input to cfg_addr_i[4]. Instead
of adding delays at thousands of sinks, input_hold inserts identity
delays at the first loads of the nonclock, nonreset inputs. It uses the
same count across each bus. The first pass added 1,391 delays on 213
branches of 202 inputs, increasing area by 0.022712 mm². The host timing
contract stays fixed. Check input setup separately after every change.

| Global route | SS / TT / FF setup (ns) | SS / TT / FF hold (ns) | Violating hold endpoints | SS first pair (ns) |
|---|---|---|---|---:|
| batch2 | −5.4638 / +3.6974 / +9.1198 | −3.5985 / −2.1441 / −1.3639 | 1949 / 1766 / 1620 | −2.7938 |
| shorten | −5.0563 / +4.0124 / +9.3917 | −3.7342 / −2.2511 / −1.4693 | 1951 / 1773 / 1618 | −2.5683 |
| input_hold | −5.0544 / +4.0139 / +9.3930 | −0.3987 / −0.1346 / −0.0368 | 14 / 5 / 1 | −2.4897 |
| trim | −5.0544 / +4.0139 / +9.3930 | −0.3559 / −0.0288 / +0.0727 | 2 / 1 / 0 | −2.4841 |
| balance | −5.0546 / +4.0137 / +9.3928 | +0.1647 / +0.1287 / +0.0948 | 0 / 0 / 0 | −2.5002 |

All five successful global routes finished with zero overflow. All register and SRAM
clock pin observations passed. At input_hold the slow input setup slack
is +4.0220 ns. The remaining hold paths start at answer_len_i[8] and
cfg_valid_i. The trim experiment adds two delay gates at each of their
three first loads. Its initial 30-iteration route failed GRT-0116 with
20 units of Metal4 overflow in the final layer report. The revised trim
flow reserves 60% of the local Metal4 capacity around the two competing
grid cells and allows 60 iterations. No congestion waiver is used.

The remaining short paths moved to other bits of answer_len_i after trim.
Balance inserts two more identity delays on each of the nine other bits.
The final route covers 1,264,794 nets and 147,826,992 µm. All three hold
reports have zero violating endpoints. SS input setup is +4.11148 ns.
SS internal setup still misses on idx[0] to square[63]. The first-pair,
feedback and key group slacks are −2.5002, −3.2331 and +8.7943 ns.
These measurements belong to the pre-retiming RTL at 568216d.

## Reproduction

Start at the checked shorten placement in a dedicated OUT. Keep the
original repair and retap databases for signal comparisons. Run each
global route in its own directory to preserve the correct guide and ODB.
Copy the matching floor.inputs.json and starting ODB when branching.

```bash
flow=$PWD/pnr/ihp-sg13g2/stories
bash "$flow/run.sh" 10 input_hold
bash "$flow/run.sh" 10 trim
bash "$flow/run.sh" 10 balance
stage=balance
bash "$flow/run.sh" 10 route_global "$stage"
bash "$flow/audit_releaf.sh" 10 "$stage"
bash "$flow/run.sh" 10 audit_power "$stage" > "$OUT/$stage.power.log"
python3 -B "$flow/routed_receipt.py" "$OUT" "$stage" "$OUT" "$VIEWS" "$CORNERS"
bash "$flow/close.sh" 10 route_global
```

The last command requests detailed routing and then nominal RC extraction.
The extraction stage requires connected routing and an empty router DRC
report. Each corner reads the same nominal interconnect SPEF. An empty
router DRC report still requires separate foundry checks. Supply graph
connectivity was tested at placement. No IR, EM or silicon frequency
claim follows from these measurements.

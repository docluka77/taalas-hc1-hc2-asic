# Four-row INT10 full top after configuration pipelining

Both SG13G2 runs use 20 ns, the same 9 mm square floorplan and
the same library, boundary and RC setup. The only differing mapped
source digest is taalas_stories260k_top.sv. Placement was rerun
independently. Timing uses estimated wires. These checkpoints precede
signal routing, RC extraction, driver sizing and hold repair.

## Legalized repair database, ideal clocks, slow corner

The original worst setup path was cfg_addr_i[11] to address bit 6
of row 0, weight depth 0, width bank 3. Slack was -22.11065 ns.
After pipelining, OpenSTA reports no direct path for that pair, and
none between the 16 address inputs and all 1,420 macro address pins
on 118 instances. The probe filters on the final SRAM pin name to
exclude matching delay-cell instances. There is no timing exception
on the configuration bus.

| Check | Worst slack in ns | Path |
|---|---:|---|
| Same host bit | +5.28454 | cfg_addr_i[11] to cfg_word[18] |
| All host address bits | +3.80744 | cfg_addr_i[0] to cfg_word[18] |
| Same SRAM pin | +12.36837 | row 0 wr_q to A_ADDR[6] |
| All SRAM address pins | -1.66769 | matrix[7] to scale bank 1 A_ADDR[5] |
| All setup paths | -21.12770 | history_valid to KV group 0 Flash partial |
| All hold paths | +0.01505 | value[25] to KV group 0 cache bank 9 |

The replacement paths have separate launch and capture edges. Their
slacks cannot be added. Full setup TNS moved from -38,850.05469 ns
to -37,646.49609 ns. The scale address and Flash paths remain open.

## Spatial CTS, propagated clocks

| Corner | Old setup ns | New setup ns | Old hold ns | New hold ns |
|---|---:|---:|---:|---:|
| SS | -16.6069 | -21.0114 | -6.9719 | -8.2044 |
| TT | -6.5533 | -9.5891 | -5.3014 | -6.1313 |
| FF | -2.2665 | -2.8702 | -4.2970 | -4.9085 |

All six worst slacks regressed at this checkpoint. All three setup
paths start at history_valid, which controls both operand isolation
and score capture. Hold now starts at cfg_data_i[101] and ends at
cfg_word[101]. At SS the zero-input-delay constraint, a 0.2493 ns
data arrival and an 8.5042 ns capture clock insertion delay explain
the shortfall. Keep the same external timing contract for further
repair. Check the host interface budget against a real board when available.

The propagated tree drives 42,277 register clocks, up from 41,239,
and 118 macro clocks. All 1,416 macro slew measurements fall inside
their Liberty tables. Reported design area rose from 50.645204 to
50.760936 square millimetres. The die outline is unchanged.
No timing closure or post-route frequency is implied.

## Reproduction

Use the mapped and physical stages in ../../pnr/ihp-sg13g2/stories
through spread_db and spatial. Generate the slow-corner script with
config_probe.py using map10, pd and a new filename. Run OpenROAD with
VIEWS set and save the log as cfg2.log. The baseline uses the previous
root_step repair receipt and new.placed.log under repaired. Keep the
original map10 and pd directories with each run. Then run

```sh
python3 -B measure.py OLD_RUN NEW_RUN spatial
```

[The checked results](placement.json) contain checkpoint and input
hashes, per-corner endpoints, Q net names and slew ranges.

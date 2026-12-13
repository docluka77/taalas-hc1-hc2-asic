# Integer square root after placement of the full INT10 top

The comparison includes all 118 SRAMs of the four-row Stories260K top.
The measurements use fresh OpenROAD processes with one thread each,
SG13G2 SS at 1.08 V and 125 C, ideal 20 ns clock, zero I/O delays,
sg13g2_buf_2 input driver, reset exception and 5 fF output loads.
Both sides use check_placement and estimate_parasitics -placement.
[Path and database records](placed.json) include the worst register
of each endpoint group. A group may include logic outside the loop.

| SS metric | Original legal | Revised legal | Original repaired | Revised repaired |
|---|---:|---:|---:|---:|
| Setup to root, ns | −5.85258 | 8.81195 | −2.02427 | 10.74686 |
| Setup to remainder, ns | 13.09628 | 8.23094 | 13.37864 | 9.97379 |
| Worst setup, ns | −324.82739 | −260.43271 | −29.29823 | −22.11065 |
| Total negative setup slack, ns | −705938.19 | −907031.63 | −45827.77 | −38850.05 |
| Minimum hold slack, ns | 0.32110 | 0.29729 | 0.20627 | 0.25990 |
| Legal HPWL, m | 102.2643 | 102.8933 | 115.4691 | 116.8067 |

The first legalization left long unbuffered nets on both designs.
The worst paths reached KV group 3 bank 15 read enable. The revised
design had worse total negative slack at that stage. These extreme
loads make frequency estimates from initial placement unreliable.

The second checkpoint uses repair_design with fanout 24, 5% slew
and capacitance margins and 1500 µm length limit, then incremental
placement and legalization. OpenROAD inserted 92,389 versus 93,622
buffers. Reported design area rose from 50.168412 to 50.222492 mm².
This includes repair cells and differs from the original mapped sum.

Taking the smaller of the root and remainder slacks, the repaired
design gained 11.99806 ns. Top-level worst slack improved 7.18758 ns.
The original worst path started at history_valid and ended in Flash
group 0 partial_q[0] bit 34. The revised one starts at cfg_addr_i[11]
and ends at row 0 weight depth 0 width bank 3 A_ADDR[6]. Arrival is
42.59922 ns, required time 20.48857 ns. Three large increments are
8.40766 ns at wire93592/X, 8.22651 ns at _2003750_/Y and 5.86468 ns
at wire7021/X. Check the configuration address distribution and
cycle alignment with write enable and data in the next routed run.
No timing exception was added to the programming path.

These are pre-CTS snapshots. The revised full top still violates
20 ns setup. Hold here covers only the slow corner with ideal clocks.
The old placement used two threads and the revised placement used
one. Both used OpenROAD v2.0-17598-ga008522d8. Remapping and placement
also changed unrelated paths. Neither downstream clock skew nor
extracted routing RC is included.

## Repeat

Use the full maps described in [the remap notes](README.md) as OLD and
NEW. OLDPD and NEWPD are their physical run directories through
spread_db. Use unchanged Liberty paths from each map and export VIEWS
pointing at the nominal SG13G2 directory with setRC.tcl. Its SHA-256
for this comparison is
286edf3042ecbbd6c2741d931e7dac5983dbccdff0af9a7e7c2c6bc975fd061a.
Set WORK to an existing empty directory.

```sh
set -eu
P=pnr/ihp-sg13g2/stories/root_step
for stage in legal repair
do
    dir="$WORK/$stage"
    python3 -B "$P/placement.py" prepare "$dir" "$OLD" "$NEW" "$OLDPD" "$NEWPD" "$stage"
    for side in old new
    do
        openroad -no_init -threads 1 -exit "$dir/$side.placed.tcl" >"$dir/$side.placed.log" 2>&1
    done
    python3 -B "$P/placement.py" collect "$dir" "$OLD" "$NEW" "$OLDPD" "$NEWPD" "$stage" >"$dir/metrics.json"
done
```

The published JSON combines both metrics files with the buffer and area
counts from each repair.log. The second checkpoint uses repair.odb
after spread_db. Never substitute the intermediate repair_prelegal.odb.

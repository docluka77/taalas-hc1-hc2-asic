# INT10 Metal2 routing pressure study

Two different physical runs are recorded in report.json. The older
balance detailed route has 785,827 violations after optimization pass 3.
Metal2 short and spacing markers alone account for 574,776. The marker
export truncates large categories. Use the full fixed-width layer tables
in the log, including the two early passes where adjacent fields touch.
Do not infer locations of new violations from those older counts.

The newer handshake global-route checkpoint has no global overflow.
On its 9 mm square outline, OpenROAD exported 1,225,881 nonmacro
instances and 118 macros. Clipped bounding boxes sum to 52.537770 mm².
For this geometry rank 100.8 µm square bins by Metal2 segment length
times Metal2 via transitions, avoiding macro interiors, partial edge
bins and immediately neighboring bins. This is a heuristic for local
access pressure. It does not measure pin accessibility or DRC.

The raw guide segments cover 1,228,022 nets. Their rectilinear sum
is 123,660,060.3 µm. Dividing by the 6.3 µm grid pitch gives 38 fewer
steps than the reported 19,628,619 demand units. Require relative
agreement within 0.01% on M2, M3 and all layers. The tool also reports
148,701,583 µm of total wire length using a different accounting basis.
Keep the two numbers separate.

## Reproduction

Use a fresh working directory, P pointing at this source directory,
R pointing at the handshake outputs, and D at the old route_detail.log.
The export assumes the same input mount as the stage runner.

```sh
openroad -no_init -threads 1 -exit "$P/export.tcl"
g++ -O2 -std=c++14 -static-libstdc++ -static-libgcc "$P/bins.cpp" -o bins
python3 -B "$P/test_pressure.py" "$PWD/bins"
./bins inst.tsv "$R/route.segments" >mesh.txt
python3 -B "$P/analyze.py" mesh.txt "$R/combined.json" "$R/route_global.log" "$D" "$PWD"
```

Tested on OpenROAD v2.0-17598-ga008522d8 with one thread and a
4,800 MiB container limit for the database export and constraint
loading. On a scratch copy of the handshake design, after the usual
routing-layer setup and before global_route, source margins.tcl to
reserve 10% of Metal2 in eight windows. A separate read of handshake.odb
accepted all eight commands. The production flow is unchanged. Compare
a fresh route against the original using the same iterations, zero
overflow, setup and hold at all corners, followed by detailed routing
and extracted timing. No improvement in violations or timing has
been established from constraint loading alone.

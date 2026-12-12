# Vertical demand on the INT10 handshake global route

This experiment preserves the input placement, CTS and global route.
The scratch candidate is for a separate detailed routing experiment.
Both the input ODB and its segments predate the shift/subtract sqrt RTL.
See root_step/README.md for the arithmetic experiment.

## Selection and checks

The first eight isolated hotspots in report.json had no eligible spans.
Search all 2,740 complete 100.8 µm bins containing standard cells and no
macros instead. At each of the 6.3 µm vertical grid steps of a
candidate straight Metal2 span require at least 8 uses on Metal2, fewer
than 8 on Metal4 and a difference of at least 2. Update the counts after
each change. Only take spans of at least two steps, wholly in one bin,
on nets with at most 96 records. Require a unique Metal2 to Metal3 via
at each end and no additional same-net Metal2 taps or Metal4 intersections.
Keep the x/y locations. Replace the vias with Metal3 to Metal4 transitions.
Match all three Metal2 guide rectangles by net and exact geometry. Abort
on unmatched or ambiguous records. These are global segments. No detailed
pin access, via enclosure or obstacle clearance is inferred.

On the 9 mm square checkpoint, 4,395 spans on 4,226 nets in 1,227 bins
moved a total of 15,270 steps (96,201 µm) and changed 8,790 via records.
This is 0.278% of the original 34,662,972 µm Metal2 segment length.
The sum across layers remains 123,660,060.3 µm with 7,248,781 layer
transitions. These totals use segment endpoints, as in the pressure
study. They exclude any track-level detours.

| Selected bins, vertical edge demand | Before | After |
|---|---:|---:|
| Metal2 steps | 3,922,258 | 3,906,988 |
| Metal4 steps | 1,700,324 | 1,715,594 |
| Metal2 edges with at least 8 uses | 235,339 | 233,305 |
| Metal4 edges with at least 8 uses | 73,939 | 74,957 |
| Edges reaching 8 on either layer | 257,996 | 255,962 |
| Peak Metal2 / Metal4 | 13 / 13 | 13 / 13 |

These are counts, with no track capacity weighting. Some demand moved
into already busy Metal4 regions. No new zero-overflow or DRC claim
follows from these numbers. Keep the original handshake route queued
until the candidate also passes capacity, pin, timing and detailed checks.

## Reproduction

From a fresh directory set P to this source directory, R to the
handshake directory and MESH to the bins.cpp output (see README.md).
Use absolute paths. The first command creates a new candidate directory.

```sh
bash "$P/promote.sh" "$R" "$MESH" candidate
python3 -B "$P/test_promotion.py" candidate/promote directed
export PLACED="$R/handshake.odb"
KIND=segments FILE="$PWD/candidate/candidate.segments" openroad -no_init -threads 1 -exit "$P/roundtrip.tcl"
cmp candidate/candidate.segments roundtrip.segments
KIND=guides FILE="$PWD/candidate/candidate.guide" openroad -no_init -threads 1 -exit "$P/roundtrip.tcl"
python3 -B "$P/check_guides.py" candidate/candidate.guide roundtrip.guide
```

On OpenROAD v2.0-17598-ga008522d8 both files were reproduced byte for
byte by an independent rerun of the generation scripts. Importing and
exporting segments preserved every byte. Importing and exporting guides
reordered rectangles within a net. The per-net multisets matched for all
1,228,022 nets and 11,264,307 rectangles. The directed test exercises
selection thresholds, taps, intersections, an excluded region and three
negative guide mutations. Read segments and guides in separate sessions.
Guide import alone does not support parasitic estimation.

For slow-corner timing, set VIEWS to the directory containing setRC.tcl
and CORNERS to the directory containing the slow cell and SRAM Liberty
files. Run the following from separate directories for the original and
candidate, with SEGMENTS set to the corresponding absolute path.

```sh
openroad -no_init -threads 1 -exit "$P/recheck_ss.tcl"
```

## Paired OpenROAD result

At 1.08 V and 125 °C with the propagated 20 ns clock, both runs returned
the same worst setup slack of −2.86783 ns and worst hold of +0.18626 ns.
The complete worst setup and hold reports each matched byte for byte.
The setup endpoints were _2007821_ and _2024298_ in both runs. The path
still needs the arithmetic change and a fresh full implementation.
This comparison uses global-routing parasitic estimates and a single
worst path of each type. It cannot certify the detailed route, extracted
RC, or the timing of all moved nets. Each OpenROAD run used one thread
and a 10,600 MiB memory limit.

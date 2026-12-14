# Stories260K activation writeback and arithmetic

The four-row core registers the signed 64-bit SwiGLU product, applies
the existing Q16 rounding and saturation to that product, then writes
the destination vector. A parallel two-stage valid and lane pipeline
protects stale data across resets. The final two writes overlap FETCH
and DOT beat zero. Lane 171 is first consumed at beat ten. The debug
tap retains the old producer cycle. The VCS monitor independently checks
the actual write enable, destination and stored value after the NBA.

For INT10 the SRAM output registers now capture either the two head
bits or a duplicated INT8 sign. Selection is off the multiplier input
path. For single-sequence Flash, the existing registered radix-four
controls also drive the non-rescaling update. Eight biased V multiples,
the unsigned correction, history and negative digit corrections enter a
carry-save tree modulo 2^49. The rescaling branch and shared-context
implementation retain their arithmetic.

## Replay

Use a fresh output directory with VIEWS set to the SG13 SRAM models.
The 194-cycle harness extracts the writeback pipeline and supplies an
arbitrary product and reset sequence with a modeled ACT to DOT boundary.
The digit check proves per-digit identities and checks the compressor
graph. VCS compares the completed sum against a signed multiply-add for
all 65,536 factors and five operand cases per factor. The separate
score proof covers the score pipeline. None proves an entire model.

    bash formal/act_writeback/run.sh "$OUT/writeback"
    bash formal/act_writeback/digits.sh "$OUT/digits"
    bash formal/config_window/run.sh "$OUT/config"
    bash formal/config_window/boundary.sh "$OUT/loads"
    bash formal/score_stream/run.sh "$OUT/score"
    for b in 8 10
    do
        python3 -B uvm_tb/vcs/run.py stories_rtl --jobs 1 --stories-rows 4 --head-bits "$b" --stories-sg13 "$VIEWS" --out "$OUT/c$b"
        python3 -B uvm_tb/vcs/stories_rtl/check_load_order.py "$OUT/c$b/stories_rtl" "$OUT/shuffle$b"
    done

The stage and logit comparison uses the fixed-point model. Floating
point quality statistics are separate. The smoke run additionally
blocks the first logit then resets, producing one extra position of
activation writes outside its scored traces. Check event hashes and
model inputs before comparing runs. Mapped timing uses 20 ns and
ideal clocks. Only INT10 is mapped. The baseline, writeback-only and
combined variants are distinct. The reference route belongs to the
parent commit.

For propagated clocks, run the complete physical recipe under
pnr/ihp-sg13g2/stories with map10 and pd under RUN. After creating
pd/combined.json with routed_receipt.py, run the audit below. For
the extracted check first create pd/extracted.json with --extracted.
The audit requires actual endpoint groups, no direct up_q to vec path,
connectivity, zero global overflow and characterized clock slews.
Inspect timing_met for each stage. A successful audit may report
negative slack. Only a clean detailed route can advance to extraction.

    python3 -B formal/act_writeback/physical.py "$RUN" route_global
    python3 -B formal/act_writeback/physical.py "$RUN" extracted

## Full INT10 route comparison

The same RTL and map were used for both routes on SG13G2. The
strengthen checkpoint is common. The critical stage considers host
paths separately because a state launch can hide a host path to the
same endpoint. The tight-mode port step moved 810 existing delay
cells from private register tails to data inputs. Short branches are
preserved. Three-corner hold was positive after placement but failed
on 13/6/3 endpoints under global RC, all from the configuration data
bus. See first_route.json. This is the run before the data-only guard.

For global_route.json all 128 data inputs had at least 4 ns of setup
margin before padding (minimum 9.45601 ns). The guard adds three delay
cells on each direct data leg. The control paths retain the previous
compensation. Run test_cfg_move.tcl with tclsh and optionally supply
ports.prepad.data.rpt to check the actual budget. Rebuild ports and
handshake from strengthen, repeat the signal graph and supply checks
and route again. No clock, exceptions, precision or functional RTL
changed for this comparison.

Global overflow and reported hold violations are zero at all three
corners. At 20 ns SS setup still fails by 3.2850 ns from weighted_q
to vec. The two activation stages have +2.4197 and +7.1148 ns slack.
Direct up_q to vec paths are absent. Flash feedback and grouped MAC
slacks are -1.1615 and -1.0042 ns. These are propagated clock and
global route estimates. Neither clean DRC nor extracted timing has
been established. The reported area is the OpenROAD design area,
excluding empty floorplan space.

# Stories260K recurrence and row tree

The single-sequence rescale branch keeps the existing Booth and CSA
operands. A 24/20/20-bit conditional sum finishes the 64-bit feedback
addition before the same rounded Q15 slice. No extra beat was inserted
in the loop. The row tree now registers eight adjacent pairs in place
of four quartets. It still accepts one 16-product beat per enabled cycle.
Stalls hold the pair registers. The subsequent combinational tree gains
a level and must be checked with the row accumulator.

## Verification

Run these from the root, with OUT pointing at a fresh existing directory.
The two scripts in this directory create their output subdirectories.

    bash formal/recurrence/run.sh "$OUT/cut"
    bash formal/recurrence/stress.sh "$OUT/stressout"
    bash formal/act_writeback/digits.sh "$OUT/digits1"
    bash formal/norm_writeback/run.sh "$OUT/norm"
    bash formal/norm_writeback/dc/run.sh "$OUT/dc"

The last command also requires NORM_DB. See the DC directory for scope.
The 6-step SMT check extracts the real finish function and the registered
reduction tree, cuts at arbitrary 48-bit product leaves and compares
against the previous enabled quartet sum. The first valid beat initializes
the comparison. A cover exercises enable, hold and resume. This bounded
proof leaves the multipliers to a separate VCS test instantiating both
MAC widths. The rescale stress test uses a signed 66-bit reference for
five inputs per 16-bit weight code. The ordinary weighted branch has its
own 327,680 cases. The 74-step RMSNorm assertions and covers and the
integer decomposition check also passed.

The INT8 and INT10 complete-model runs on rgsver used VCS X-2025.06-SP1,
UVM 1.2, four rows and external SG13 functional SRAMs. Smoke, greedy,
long and quality used seeds 8600 through 8603, respectively. Eight
trace files matched the same fixed-point fixtures used before this
change. The long test is one 512-position sequence per width. The 1,536
quality positions per width are separate requests. Totals count both
widths, not unique prompts. No new floating-point accuracy claim is made.

results.json records the paired traces. receipt.py audits the rgsver
experiment layout. It expects opt14/build{8,10}/CASE with sim.log and
events.txt, stressout, digits1, tb_flash_reuse, tb_mac_groups, dc14a,
fm2out and the two proof logs tp2run.log and tmore.log. The prior
norm_writeback/audit.py also works directly with just the opt14 tree.
The DC and FM input hashes must agree even when the steps run separately.

## Timing experiment

mapping.json compares complete four-row INT10 maps against d9fc5a7
using the same SG13G2 libraries, 118 macros, 20 ns clock and 5 fF load.
Generate each group directory with the current
pnr/ihp-sg13g2/stories/path_groups.py on its corresponding map, then run

    python3 -B formal/recurrence/mapping.py OLD_MAP NEW_MAP OLD_GROUPS NEW_GROUPS

The baseline predates both the RMSNorm split and these two changes.
Ideal-clock worst SS setup slack increased from 1.2061 to 2.5231 ns.
Flash feedback increased from 1.3726 to 2.5231 ns. MAC group slack
improved from 6.8990 to 8.5712 ns but the downstream sum dropped from
7.6968 to 6.7048 ns. The total mapped cell plus macro area rose from
45.8163 to 45.9086 square millimetres. These are pre-layout estimates.
Use physical.py RUN_ROOT route_global or physical.py RUN_ROOT extracted
after the appropriate physical stages. It also checks the propagated
clock, the RMSNorm pipeline endpoints, both MAC stages and SRAM slew.
A clean pre-layout map alone cannot establish timing closure.

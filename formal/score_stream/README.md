# Flash score qualification and configuration timing

Only the Stories top opts into FREE_RUN_SCORE. Its pipelined score
partials sample the product tree on every clock. Control, scale and value
alignment are unchanged. A bubble makes the partials unobservable to
the recurrence. Other instantiations keep the original default. The
extra switching power of the free-running bank has not been measured.

## Functional evidence

The proof extracts both versions of the actual score RTL at the Stories
geometry (eight signed 16-bit coordinates, two query heads). It compares
control every cycle and score, value and scale on valid samples after
initial reset. Base and temporal induction passed, with covers for a
bubble and adjacent valid samples. This proof ends at the score boundary.
Configuration has its own bounded checks and reset/write tests.

From the repository root, with Liberty/LEF and SRAM model paths configured
as in the SG13G2 flow, use fresh outputs.

    bash formal/score_stream/run.sh score_proof
    bash formal/config_window/run.sh cfg_proof
    bash formal/config_window/boundary.sh cfg_boundary
    for bits in 8 10
    do
        python3 -B uvm_tb/vcs/run.py stories_rtl --jobs 1 --stories-rows 4 --head-bits "$bits" --stories-sg13 "$VIEWS" --out "run$bits"
        python3 -B uvm_tb/vcs/stories_rtl/check_load_order.py "run$bits/stories_rtl" "shuffle$bits"
    done

The two precisions each cover 2,240 positions including a 512-position
trajectory, 11,200 layer outputs, 412,016,640 stage bits and 1,146,880
logits. All eight timestamped traces matched the pre-change RTL byte for
byte. Exactness is against fixed point. FP32 agreement is separate in
[results.json](results.json).

## Physical checks

Four-row INT10, 20 ns, IHP SG13G2, full Stories top. The mapped area
estimate including SRAM changes from 45.779298 to 45.787730 square mm.
The post-placement cell and macro area is 52.539188 square mm. It
includes clock, buffering and delay cells. Neither figure is die area.

| Propagated-clock stage | SS setup, ns | TT setup, ns | FF setup, ns | SS worst score, ns |
|---|---:|---:|---:|---:|
| Parent after driver repair | -16.1647 | -6.6479 | -1.1532 | -16.1647 |
| Streaming after driver repair | -6.6243 | 0.3294 | 2.9233 | 1.2412 |
| After final port padding | -2.7496 | 3.4224 | 5.6625 | 2.4088 |

The parent critical path starts at history_valid. The new probes resolve
one source and 560 partial registers and find no such path. The 4,096
normalizer registers are excluded. The final estimated SS critical path
starts at up_q bit 2 and ends at vec element 86 bit 27.

The first three hold passes use the maximum required sink delay count
over all corners with additional guard on configuration paths. Padding
after the mux also slowed state feedback. The ports stage checks the live
budget and moves the last eight private delay cells to the mux data input
on 126 verified paths, compensating the shared configuration controls.
The 1,008 moved cells are reused. Post-legalization configuration hold
slacks are 1.95277, 1.16609 and 0.72376 ns in SS, TT and FF. Whole-top
hold slacks are 0.0362, 0.0607 and 0.0407 ns. The normalized signal graph
matches across 999,508 nets. Both supply connectivity checks pass.

To compare independently mapped run roots containing map10 and pd,
use the stages from the SG13G2 flow in order. The measured chain uses
spread_db, spatial, drive, batch1 from drive, span from batch1, fanout,
batch2 from fanout, shorten, critical, batch3 from critical, strengthen,
ports and handshake. All physical stages used one OpenROAD thread.

    python3 -B formal/score_stream/receipt.py PARENT RUN spatial drive batch1 batch2 batch3 handshake

These are propagated clocks and placement RC. The 20 ns target remains
open. No extracted timing, IR drop, EM or detailed-route signoff is implied.

## Global routing

The same handshake database reached zero global overflow, with 1,227,144
routed nets and 144,553,235 um total wire length. The three corners use
global-route estimates. All 118 macro and 42,277 register clock pins
passed their transition checks. The worst slow-corner path still goes
from up_q[2] to vec[86][27]. Score has 1.8930 ns slow-corner setup slack.

| Slack in ns | SS | TT | FF |
|---|---:|---:|---:|
| Setup | -3.2465 | 5.2407 | 10.1896 |
| Hold | 0.0164 | 0.0331 | 0.0353 |
| Configuration setup | 3.06697 | 9.46161 | 12.93466 |
| Configuration hold | 1.95852 | 1.38835 | 1.07949 |

Use route_global from handshake and append route_global to the receipt
command above. Hold margins must be checked again after detailed routing.

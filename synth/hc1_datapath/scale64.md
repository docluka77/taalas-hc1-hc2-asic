# Reticle user scaling, reset and pretrained model validation

The [functional receipt](scale64_functional.json) records manifest
results, per-size latency and throughput, formal proof scope, synthesis
comparison for the Flash unit, and the pretrained model metrics.

## Hardware interfaces

The 32-layer reticle accepts 8, 16, 32 or 64 context slots. Over eight
slots, each user input is an independent ready/valid enqueue port with two
entries. A receiver asserts individual ready signals according to queue
capacity. The dispatcher issues one request per engine opportunity. It skips
paused and empty queues, rotates after the accepted user, and alternates
between CSR and per-user traffic while both remain eligible. The 8-user
default keeps the direct ready/valid interface. Set `QUEUED_USERS=1` to
select the queue interface at eight users.

The six-bit context ID occupies the former reserved bits plus the three
previous slot bits in the NoC header. The CRC covers all six bits. The
per-tile context and physical SRAM row address use the full slot. The
20-bit sampled ID keeps its previous encoding. Long-slot mode reports
the full context in `sampled_user_slot_o` and CSR egress word bits 25:20.
CSR ingress encodes the additional context bits in `USER_SLOT_CFG[26:24]`.
Position remains in bits 15:4 and bit 16 retains the clear function. Apply
per-user KV clear and configuration changes while its requests are quiescent.

A soft reset flushes both host FIFOs and pending per-user work. The reset
release pipeline propagates through four-tile rows and leaf registers. The
top suppresses host launch and final input handshakes until the leaves have
released. AXI control remains available during soft reset. The physical
mapping script adds bounded non-inverting reset buffers to any high-fanout
mapped reset net and checks that every moved pin retains its original logic
source.

Typical-library reset checks use the same 1.333 ns target in both
configurations. The reported maximum slack includes macro interface
setup and asynchronous recovery checks. Minimum removal slack is
reported separately.

| Mapped top | Worst maximum slack before and after buffering | Removal slack after buffering | Max fanout | Added cell area |
| --- | ---: | ---: | ---: | ---: |
| HC1, 4 layers | −88.6404 to −0.8279 ns | +0.0063 ns | 12 | 2,183.594 µm² |
| Reticle, 32 layers and 64 users | −710.0276 to −2.2127 ns | +0.0165 ns | 12 | 16,497.586 µm² |

Both runs include the reset loads at the cut macro ports. The extra
minimum-delay stages address distinct removal paths on the CSR
synchronizer and the host-queue reset branch. These are typical-corner
mapping results before clock and reset routing.

## Verification commands

The following commands use the repository root and unused run directories.
The first two exercise the quotient proof and all queue sizes. Round-robin
scoreboarding uses host-side per-slot occupancy and checks fair service in
opportunities. It verifies the physical KV row and the 256-bit result at
each layer in actual dispatch order. The closed-loop case feeds back the
measured sampled ID and keeps one outstanding token per user. The randomized
case uses one through eleven tokens per user, holds paused requests, forces
queue stalls and compares the final output and full slot through AXI.

```sh
python3 -B synth/hc1_datapath/prove_first_pair.py --out runs/proof
python3 -B uvm_tb/vcs/run.py users8 users16 users32 users64 --jobs 2 --out runs/users
python3 -B uvm_tb/vcs/run.py hc1_interleaved reticle_interleaved hc1_long_context reticle_long_context --out runs/long
```

The first-pair proof extracts the actual divider functions from the two RTL
revisions. It compares the 66-bit remainder and quotient record for the
full signed 49-bit numerator and any positive unsigned 33-bit divisor.
The complete Flash paired trace also checks pipeline timing, with one K/V
beat per cycle and final output ten edges after the last beat.

See the [model runner](../../uvm_tb/vcs/model_int8/README.md) for the
pretrained Stories260K checkpoint, tokenizer, INT8 and Flash bindings and
held-out TinyStories evaluation.

## Physical scope

The [physical measurement receipt](scale64_physical.json) records
the control reset map, Flash global-route comparison and the integration
scope. The memory-netlist flow retains the full reticle hierarchy and the
logical memory cells.

Flash P&R uses the HC1-bound 16-lane path and Nangate45 cells under OpenROAD.
Both revisions use the same 5 ns clock, loads, cell library and routing
layers. Tie cells convert logic constants into routable nets. The flow
creates the power grid, places standard cells, builds the clock tree and
can run detailed routing and OpenRCX. The flow reports a 10% toggle activity and 50% duty reference case.
The activity utility also generates primary-input toggle constraints and a
VCD from verified queries and K/V histories. This OpenSTA build yields
implausible propagated power when these inputs are used for the
reconvergent Flash logic. Keep that experiment as a diagnostic. Use
gate-level switching capture for a workload power claim.

The measured Flash results below use the same 5 ns constraints and
clocks propagated through CTS. Global-route parasitics and constant
activity are estimates. The detailed-routing experiment retains its
intermediate violation report.

| Flash | Mapped logic area after CTS and global routing | Setup WNS at 5 ns | Power estimate |
| --- | ---: | ---: | ---: |
| Prior divider | 359,012 µm² | +0.31 ns | 66.5 mW |
| Parallel first pair | 348,776 µm² | +0.43 ns | 67.6 mW |

The integrated synthesis script keeps the digital datapaths and exposes the
ports of the behavioral SRAM and mask ROM. The four-layer integration
experiment uses 16 cached positions per slot to make standard-cell mapping
of the remaining behavioral KV arrays tractable. The functional experiments
exercise the default 1,024-position configuration. The reduced physical
experiment excludes characterized SRAM/ROM macros, package timing and
silicon process corners.

### Integrated netlists and floorplan

The four-layer HC1 run mapped 3,646,094 cells and 9,744 port bits.
The digital cell area is 4.714043 mm² at eight slots and 16 cached
positions per slot, with the SRAM and mask ROM at exposed ports.
OpenROAD read the mapped netlist and wrote the floorplan. The macro-cut
placement experiment is still running at this measurement snapshot.

The full reticle netlist keeps 32 layer instances, 64 users and 1,024
positions per slot in a hierarchical RTLIL representation. Yosys
reported zero connectivity problems. The netlist contains 32 SRAM and
33 mask-ROM interfaces, and retains 192 inferred K/V arrays with 524,288
entries each across 4-, 16- and 64-bit formats. This capacity describes
the behavioral RTL, including its eight declared KV-head banks and the
separate storage arrays. It does not establish physical memory area.

The integrated netlists in this section predate the paired-SRAM RTL.
That revision reads from the cache manager's inferred arrays. Current
HC1 RTL consumes the two ECC-protected banks. The whole chip needs
characterized SRAM and mask-ROM geometry and timing for physical sign-off.

The standalone Flash detailed-routing run completed with 0 router DRC
violations. After OpenRCX extraction, the 5 ns run reports +0.3586 ns setup
WNS and -0.2457 ns hold WNS on an externally driven value input. Its
standard-cell area is 348,776 µm². Power is 68.7 mW under the same 10%
toggle and 50% duty reference assumptions. The receiving-clock latency
and source-input delay assumptions are part of the hold result.

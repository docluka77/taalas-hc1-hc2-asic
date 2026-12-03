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

The integrated synthesis script keeps the digital datapaths and exposes the
ports of the behavioral SRAM and mask ROM. The four-layer integration
experiment uses 16 cached positions per slot to make standard-cell mapping
of the remaining behavioral KV arrays tractable. The functional experiments
exercise the default 1,024-position configuration. The reduced physical
experiment excludes characterized SRAM/ROM macros, package timing and
silicon process corners.

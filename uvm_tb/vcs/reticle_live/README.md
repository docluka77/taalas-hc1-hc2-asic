# Slot recovery with no history preload

Use a fresh directory per run. Both tests load every user token from
position zero through the CSR interface on the actual 32-layer reticle
with LEGACY_EMBED8. The only forced state is the two-bit fault itself.
The test never initializes a KV array, write pointer or slot length.
Set VIEWS to the same IHP functional models used by the partition tests.

```sh
python3 -B uvm_tb/vcs/run.py reticle_live_short reticle_live --jobs 1 --kv-sg13 "$VIEWS" --out build/live
```

* Short control 40720 has 152 retirements. Slot 63 runs 20 positions,
  the fault hits K at layer 31 in row 7 and CSR clear restores service.
* Deep case 40721 has 832 retirements. Slot 63 runs 700 positions,
  then all 63 peers enter. Flip two data bits of historical row 511
  in V at layer 16. The ECC macro remains intact. The final 133 input
  records and expected results match the snapshot-based test. The
  injection happens while the output FIFO is full. Position 700 must
  retire with DED, 701 must report quarantine, and the fault counter
  must count one bad row. A native clear must fence younger requests.
  Check the next two healthy results from the cleared slot and the
  128 healthy peer results. No global reset is allowed.

The test checks 256-bit vectors, 128-bit flits, read and write counts,
addresses, response-to-Flash cadence, error markers, ownership and the
software-visible FIFO. LIVE_PROGRESS is a checkpoint only. Require a
complete UVM result and the cadence receipts from all 32 layers before
declaring a pass. These targeted traces and the full 64 x 1024 user
partition regressions exercise different workloads.

# Deep KV error, retirement and reuse on a 32-layer reticle

Use a fresh build directory per configuration. Set VIEWS to the IHP
functional Verilog directory accepted by the repository runner.

```sh
python3 -B uvm_tb/vcs/run.py reticle_recovery64 --kv-pipeline --jobs 1 --out build/recovery
python3 -B uvm_tb/vcs/run.py reticle_recovery64 --kv-sg13 "$VIEWS" --jobs 1 --out build/macro
```

The independent integer model builds 699 historical positions of slot 63
for all 32 layers. The bench loads 22,368 K/V pairs through forced write
requests while idle. The RTL generates ECC. Only the write cursor and
length are initialized directly. Subsequent operations use the reticle
CSR interface with LEGACY_EMBED8 enabled. This targeted test complements
the full sequential 64 x 1024 regression. It does not execute the first
699 positions in RTL.

The monitor checks history contents, row order, latency to Flash,
256-bit results, 128-bit flits and sampled responses. It checks 133
retirements and 4,256 layer events per positive test.

* Slot 63 completes position 699 cleanly. Slots 0 through 62 enter
  before the fault. The host consumes 48 results and fills the FIFO.
* Flip two data bits in historical row 511, leaving the ECC bits intact.
  In macro mode this targets data part 0, depth slice 7, address 7679
  of the vendor SRAM. The consumer must see an error for position 700.
  Hold the error at the full output FIFO for at least 16 cycles.
* Position 701 must report quarantine without counting a second bad
  row. Two requests from healthy users interleave with these errors.
  Check the exact sticky count and the owner and position of both errors.
* Request a clear with older work in flight. Check that a queued token
  cannot cross the fence. Reuse slot 63 at positions 0 and 1. Continue
  all 63 peers using their existing histories.

40700 injects V at layer 16 with native clear. 40701 injects K at layer
31 with CSR clear. The negative control 40702 changes just bit 53 of
the expected final-layer vector for healthy slot 62 after recovery.
It must fail at CLEAN_BITS. SG13G2 runs exercise functional memory views
and supply no physical timing or silicon reliability estimate.

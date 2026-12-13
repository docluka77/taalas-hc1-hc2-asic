# Programming a Stories260K SRAM image

## Architectural cross-check

The experiments in this directory use taalas_stories260k_top. They
are independent of the spatial HC1 and 32-layer reticle simulations.

| Source | Evidence and corresponding RTL | Remaining difference |
|---|---|---|
| [HC1 demonstrator](https://taalas.com/products/) and [Taalas design note](https://taalas.com/the-path-to-ubiquitous-ai/) | Taalas reports a hard-wired Llama 3.1 8B with mixed 3/6-bit parameters, configurable context and adapters. The separate taalas_hc1_chip_top includes token embedding ROM, layer tiles, context switching and an adapter interface. | Stories260K here uses 5 layers, signed INT8 transformer weights and INT8 or INT10 head inputs. Its host-loaded single-port SRAM and repeated row engine do not reproduce the model-specific HC1 die. The public 1k/1k benchmark cannot be inferred from this 512-position trajectory. |
| [US20250123802A1](https://patents.google.com/patent/US20250123802A1/en) and [US20250225198A1](https://patents.google.com/patent/US20250225198A1/en) | Connectivity and memory encodings can associate stored parameters with products computed for a set of values. | The current MAC explicitly multiplies signed operands after reading weight bits. Measure a product-select implementation separately under equal precision and test every code before comparing area. |
| [US20260023566A1](https://patents.google.com/patent/US20260023566A1/en), [WO2025217724A1](https://patents.google.com/patent/WO2025217724A1/en) and [US20250029669A1](https://patents.google.com/patent/US20250029669A1/en) | Codebook pointers, shared ROM connections and multiple reference biases describe distinct storage choices. taalas_via_mask_rom_macro models programmed bits and outliers. | Behavioral RTL cannot validate an analog sense margin or foundry density. The 118 SG13G2 SRAM macros are physical views for the programmable experiment only. |
| [US20250238726A1](https://patents.google.com/patent/US20250238726A1/en) | Separate fixed model and mutable adaptation storage is comparable to the split between mask ROM and taalas_lora_sram_overlay_engine. | A DMA interface alone does not establish adapter quality or simultaneous per-user isolation. |
| [US20250028935A1](https://patents.google.com/patent/US20250028935A1/en) and [US20260057301A1](https://patents.google.com/patent/US20260057301A1/en) | Denoising and learned correction target noisy memory. | The KV SECDED tests concern digital bit flips. No analog noise cancellation claim follows. |
| [Independent reconstruction](https://sai-pra.github.io/blog/2026/taalas-architecture/) | Useful index of related disclosures. | Treat interpretation of the actual ROM implementation as a hypothesis. Patent examples alone do not prove tapeout. |

## Configuration flow

A host transfer occurs on cfg_valid_i and cfg_ready_o. The external
row-major address convention is unchanged. Non-matrix spaces commit
one edge after acceptance. The low matrix plane takes four edges.
The stages capture the word, select one of five layer ranges, select
one of sixteen 44-beat groups and latch the chosen row address and
payload. Each row group comprises four 11-beat rows. Other matrices
use the four-beat mapping. The single-row geometry keeps linear addresses.

The valid pipeline runs independently of new offers. The input accepts
one word per cycle. A command held over the final transfer can only
start after all writes reach the macros. A reset drops in-flight writes.
Reset does not roll back SRAM writes that already committed. Software
must reload a partially programmed image. Never assume retirement of
writes to different spaces is globally ordered before the command fence.

## Checks

Run from the repository root with absolute paths for VIEWS,
STORIES_MODEL and fresh result directories.

```sh
bash formal/config_window/run.sh "$OUT/proof"
bash formal/config_window/boundary.sh "$OUT/ports"
for bits in 10 8
do
    python3 -B uvm_tb/vcs/run.py stories_rtl --jobs 1 --stories-rows 4 \
        --head-bits "$bits" --stories-sg13 "$VIEWS" --out "$OUT/b$bits"
    python3 -B uvm_tb/vcs/stories_rtl/check_load_order.py \
        "$OUT/b$bits/stories_rtl" "$OUT/shuffle$bits"
done
```

The seven-step symbolic check extracts the actual four-row logic, ties
the computation state to idle, varies address, payload and reset and
compares physical writes to a division-based oracle. Covers force a full
pipeline and the down-matrix boundary. The separate VCS test drives a
held command, 32 consecutive overwrites and reset at every pipeline age.

A shuffled INT10 image initially moved the first command two clocks
later because a matrix write was still pending. A fixed fence on both
load orders matches the launch edge and the stall sequence. The checker
compares the entire fenced traces including timestamps and compares the
ordered fenced results to the ordinary run without timestamps. Normal
model runs start at the earliest allowed edge and are independently
compared to the pre-change trace including every timestamp.

The physical probe in pnr/ihp-sg13g2/stories/config_probe.py takes a
map directory, a completed spread_db directory and a fresh Tcl output.
Use OpenROAD with the original view paths. Require both pins to resolve
and inspect the direct host path separately from the new register-to-SRAM
path. The slow-corner probe uses placement RC and ideal clocks.

## Results

[Reference checks and map receipts](results.json) cover 2,240 positions,
11,200 layer outputs, 412,016,640 stage bits and 1,146,880 logits at
each precision. All eight ordinary traces were identical to their
respective baseline, including stamps. Both ordered versus shuffled
comparisons matched at seed 8821, with 56,857 INT8 or 58,905 INT10
configuration transfers. The one-row and four-row reset and command
test passed. Only the four-row INT10 hardware was remapped.

| Full map at 20 ns | Prior | Registered configuration |
|---|---:|---:|
| Total mapped area, mm² | 45.718544 | 45.779298 |
| SS setup / hold, ns | 2.0912 / 0.0902 | 2.2001 / 0.1907 |
| TT setup / hold, ns | 8.4277 / 0.0570 | 8.4941 / 0.1217 |
| FF setup / hold, ns | 12.3672 / 0.0383 | 12.3765 / 0.0804 |

Both maps use 114 narrow and four wide SRAMs. These are ideal-clock
pre-layout estimates. No path exception was added on the host interface.

# Stories260K hardware interface

See the [pipelined decoder and four-group results](../../../docs/stories_pipeline.md), the [earlier parallel engine](../../../docs/stories_parallel.md) and the [original single-row results](../../../docs/stories260k_rtl.md).
The [decoder](../../../rtl_v3/taalas_stories260k_top.sv) takes a static model image, a command and prompt IDs. Python tokenizes input, consumes traces and decodes output text. The simulation receives no target distributions or continuation IDs.

## Build options

`MAC_ROWS` selects one or four output rows at elaboration. Each row multiplies 16 activations per beat. `HEAD_BITS` selects 8 or 10 at elaboration. Transformer weights stay INT8. The defaults are four rows and an INT8 head. The runner records both parameters and any vendor source hashes in `hardware.json`. The prompt CLI uses that file to choose the correct image format. Recompile to change geometry or head width.

All large stores have one-edge synchronous reads. Four MAC rows share a registered rescaler. Each accepted sum travels with its row number through multiplication and Q24 rounding. The matrix and layer remain fixed until the last row retires. A blocked logit freezes the scale pipeline. The next dot group can finish but cannot overwrite a pending result. The retirement monitor checks an independent FIFO of full-width products, IDs and projected results.

Each KV group has a separate 256-bit bank indexed by layer × 512 + position. A common address issues the four reads. Their registered words feed four Flash instances, each with two query heads. All groups append before scanning the prefix. All four completions must coincide. The single-sequence Flash option delays the denominator update to the accumulator edge and reuses one two-bit divider step per output lane. It accepts consecutive KV beats. Wait for the output before starting another sequence in this mode. The default Flash mode retains the streaming divider for overlapping sequences.

Define `TAALAS_STORIES_SG13` to bind the official IHP 8192×32 and 4096×16 single-port SRAMs. Their read data registers inside the macros. The generic backend implements the same latency. The host programs SRAM to serve as read-only weight storage during inference. There is no mask-programmed ROM, persistent storage across power loss or asynchronous array bypass. Small scratch vectors remain standard-cell logic after synthesis.

## Loading and serving

All transfers use ready/valid on rising edges. Keep payloads stable while stalled. In idle, configuration takes priority over a command. Program the complete image before serving. Reset aborts a request and retains programmed arrays. The host owns image completeness and integrity. Invalid space/address, invalid lengths and out-of-range input IDs produce a one-cycle error and return to idle. A malformed later prompt ID cancels the remaining request. Discard earlier partial outputs for that request.

Each image line contains the decimal space, decimal word index and hexadecimal 128-bit payload. Use the low bits listed below. Signed payloads use two's complement. The loader issues 56,857 transfers for INT8 and 58,905 for INT10. Separate stores hold the input embedding and the quantized output rows derived from the same checkpoint table.

| Space | Entries | Bits | Contents in increasing address order |
| --- | ---: | ---: | --- |
| 0 | 16,288 | 128 | Sixteen low bytes, first lane least significant. Signed INT8 except for the split INT10 head. For each layer use Q, K, V, O, gate, up, down, then append the single LM head after all layers. Rows are contiguous. Down rows end with four zero bytes. |
| 1 | 3,512 | 32 | One signed scale with 24 fractional bits for every matrix row in the same order |
| 2 | 32,768 | 32 | Signed Q16.16 embedding at 64 × ID + lane |
| 3 | 704 | 32 | Signed Q16.16 attention and FFN normalization gains per layer, followed by final gains |
| 4 | 2,048 | 64 | Four RoPE pairs per position, Q16.16 cosine low and sine high |
| 5 | 1,537 | 17 | Unsigned sigmoid samples at −12 through 12 inclusive in steps of 1/64, scaled by 65,536 |
| 6 | 2,048 | 32 | INT10 head only. Bits 9–8 of each of 16 signed weights, lane zero in bits 1–0. Entry j extends space 0 word 14,240 + j. |

The external order is row-major and writes may arrive in any order. The four-row decoder stripes adjacent rows over four physical banks. For down projections, the constant interval decoder converts each eleven-beat row to its bank and local address. Space 6 is invalid in the INT8 build. For INT10, populate every high word, including zeros. A negative weight uses the sign in bit 9. Changing only the low bytes or using INT8 scales is invalid.

Supply prompt length P including BOS and answer limit A, both positive, with P + A − 1 ≤ 512. Supply exactly P valid IDs. The device checks all 20 input bits before indexing the 512-row embedding. On each position drain all 512 signed Q16.16 logits, then accept the token. Blocking either output stalls progress. The earliest row wins equal logits. Ignore prompt predictions until `answer_o` is set on position P − 1. Each accepted answer feeds the next lookup internally unless `last_o` is set. Optional EOS termination applies only to answers. Every request starts at position zero and overwrites each KV entry before it can be read. Old cache bits are physically retained. This interface serves one stream and provides no secure erasure.

## Arithmetic and checks

Matrix rows use symmetric INT8 quantization with a per-row maximum divided by 127. INT10 head rows use 511 instead. Checkpoint export rounds to nearest even. RTL fixed shifts add half a unit before arithmetic right shift, so exact half ties go toward positive infinity. The reference checks the scaled dot product fits signed 64 bits on the tested inputs. Custom weights need their own range analysis.

RMSNorm accumulates squares in 70 bits, adds the Q32 encoding of epsilon after averaging, takes an integer square root and computes a rounded reciprocal by restoring division. The gain product rounds before reciprocal scaling. RoPE rotates adjacent query and key lanes. KV, rotated queries and attention outputs use signed Q8.8. Four groups each reuse one key and value for two queries. The Flash score multiplier is 131 with eight fractional bits. The integer oracle groups equal running maxima while preserving every rescale and rounding point. FFN computes separate gate and up projections, table-based SiLU, their product and the down projection. Both residuals saturate to signed 32 bits.

The UVM scoreboard reconstructs greedy decisions and expected feedback from accepted transfers. The SV monitor also checks backpressure and every KV address and read word against a shadow store. A separate replay reads the original checkpoint again. It checks embedding, both norms, Q/K/V, rotated Q/K, stored V, attention, O, both residuals, gate, up, SwiGLU, down, final norm, logits and retirement. The PyTorch decoder uses floating point normalization, complex RoPE, dense causal softmax and SiLU. It measures numerical error on the same input history. Independent generation is evaluated separately. A successful simulator exit alone is insufficient. Require the checker and its complete `verified.json`.

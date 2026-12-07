# Stories260K hardware interface

See the [experiment report and commands](../../../docs/stories260k_rtl.md).
The [decoder](../../../rtl_v3/taalas_stories260k_top.sv) takes a static model image, a command and prompt IDs. Python tokenizes input, consumes traces and decodes output text. The simulation receives no target distributions or continuation IDs.

## Loading and serving

All transfers use ready/valid on rising edges. Keep payloads stable while stalled. In idle, configuration takes priority over a command. Program the complete image before serving. Reset aborts a request and retains programmed arrays. The host owns image completeness and integrity. Invalid space/address, invalid lengths and out-of-range input IDs produce a one-cycle error and return to idle. A malformed later prompt ID cancels the remaining request. Discard earlier partial outputs for that request.

Each image line contains the decimal space, decimal word index and hexadecimal 128-bit payload. Use the low bits listed below. Signed payloads use two's complement. The loader issues 56,857 transfers. Separate stores hold the input embedding and the quantized output rows derived from the same checkpoint table.

| Space | Entries | Bits | Contents in increasing address order |
| --- | ---: | ---: | --- |
| 0 | 16,288 | 128 | Sixteen signed bytes, first lane least significant. For each layer use Q, K, V, O, gate, up, down, then append the single LM head after all layers. Rows are contiguous. Down rows end with four zero bytes. |
| 1 | 3,512 | 32 | One signed scale with 24 fractional bits for every matrix row in the same order |
| 2 | 32,768 | 32 | Signed Q16.16 embedding at 64 × ID + lane |
| 3 | 704 | 32 | Signed Q16.16 attention and FFN normalization gains per layer, followed by final gains |
| 4 | 2,048 | 64 | Four RoPE pairs per position, Q16.16 cosine low and sine high |
| 5 | 1,537 | 17 | Unsigned sigmoid samples at −12 through 12 inclusive in steps of 1/64, scaled by 65,536 |

Supply prompt length P including BOS and answer limit A, both positive, with P + A − 1 ≤ 512. Supply exactly P valid IDs. The device checks all 20 input bits before indexing the 512-row embedding. On each position drain all 512 signed Q16.16 logits, then accept the token. Blocking either output stalls progress. The earliest row wins equal logits. Ignore prompt predictions until `answer_o` is set on position P − 1. Each accepted answer feeds the next lookup internally unless `last_o` is set. Optional EOS termination applies only to answers. Every request starts at position zero and overwrites each KV entry before it can be read. Old cache bits are physically retained. This interface serves one stream and provides no secure erasure.

## Arithmetic and checks

Matrix rows use symmetric INT8 quantization with a per-row maximum divided by 127. Checkpoint export rounds to nearest even. RTL fixed shifts add half a unit before arithmetic right shift, so exact half ties go toward positive infinity. The reference checks the scaled dot product fits signed 64 bits on the tested inputs. Custom weights need their own range analysis.

RMSNorm accumulates squares in 70 bits, adds the Q32 encoding of epsilon after averaging, takes an integer square root and computes a rounded reciprocal by restoring division. The gain product rounds before reciprocal scaling. RoPE rotates adjacent query and key lanes. KV, rotated queries and attention outputs use signed Q8.8. Four groups each reuse one key and value for two queries. The Flash score multiplier is 131 with eight fractional bits. The integer oracle groups equal running maxima while preserving every rescale and rounding point. FFN computes separate gate and up projections, table-based SiLU, their product and the down projection. Both residuals saturate to signed 32 bits.

The UVM scoreboard reconstructs greedy decisions and expected feedback from accepted transfers. The SV monitor also checks backpressure and every KV address and read word against a shadow store. A separate replay reads the original checkpoint again. It checks embedding, both norms, Q/K/V, rotated Q/K, stored V, attention, O, both residuals, gate, up, SwiGLU, down, final norm, logits and retirement. The PyTorch decoder uses floating point normalization, complex RoPE, dense causal softmax and SiLU. It measures numerical error on the same input history. Independent generation is evaluated separately. A successful simulator exit alone is insufficient. Require the checker and its complete `verified.json`.

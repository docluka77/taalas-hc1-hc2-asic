# Stories260K VCS model binding

For autonomous RTL inference and a prompt CLI, use the [complete decoder](../../../docs/stories260k_rtl.md). This directory preserves the earlier host-assisted experiments.

See the [benchmark comparison](../../../docs/official_benchmark_comparison.md) for the matched six-mode study and reproduction commands.

Use the MIT-licensed [Stories260K checkpoint and SentencePiece tokenizer](https://huggingface.co/karpathy/tinyllamas/tree/main/stories260K). The driver checks SHA-256 before loading `stories260K.bin` and `tok512.model`. The original model has five layers, width 64, eight query heads, four KV heads and a 512-token vocabulary. VCS, the bundled UVM 1.2, Python with CPU PyTorch, NumPy and SentencePiece, and Linux named pipes are required.

```sh
python3 -B uvm_tb/vcs/model_int8/run_model.py \
  --checkpoint /path/to/stories260K.bin --tokenizer /path/to/tok512.model \
  --out /path/to/new_run --decode 16
```

The host exports signed INT8 weights with per-row scales into a programmed simulation image. Activations use per-vector scales. The synthesizable `taalas_int8_dot` computes each of the model's dense projections and the complete tied output classifier. The host checks all signed dot sums with a NumPy INT32 calculation. Each layer's grouped attention runs on `taalas_flash_decode_attention` with two query heads per KV head. The driver checks each group against a scalar Q8.8 online Softmax calculation. Embedding lookup, RMSNorm, RoPE, SiLU and residuals run on the host alongside KV orchestration and greedy sampling. The FP32 path calculates full logits with PyTorch. The result file records prompt-conditioned logit errors, within-prompt perplexities and each decoded ID.

For a sampled validation-set comparison, pass `--validation-text` with
[TinyStories-valid.txt](https://huggingface.co/datasets/roneneldan/TinyStories/blob/main/TinyStories-valid.txt).
The runner samples eight stories by evenly spaced file index and scores
their first 48 continuation positions. The recorded hash ties the result
to the exact text file.

This model binding exercises the RTL arithmetic units. The HC1 and reticle integration uses a different, reduced-width fixed-weight architecture. Its current ROM, NoC payload layout and sampler do not represent this checkpoint's full state and vocabulary. Simulation reads an initialized weight image. The driver keeps checkpoint, tokenizer, weight image and VCS products in the run directory.


## Weight and output options

The default remains signed INT8. Use `--weights int3` or `int6` for one
symmetric per-row plane. `mixed36` takes the largest magnitudes for the
six-bit plane. `mixed36_mse` selects by reconstruction error. Both use
two RTL dot passes and host scale combination. `mixed36_head6` keeps the
error-based layer matrices and uses a single six-bit classifier plane.

With a single classifier plane, `--rtl-head` feeds the real row stream
to the pipelined classifier. Python checks every signed dot, scaled maximum
and winning ID. The 16-bit unsigned scales are normalized to the largest
classifier row scale and rounded. A common activation scale preserves order.
Greedy feedback uses the hardware decision. Teacher-forced PPL, KL and
logit comparisons retain the original floating row scales. The result
reports how many decisions changed when rounding the scales. Input lookup
still uses the FP32 embedding. No weights or validation text enter Git.

# Stories260K VCS model binding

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

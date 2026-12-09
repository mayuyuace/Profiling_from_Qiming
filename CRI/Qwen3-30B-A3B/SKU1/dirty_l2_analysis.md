# Dirty L2 on SKU1: can the two cases be fixed? (analysis, not yet prototyped)

Two kernels are much slower in the model than in isolation, because the kernel before them leaves
the 32 MB L2 full of dirty lines (`moe_kernels/README.md`, `q_fp8_quant/README.md`):

| consumer | clean L2 | after its producer | model | producer |
|---|---|---|---|---|
| RemapHiddenStates | 57 µs | 84 µs | 84 µs | post layernorm `fused_add_rms_norm` |
| q `scaled_fp8_quant` | 35 µs | 61 µs | 63 µs | `fused_qk_norm_rope` (in place) |

## Conclusion

Both cases can be improved, but **not by "fixing the cache"**. The writeback that lands in the
consumer is the producer's own write traffic. It has to reach HBM at some point, so reordering,
cache hints or flushes only move the time to another kernel. The only real gain is to **avoid
writing data that nobody reads later**, which means fusion.

The writeback is pure bytes, with no extra inefficiency. Remap with a clean L2 moves 75 MB in
57 µs. Adding ~33 MB of writeback at the same bandwidth gives 57 × 108 / 75 ≈ 82 µs, against
84 µs measured.

## 1. qk_norm_rope → q quant: worth fixing (large gain, small change)

Data flow per layer, m=4096:

| kernel | reads | writes | model |
|---|---|---|---|
| `fused_qk_norm_rope` (in place) | q, k bf16, 37.7 MB | q, k bf16, 37.7 MB | 59.6 µs |
| `scaled_fp8_quant` | q bf16, 33.5 MB | q fp8, 16.8 MB | 63.3 µs |

**The roped bf16 q is dead after the quant**: attention only reads the fp8 q. Writing it and
reading it back is ~67 MB of wasted traffic per layer.

**Fix**: give `fused_qk_norm_rope` an optional fp8 q output.
- q uses a static per-tensor scale (`layer._q_scale`, 1.0 in this run). The kernel only needs a
  multiply + e4m3 convert (saturating) before the store. This is the same math as
  `scaled_fp8_quant`, so the results are bit-identical.
- k is still written back as bf16, because `reshape_and_cache_flash` needs it.
- Model side (`vllm/models/qwen3_moe/xpu/model.py`): pass the fp8 q to `self.attn`. The attention
  layer needs no change, because `Attention.forward` already skips its query quant when the query
  is fp8 (`query.dtype != current_platform.fp8_dtype()`).
- Fused traffic: read 37.7 MB, write k 4.2 MB + q fp8 16.8 MB ≈ 59 MB, so **~45 µs instead of
  ~123 µs** for the two kernels now.
- **Estimated gain: ~60–78 µs/layer, ~3–3.7 ms per 103 ms m=4096 step (3–3.5%).**
- Next step (optional): also fuse `reshape_and_cache_flash`, so k and v go straight into the fp8
  paged cache. That saves another ~10–15 µs/layer, but needs `slot_mapping` and is a bigger change.
- Risk: low. The numbers do not change, and decode takes the same path.

## 2. post layernorm → remap: only partly fixable, and more costly

Data flow: `fused_add_rms_norm` writes the residual (16.8 MB) and the normalized output (bf16,
16.8 MB). The normalized output is read by w13 quant (→ mxfp8, the remap input) and by the gate
GEMM (bf16 input).

- **The residual (16.8 MB) cannot be dropped**: the next layer's input_layernorm reads it. At most
  about half of the ~25 µs writeback can be saved.
- The normalized bf16 output is written only because **the gate GEMM needs a bf16 input**.

| option | what | estimated gain | cost / risk |
|---|---|---|---|
| A | post norm writes mxfp8 directly (`rms_norm_mx_quant` / `ops.rms_norm_per_block_quant` already supports a residual); the gate GEMM takes fp8 input | w13 quant gone (18 µs), no bf16 write, half of remap's writeback (~12 µs): **~30–35 µs/layer, ~1.5 ms/step** | **router accuracy**: e4m3 has 3 mantissa bits, so the expert choice can change and needs an accuracy check; the gate GEMM must accept fp8 input |
| B | one kernel writes both bf16 and mxfp8 | only the w13 quant's bf16 read, ~10 µs | writes even more data; **does not help the remap writeback** |
| C | norm fused into the gate GEMM prologue, which also writes the fp8 hidden | like A, without the accuracy loss | custom GEMM or oneDNN support; large effort |

Today the post layernorm call is `fused_rms_norm_quant(post_attention_layernorm,
getattr(self.mlp, "gate_up_proj", None), ...)`. A MoE layer has no `gate_up_proj`, so it falls
back to the plain bf16 norm. The mxfp8 quant then runs inside the MoE as `w13 quant_act_xpu`.

Only option A is practical, and only if the router accuracy with fp8 input is acceptable.

## Recommended order

1. **Fuse the q quant into qk_norm_rope.** It changes one kernel output and one call in the
   model, saves ~3–3.7 ms/step, and has no accuracy risk.
2. Post layernorm: evaluate the router accuracy with fp8 input first, then do option A if it is
   acceptable.
3. In general: rank kernel-level optimizations by **producer + consumer together**. An isolated
   number is either optimistic (remap alone 57 µs) or charges the cost to the wrong kernel
   (qk_norm_rope looks like only 59.6 µs ≈ 1.27 TB/s, post layernorm like 1.76 TB/s, which is
   above the HBM peak).

All gains here are estimated from bytes moved; none has been prototyped yet. The first check for
(1): in `q_fp8_quant/`, emulate the fused output (rope writing an fp8 q instead of a bf16 q) and
measure it before changing the kernel.

## Follow-up: do the remaining dirty bytes hurt later kernels? (measured)

After a fusion, the dropped intermediates (roped bf16 q, normed bf16 hidden) are never written,
so they cost nothing anywhere. The outputs that must be written (fp8 q, k, residual, remap output,
...) are dirty in L2 today and will stay so. Each such byte is written back once, by whichever
later kernel evicts it. If that kernel is memory-bound, it pays roughly bytes / BW.

Hypothesis tested: run the prefill FMHA (compute-bound, ~190 GB/s) before the decode FMHA, so
the writeback hides under compute. Run with `fp8_attn/attn_mfu_bench.py --order --chain`, all
110 m=4096 steps, device 3 (`fp8_attn/results/order_*.log`), µs per layer:

| setup | decode FMHA | prefill FMHA | q quant | kv_write |
|---|---|---|---|---|
| no producer, decode first | 207.1 | 289.6 | 49.4 | 17.9 |
| no producer, prefill first | **217.3** | 289.1 | 38.4 | 13.8 |
| **`--chain` (qk_norm_rope, Attention.forward order), decode first** | **210.3** | 291.3 | **61.7** | **16.6** |
| `--chain`, prefill first | **220.3** | 291.2 | 60.8 | 16.7 |
| model | 212.2 | 281.1 | 63.3 | 16.7 |

Findings:
1. **Prefill-first is worse; keep decode-first.** Decode gets ~10 µs slower and prefill does not
   change. The prefill FMHA writes its bf16 output, 4096×4096 = 33.5 MB (more than L2). Running
   it first puts that writeback on the memory-bound decode kernel. The hypothesis missed the
   prefill's own output.
2. **The dirty fp8 q / kv hardly matter for the decode FMHA**: `--chain` adds only ~3 µs
   (207 → 210). After fusing the q quant into qk_norm_rope, the leftover writeback costs a few µs,
   not the 10–15 µs estimated earlier.
3. **The prefill output's writeback lands on the next memory-bound kernel.** In a bench loop
   without a producer, the q quant (49 µs vs 35 µs with a clean L2) pays for the previous
   iteration's prefill output. In the model this is presumably the o_proj input quant
   (`per_token_group_quant_mxfp8`, 46 µs although its input is in L2); not measured separately.
4. With `--chain`, all four attention kernels match the model within 4% (the q quant was 78%
   before). Use `--chain` for the closest model replay.

Takeaway: fusion removes bytes for good. The bytes that must be written still land on a later
memory-bound kernel. Reordering only helps when the next kernel is compute-bound *and* writes
little itself, which is not the case for the prefill FMHA. So the attention order stays.

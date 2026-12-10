# Post-attention norm split: never write the bf16 norm (status 2026-12-10)

Follow-up of [`../README.md`](../README.md) §2 and [`../../dirty_l2_analysis.md`](../../dirty_l2_analysis.md)
(the "parked" case 2). In an mxfp8 Qwen3-30B-A3B layer, the bf16 output of the post-attention
norm (16.8 MB at m=4096) is read only by the w13 mxfp8 quant and by the router GEMM, and then
dropped. But it is written, so it is written back to HBM. Option C put norm, quant and router in
one kernel and was not faster. This study splits the work into two kernels instead:

| | kernels | writes |
|---|---|---|
| base | `fused_add_rms_norm` → `per_token_group_fp8_quant` (mxfp8) → `F.linear` (oneDNN) | residual, **bf16 norm**, xq, xs, logits |
| split | **K1** `PostNormMx` → **K2** `RouterGemmNorm` | residual, xq, xs, inv_rms (16 KB), logits |

- **K1** has the structure of `fused_add_rms_norm_kernel` (`KeepVecs = 1`, SIMD16 from 256 tokens
  on, SIMD32 below, as its launcher does) followed by the math of
  `per_token_group_quant_mxfp8_kernel`. It writes `inv_rms` per row instead of the norm.
- **K2** is the cute router GEMM (`../post_norm_mxfp8/cute/gate_gemm.cpp`). After the A reorder, it
  rebuilds `A = bf16(residual * inv_rms * w)` in registers. That is the expression
  `fused_add_rms_norm` stores, converted with `sycl::bfloat16`.

```bash
bash build.sh                                  # _post_norm_split.so, ~1 min
python test_post_norm_split.py --device 0      # correctness, all checkpoint layers
python check_logits.py 0                       # K2 vs oneDNN: router decision
python bench_router.py 0 2,3,6,7,8,9,10,11,12  # router GEMM tile configs
python bench_chain.py --device 0 --cfg 11      # whole chain, 48 real layers
```

## Correctness

The test uses the real `post_attention_layernorm` / `mlp.gate` weights of all 48 layers, with
m ∈ {1, 37, 255, 256, 300, 4096, 4097, 8192} (`results/test.log`):
- **K1: residual, xq, xs and the bf16 norm are bit-identical to the current kernels in all 768
  cases.**
- **K2** is bit-identical to the same cute GEMM run on the reference norm, so the norm rebuilt in
  the prologue is exact.
- K2 vs oneDNN `F.linear`: about 0.02% of the logits differ by one bf16 ulp. They are rounding ties:
  the exact product sits on a bf16 midpoint and the two fp32 accumulation orders land on different
  sides (`probe_round.py`). Neither side is closer to the exact value. A coarse probe of the K order
  (`probe_order.py`) finds the same structure in both. Across 48 layers × (4096 + 8192) tokens,
  **the top-8 expert set never changes (0 / 589824 tokens)**. The top-8 weights differ by up to
  3.6e-3 (`check_logits.py`). Matching oneDNN bit for bit would need its jit kernel's exact K order.

## Performance (`results/chain_48layers_cfg11.log`)

The chain is measured as in the model, at m=4096 with step 1555 routing over 48 layers:
- Before the chain: an L2 flush, then o_proj's output is written.
- After it: a 128 MB read stands in for grouped GEMM 1, which pays the dirty lines left behind.
- remap is that of branch `qiming/faster_ScaleRemap` (main #718 + ScaleRemapQuad).
- topk is `torch.topk`, a stand-in; the model's router top-k kernel was not profiled.

µs per call:

| | norm | w13 quant | router | topk | remap | downstream | **sum** |
|---|---|---|---|---|---|---|---|
| base | 34.5 | 18.6 | 12.4 | 41.3 | 78.8 | 153.2 | **338.8** |
| split | 55.4 | – | 19.0 | 41.5 | 84.3 | 137.5 | **337.7** |

**Net ≈ 0 so far:**
- **Saved:** the downstream read gets 15.7 µs faster, because the 16.8 MB norm is never written
  back (≈ 13 µs at 1.3 TB/s), and the w13 quant kernel disappears.
- **Lost:**
  - K1 (55.4) is not faster than norm + quant (53.1). It does the same ALU work and gains nothing
    from not writing the norm.
  - K2 (19.0) is 6.6 µs slower than oneDNN in the chain (12.4). The prologue costs ~5 µs over the
    plain cute GEMM (18.2 → 23.6 µs clean, `bench_router.py`).
  - remap is +5.5 µs in the split chain. Not understood yet.

Router configs (clean L2, µs): oneDNN 16.8; cute plain 18.2–20.2; with the prologue the best is
cfg11 (SG 8×64, 8 SG / WG) at 23.6. Sub-group tiles with 32 rows spill (53–56 µs).

## What it would take to win

1. **K2 prologue.** With N split over 2 sub-groups, every A element is rebuilt twice, and the
   rebuild sits between the A load and the DPAS. Options: double-buffer the A fragment so the
   rebuild of k+1 overlaps the DPAS of k; rebuild once per work-group into SLM; or use SG tiles that
   cover all 128 N (these are slow as plain GEMMs today, 35 µs).
2. **K1.** At 1.07 TB/s it is ALU / latency bound, not bandwidth bound. Measure the quant part's
   share, and try 2 rows per work-group.
3. **The remap +5.5 µs**: compare its L2 state after K1+K2 with the base.

If K1 ≈ 45 µs and K2 ≈ 14 µs, the chain would gain ~20 µs per layer (~1 ms per step).

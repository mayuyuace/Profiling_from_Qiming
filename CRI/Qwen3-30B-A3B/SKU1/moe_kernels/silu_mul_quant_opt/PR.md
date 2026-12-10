# [Quant][MoE] Faster silu_and_mul_mxfp8_quant for the routed MoE scale layout (up to −35%)

## Summary
In the MoE path (`expert_scale_desc` set), `silu_and_mul_mxfp8_quant` ran at ~52% of HBM bandwidth.
The cause was **multi-lane byte stores** of the e8m0 scales into the MN-major, M-padded-to-4 surface.
In a probe that writes the same scale addresses, 8 lanes × 1 B costs +27 µs, while 1 lane × 8 B is free.

This PR adds `silu_and_mul_mxfp8_quant_moe_quad_kernel`:
- It works in the *padded* row space, where each expert block starts at a multiple of 4 rows. A
  4-row quad therefore belongs to one expert, and its 4 scales of a group form one aligned uint32.
- A sub-group handles one quad × 32 vectors and walks the 4 rows; each row is a contiguous 512 B
  read. The last column block of a row is masked.
- Each group-leader lane packs its 4 scales into a register and issues **one dword store**.
  Padding rows store 0, so the separate zero fill is no longer needed.
- The fp8 output is assembled as 2 × uint32 instead of a 64-bit shift chain. e4m3 does
  round-to-odd on the fp32 bits (bit-exact); e5m2 keeps `fp32_to_fp16_round_to_odd`.
- Launch size: 16 work-groups per EU.

The new kernel is used when all of these hold: `expert_scale_desc` is set, `num_valid_tokens` is
not, there are **≥ 2048 rows**, ≤ 256 experts, offsets fit in int32, and the scale pointer is
4-byte aligned. Below 2048 rows (decode-sized) the existing kernel is faster, so it is kept there.
The math is unchanged (precise `sycl::exp`, SwiGLU limit), and the output is bit-exact.

**When this path runs:** with the defaults (`VLLM_XPU_FUSED_MOE_USE_GATE_UP=1`, no EP), mxfp8
prefill with ≥ 1024 tokens uses the fused gate/up GEMM and never calls this op. The kernel matters
for:
- 256–1023 tokens
- EP
- `VLLM_XPU_FUSED_MOE_USE_GATE_UP=0`

## Performance
Qwen3-30B-A3B (inter 768, 128 experts, top-8) on Xe3p (0x674f), µs per call, before → after
(new/old). Routing is real for m = 128/1066/3500/4096 and uniform random otherwise.

| m (tokens) | clean | warm |
|---|---|---|
| ≤ 128 | unchanged (existing kernel) | unchanged |
| 256 | 12.1 → 10.3 (0.85) | 9.9 → 7.0 (0.71) |
| 512 | 21.9 → 17.0 (0.77) | 18.8 → 13.6 (0.72) |
| 1066 | 46.3 → 31.5 (0.68) | 38.3 → 26.2 (0.68) |
| 2048 | 85.6 → 55.3 (0.65) | 83.9 → 57.2 (0.68) |
| 4096 | 158.9 → 103.9 (0.65) | 161.0 → 107.6 (0.67) |

At m = 4096 that is 1.22 TB/s. With the L2 dirtied by a 100 MB GEMM1-like write before each call,
m = 4096 goes from 162.5 to 114.9 µs.

## Testing
- New `test_fused_silu_mul_quant_act_moe_scale_layout_mxfp8_quad`: ≥ 2048 rows; hidden ∈ {256,
  768, 1408, 2880}, which includes partial column blocks; empty experts; 128 experts; with and
  without SwiGLU limit. It compares against the row-major kernel + `reorder_mxfp_scales`,
  including the M padding.
- `tests/fused_moe/test_moe_quant_scale_layout.py`, `tests/test_fused_silu_mul_block_quant.py`:
  1663 passed, 32 skipped.
- Bit-exact against the previous kernel for m ∈ {1 … 4096} and for 48 real layers.

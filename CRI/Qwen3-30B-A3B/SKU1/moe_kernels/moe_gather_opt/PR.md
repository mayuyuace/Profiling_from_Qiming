# [XPU][MoE] moe_gather: dense routing with rows up to 4 KiB uses 32 B items and no token swizzle: Qwen3-30B-A3B gather −8.5% at m=4096

## Summary

On the wide-memory (20 channel) CRI part, saturated launches (`num_tokens >= 2048`) with dense
routing (`num_experts >= kDenseExpertsMin`) and rows of at most 4 KiB (bf16 hidden ≤ 2048) now
use the direct kernel with **256 lanes, 32 B per item and no token swizzle**. Before, they used
the row-group kernel (64 working lanes + 256 pad lanes, 64 B per item) with the swizzle.

This is a launcher policy change only. The kernels are unchanged, every other path is untouched
(EP / sparse, narrow memory, < 2048 tokens, wider rows, ordered gather), and the output is
bit-exact.

| shape (128 experts, top-8, bf16) | before | after | |
|---|---|---|---|
| Qwen3-30B-A3B, m=4096, h=2048, real routing (8 layers) | 128.1 µs | **117.2 µs** | **−8.5%** |
| random dense routing, h=2048, m=2048 | 64.8 | 58.4 | −10.0% |
| m=4096 | 128.7 | 116.2 | −9.7% |
| m=8192 | 255.8 | 233.4 | −8.8% |
| m=16384 | 504.6 | 466.7 | −7.5% |
| h=3072 / 4096 / 7168, all m; any h with m < 2048 | | | ±0.4% (not dispatched differently) |

At m=4096 the gather moves 151 MB (134 MB read + 16.8 MB written). It goes from ~1.18 TB/s to
~1.29 TB/s, close to a plain device copy of the same byte count (115–120 µs, ~1.3 TB/s).

## Why

Measured on 0x674f, with the repo kernel templates driven with explicit configs, real routing of
a Qwen3-30B-A3B prefill step:

1. **Loads in flight decide the time, not the ALU.** `accumulate<TOPK, GUARD=true>` compiles to a
   per-k `goto/join` region (ISA dump): row k's loads are issued, waited on and consumed before
   row k+1's. In the row-group 64 B config, the four sends of a row reuse the same registers, so
   the 8 source rows are read one after another, 64 B per lane at a time, by only 64 lanes per
   work-group. The best throughput across the 8 scattered rows is at 32–64 B in flight per lane
   over a full work-group:
   - 16 B, one row at a time: 146 µs; 16 B, 2–4 rows at a time: 123–125 µs; all 8 rows: 127 µs.
   - 32 B, one row at a time (this PR): 123 µs; 32 B with 2 / 4 / 8 rows at a time: 131 / 134 / 135 µs.
   - Persistent, software-pipelined variants (next token's loads before the current store):
     130–159 µs. More requests in flight only add DRAM conflicts.
2. **The token swizzle costs 5–11 µs on dense routing.** It spreads the routed rows of
   EP-sparse batches over the memory channels. With 128 local experts, consecutive tokens already
   land on different experts and channels. (From 16384 tokens on, the wide part already skips it.)
3. Other knobs are neutral here: SPARSE vs dense template ±1 µs, row-group pad size 64–256
   ±3 µs. The ordered (permuted-order) gather is much slower at this width (194 µs) and stays
   gated to rows > 4096 elements.

Wider dense rows (h = 3072 / 4096) also gain 3.5–9% from swizzle off + 64 B, but there the best
lane count depends on the token count. That case is left for a follow-up sweep.

## Change

`csrc/moe/moe_gather.cpp`, `MoeGatherLauncher`, saturated + wide memory + dense branch:

```cpp
} else if (row_bytes <= kWideBlockRowBytes) {
  tuned_bytes = 2 * kMinRowBytesPerItem;   // 32 B, tuned_lanes stays kWorkGroupSize (256)
  dense_unswizzled = true;
} else {
  tuned_bytes = kMaxRowBytesPerItem;       // unchanged
  tuned_lanes = kRowGroupLanes;
}
...
const TokenSwizzle swizzle = dense_unswizzled ? TokenSwizzle{0} : direct_gather_swizzle(...);
```

`tuned_sparse` stays true, and `uncached_zero_rows` cannot trigger on this branch
(`num_experts >= kDenseExpertsMin`).

## Test

- Bit-exact (`torch.equal`) against the current op on every shape above: real routing (8 layers),
  random dense routing for h ∈ {2048, 3072, 4096, 7168} × m ∈ {256 … 16384}.
- Timing: torch.profiler device time, L2 cleaned (128 MB read) before every call, CRI 0x674f
  (20 channels), idle card (bf16 GEMM probe 275 TFLOPS).
- `pytest tests/test_moe_gather.py` (to run after the build).

Repro scripts (outside the repo build; one `.cpp` includes the repo's `moe_gather.cpp`):
`Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/moe_kernels/moe_gather_opt/`
(`bench.py`, `bench_shapes.py`, `check_patched.py`, `README.md`).

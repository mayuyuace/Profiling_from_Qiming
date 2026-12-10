# moe_gather (MoeGather) analysis, m=4096, Qwen3-30B-A3B

Shape: 4096 tokens x top-8 -> 32768 rows of gemm2 out (bf16, hidden 2048, 4 KB/row), 128 experts.
Bytes: read 134.2 MB + write 16.8 MB (+0.3 MB routing) = 151 MB.

Card: 0x674f (159 GiB -> 20 channels -> "wide memory" path), device 1, gemm probe 275 TF.
The repo kernel is built from the repo source (`#include "moe/moe_gather.cpp"`, read-only), so
variant 0 is bit-exact and as fast as the installed op. Routing: step 1555, real per-layer counts,
`random` assign, remap from the installed op (u2p / p2u).

```bash
bash build.sh                                  # ~4 min, libgather_probe.so
python bench.py --device 1 --layers 8 --groups base,guard
```

Logs: `results/analysis_4layers.log` (all groups), `results/guard_8layers.log`.

## What the launcher picks here

`num_tokens >= 2048`, wide memory, `num_experts >= 80`:
row-group kernel, 64 B/item (VEC 16, BLOCK 2), WG = 64 working lanes + 256 pad lanes = 320,
SPARSE, token swizzle rows = 33. The ordered (p2u) path is gated off (`hidden > 4096`).

## Numbers (µs, mean of layers; MBU vs 1536 GB/s on 151 MB)

| config | clean | chain |
|---|---|---|
| installed op / repo pick (rg320, 64B, swz) | 135 (73%) | 133 |
| ordered p2u kernel (forced) | 194 | 184 |
| repo template, 256 lanes, 32B, **swizzle off** | **123** (80%) | **124** |
| repo template, 128 lanes, 32B, swizzle off | 124 | 127 |
| same configs with swizzle on | +5..+11 | +3..+10 |
| SPARSE on/off | ±1 | ±1 |
| read side only (no store), best, random rows | 101.6 (134 MB → 1.32 TB/s) | 112 |
| read side only, contiguous rows (identity u2p) | 97 (1.38 TB/s) | 99 |
| write side only (16.8 MB) | 26 | 17 |
| torch copy, 151 MB moved | 120 | 115 |

## Findings

1. **Memory-bound, compute is irrelevant.** 32768 x 2048 FMAs is nothing; no config changes the
   ALU work. Every difference is in how loads go to memory.
2. **The bottleneck is how many loads are in flight, which the ISA controls.**
   `accumulate<TOPK, GUARD=true>` has `if (rows[k] < 0) continue;` inside the unrolled k loop.
   IGC turns each k into its own `goto/join` region: issue row k's loads, wait, FMA, then row k+1.
   In the dispatched kernel (`MoeGather<bf16,8,16,2,0,1,0,0>`) the 4 sends of row k reuse the same
   registers (r4/r12/r20/r28), so the 8 source rows are read **one after another** per thread.
   The routing here is dense (no -1 ever), so the guard buys nothing.
   - 16 B/item: guard 146 µs vs no guard 125 µs (no guard issues all 8 loads back to back).
   - 32 B/item: guard 122 µs vs no guard 133 µs (no guard: 16 x 512 B = 8 KB in flight per
     thread, which is too much: likely DRAM page / bank thrash).
   So there is a sweet spot of about 1–4 KB in flight per thread, and today's pick isn't in it.
3. **The token swizzle hurts this shape** (+5–11 µs in every config). It was tuned for EP/sparse
   routing. With 128 dense experts, consecutive tokens already spread over all experts and channels.
4. **The row-group pad (320 WG) isn't the problem.** WG 64–256 is within ±3 µs; 512 is +15, 1024 is 4x.
5. **The scattered sources cost little:** contiguous rows are only ~4–7 µs faster than the real
   routing on the read side. The ordered (p2u) order is much worse at hidden 2048 (194 µs).
6. **Reads and writes do not overlap:** read-only 101.6 + write-only ~20 ≈ full 123–125.
   Floor ≈ 151 MB at the ~1.32–1.38 TB/s the read side reaches ≈ 110–115 µs. A plain copy of the
   same byte count takes 115–120 µs.

## Where the time goes (135 µs today)

| part | µs |
|---|---|
| read floor (134 MB at 1.32 TB/s) | ~102 |
| write, not overlapped | ~20 |
| swizzle on this shape | ~5–10 |
| load serialization / codegen of the dispatched config | ~3–8 |

## Round 2: dense prototypes (no swizzle, no per-k branch), `results/dense_8layers.log`

`DenseGather<VEC, LANES, KB>`: KB rows' loads are issued together, then their FMAs run in k order.
A row < 0 is read as row 0 and dropped by a select, so the result is bit-exact.
`DenseGatherPipe`: persistent and software-pipelined (the next token's 8 loads go out before the
current token's store). All are bit-exact against the installed op.

| config | bytes in flight / lane | clean | chain |
|---|---|---|---|
| installed op | 64 B (4 x 16 B, serial per k) | 135.8 | 133.3 |
| dense 16B KB=1 | 16 B | 146.8 | 142.3 |
| dense 16B KB=2 | 32 B | 125.7 | **124.0** |
| dense 16B KB=4 | 64 B | **123.2** | 126.6 |
| dense 16B KB=8 | 128 B | 126.7 | 130.5 |
| dense 32B KB=1 (128 or 256 lanes) | 32 B | **123.2–124.7** | 128.7–131.4 |
| dense 32B KB=2 / 4 / 8 | 64 / 128 / 256 B | 131 / 134 / 135 | 135 / 138 / 139 |
| pipe 16B, 64–2048 persistent WGs | 128–256 B | 130–142 | 130–151 |
| pipe 32B | 256–512 B (spills) | 137–159 | 135–166 |
| repo template, lanes=256 32B swz off | 32 B | 123.6 | 124.9 |

- Everything converges to a plateau of **~123–125 µs** (1.21–1.23 TB/s mixed). It doesn't matter
  whether you get there through the launcher (repo template, swizzle off) or a new kernel.
- The knob that matters is **bytes in flight per lane**: 32–64 B is best. Less starves DRAM;
  more (larger KB, pipelining) gets slower, likely from DRAM page / bank conflicts across 8
  random rows per token. So the per-k branch was not the bottleneck by itself. Its effect is
  that it fixes the in-flight count at one row's worth.
- Software pipelining does not help. Read/write overlap isn't the limit: the device already
  mixes the phases of thousands of threads. More requests in flight only add conflicts.
- What's left: a plain copy of 151 MB takes 115–120 µs, so at most ~3–8 µs remain beyond 123.
  Streaming / uncached stores for the output are the remaining idea. remap_row_blocks_opt saw
  uncached stores cap at ~1.1 TB/s, so expect little.

## Recommendation

Change only the launcher policy for the dense case. The kernel code stays as is, the EP paths
are unchanged, and the result is bit-exact. Saturated regime (m >= 2048), `num_experts >=
kDenseExpertsMin`, wide memory, hidden 2048 (row_bytes < kWideBlockRowBytes ... = 4096 band):
256 lanes, 32 B/item, swizzle off. 135 → ~123 µs (−9%, ~12 µs/layer).
Before a PR: verify on the 0x674c SKU1 card, at m = 2048 / 8192 / 16384, and at hidden 4096+
(where the ordered and EP paths apply), so that the rule is gated tightly.

## Round 3: the launcher patch (`dense_launcher.patch`), checked end to end

`patched/moe_gather.cpp` is the repo file with the patch applied. It is built into
`libgather_patched.so` (see `check_patched.py`); the repo itself is not modified.
Change: wide memory, saturated, `num_experts >= kDenseExpertsMin`, `row_bytes <= 4096` →
256 lanes, 32 B/item, no token swizzle. Every other path is unchanged.

`results/check_patched.log` (0x674f, clean L2): bit-exact everywhere.
- Real routing m=4096 h=2048: 128.1 → 117.2 µs (−8.5%).
- Random dense routing, h=2048: m=2048/4096/8192/16384 −10.0/−9.7/−8.8/−7.5%.
- h=3072/4096/7168 and m < 2048: within ±0.4% (m=256 within ±2% noise); the rule does not apply.

`results/shapes.log` (`bench_shapes.py`): for h=3072/4096, swizzle off with 64 B and
128/256 lanes would gain another 3.5–9%. This is not in the patch; it needs its own sweep.

## Round 1 next-step notes (superseded by round 2)


- Short term (launcher only, bit-exact): for dense routing, hidden 2048 and m >= 2048, pick
  256 or 128 lanes, 32 B, swizzle off: 135 → ~123 µs (−9%). Check the 0x674c SKU1 card and the
  other shapes the policy covers.
- Kernel: explicit load batching (k in groups of 2–4, no per-k branch, the guard folded into the
  weight: rows < 0 → weight 0 + a safe row), aiming at 1–4 KB in flight per thread. Try
  overlapping the store with the next token's loads (persistent WG / 2 tokens per WG,
  software pipelined), and uncached or streaming stores for the 16.8 MB output.
  Target ~110–115 µs.
- Beyond that: only fusion into GEMM2 removes the 134 MB round trip.

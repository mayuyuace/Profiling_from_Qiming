# silu_and_mul_mxfp8_quant: standalone optimization study (m=4096)

This study builds the kernel outside the vllm-xpu-kernels build. `build.sh` compiles one file,
`silu_opt.cpp`, into `libsilu_opt.so` (AOT for `intel_gpu_cri`, about 30 s). The repo's `csrc/` is
only used as a read-only include path. Variant 0 *is* the repo kernel: it includes
`fused_silu_mul_block_quant.cpp` verbatim, built the way `quant_asm_entry.cpp` builds it.

`bench.py` reuses `../moe_kernels_bench.py`'s `Call` (step 1555 routing, `random` assign, gemm1 out
[32768, 1536] bf16, desc from the installed `remap_hidden_states`). Before timing, it checks every
variant **bit-exact** against the installed op (fp8 output and the written part of the padded e8m0
scale surface).

```bash
bash build.sh
python bench.py --device 0 --layers 0 --variants 0,2,5,24 --wgs-per-eu 0,1 --cache clean,warm
```

Card: 0x674f (256 EU, 32 MB L2). A plain 256 MB copy reaches ~1.31 TB/s. The repo kernel takes
158 µs here, the same as the model's 159 µs.

## Result (48 layers of step 1555, `results/bench_48layers.log`)

| variant | change | clean µs | warm µs | vs repo |
|---|---|---|---|---|
| 0 | repo kernel | 157.9 | 159.8 | 1.00 |
| 2 | sub-group expert lookup, persistent launch (1 WG/EU) | 128.4 | 130.7 | 0.81 |
| **5** | + native exp/recip for the sigmoid | **115.6** | **119.5** | **0.73** |

All variants are bit-exact against the repo kernel on this data. Variant 5 moves 1.10 TB/s, about
84% of copy bandwidth.

## What mattered (each measured on 4 layers)

1. **Expert lookup once per sub-group instead of a binary search per scale lane** (−7 to −9%).
   `vecs_per_row = 96` is a multiple of 32, so a sub-group never spans two rows. 32 lanes test the
   desc prefix row in parallel and do one `reduce_over_group`, instead of 8 dependent loads per
   group (`MoEScaleLayout::expert_of`).
2. **Launch size: one resident wave** (`wgs_per_eu=1`, i.e. 256 WGs × 8 sub-groups) instead of the
   repo's `eu_count * 2048 / 256` (8 waves of grid stride): −10%. More WGs were always slower.
3. **`native::exp` + `native::recip`** in silu: −10%, and still bit-exact here. The fp8 rounding
   hides the ulp differences. A general test should still use a tolerance or many random inputs.

## Tried, no gain

- U=2/4 vectors per lane (loads hoisted): slower, probably register pressure at SIMD32.
- Contiguous row chunk per WG, column-owner mapping (a sub-group walks consecutive rows), or a
  padded-quad tiling with aligned uint32 scale stores: all slower. They lose either occupancy or
  read contiguity.
- Desc kept in registers (shuffles), ballot lookup, lookup batched once per 32 iterations,
  bit-level round-to-odd pack: no gain or slower.

## Where the rest goes (timing probes, wrong output)

| probe | µs |
|---|---|
| variant 5 | 116 |
| no silu math (gate + up only) | 114 |
| scale bytes to private lines, no lookup | 108 |
| no scale store at all | 100 |

The math is now nearly free. The remaining ~16 µs is the MoE scale side: the lookup (~8 µs) plus
byte-granular, MN-major scattered scale stores (~8 µs).

## Round 2: removing the scale-side cost (no GEMM changes; other SYCL ops allowed)

All variants below are bit-exact. Times are clean-L2 µs over 4 layers; v5 = 116.

| idea | variant | best µs | note |
|---|---|---|---|
| remap publishes a per-row scale offset table (no lookup in act) | 26 | 114.7 | only −1 µs: changing remap is not worth it |
| padded-row tile per WG, scales transposed in SLM, aligned uint32 stores | 40/45 | 114.9 | with 1 WG per tile; 3 barriers per tile cancel the gain |
| same, larger tiles (32/64/128 rows) | 42–44 | 125–187 | tail imbalance (few tiles per resident WG) |
| L1 prefetch 1/2/4 iterations ahead | 50–52 | 206+ | prefetch is very slow on this path |
| 256 GRF (half the threads) | 53 | 159 | confirms: bound by loads in flight per EU |
| U=2/4 branch-free loads, grid-stride apart | 6/7 | 120/126 | |
| U=2/3/4 adjacent blocks per sub-group | 60–62 | 116–121 | |
| U=2/4 + 256 GRF | 54/55/63/64 | 134+ | |

Conclusion: ~115 µs (v5, or the SLM tile v40) is the best found. Every form of producing the MoE
scales costs ~15 µs over the no-scale probe (~100 µs): per-lane byte stores, per-row offset table,
or SLM transpose with aligned word stores all land in the same place. The remaining limit is how
many loads a single resident wave keeps in flight, not the scale layout itself.

## Round 3: the ISA, and the real cause (byte stores)

ISA dumps are in `results/asm/`. To reproduce them, build with
`IGC_ShaderDumpEnable=1 IGC_DumpToCustomDir=...`.

- Instruction count is *not* the limit. The lean kernel (v70) uses a constant VPR, an unrolled
  lookup, 32-bit offsets and a uint32 pack. Without the scale side (v96) it has 226 instructions
  vs 368 for v90, yet runs 105 vs 100 µs.
- The cost is **multi-lane byte (sub-dword) stores**. Same row-major addresses, no lookup:

| probe | µs |
|---|---|
| no scale store (v96) | 105.1 |
| 1 lane × 8 B store (v98) | 105.1 |
| 8 lanes × 1 B store (v99) | 132.1 |

- Fix (**v80/v81 quad4**): a sub-group takes 4 consecutive *padded* rows of one 32-vector column
  block. Each row is still one contiguous 512 B read. Padded quads are dword aligned and lie inside
  one expert, so each writer lane assembles its group's 4 scales into a uint32 in registers and
  issues one dword store. Padding rows store 0, which replaces the last-row zero fill. There is no
  SLM, no shuffle and no byte store.
- With byte stores gone, more WGs help (the old kernel got *slower* with more WGs because of
  byte-store contention). The precise `sycl::exp` is now as fast as native.

48 layers of step 1555 (`results/bench_48layers_quad4.log`), all bit-exact:

| variant | wgs/EU | clean µs | warm µs | vs repo (clean) |
|---|---|---|---|---|
| 0 repo | (8) | 157.2 | 159.2 | 1.00 |
| 5 (round 1) | 1 | 116.9 | 120.4 | 0.74 |
| **81 quad4, precise exp** | 16 | **101.4** | **109.3** | **0.65** |
| 80 quad4, native exp | 16 | 101.5 | 110.5 | 0.65 |

That is 1.25 TB/s. A lean kernel without any scale output reaches 88 µs with many WGs, so a
256 MB torch copy (1.31 TB/s) is not the card's ceiling.

## Porting to the repo

Variant 5 needs three changes in `silu_and_mul_per_block_quant`, `kMoE` + bounded path only:

- per-sub-group expert lookup (when `vecs_per_row % 32 == 0`, else keep the current path)
- `launch_wgs`: 1 WG per EU instead of 8
- `sycl::native::exp` / `native::recip`

The probes are `kDbg` / variants 90–95 in `silu_opt.cpp`.

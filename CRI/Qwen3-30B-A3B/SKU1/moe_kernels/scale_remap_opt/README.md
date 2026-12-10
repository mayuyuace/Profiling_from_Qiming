# ScaleRemap (remap_hidden_states, mxfp8 scales): standalone optimization study (m=4096)

`ScaleRemap` scatters the per-token e8m0 scales ([4096, 64] row-major) into the per-expert
MN-major, M-padded-to-4 surface read by the mxfp grouped GEMM. It moves only ~2.4 MB but took
~17 µs per layer in the model, in every L2 state: it is latency-bound, not bandwidth-bound.

This study builds the kernel outside the vllm-xpu-kernels build. `build.sh` compiles one file,
`scale_remap_opt.cpp`, into `libscale_remap_opt.so` (AOT for `intel_gpu_cri`, about 20 s). The
repo's `csrc/` is only used as a read-only include path. Variant 0 is a verbatim copy of the repo
`ScaleRemap<uint8_t>` with the same launch (repo `41b7449a`, the installed build).

```bash
bash build.sh
python bench.py --device 0 --layers 0 --variants 0,4          # ScaleRemap alone
python bench_pair.py --device 0 --layers 0                     # copy + scales together
```

Inputs come from `../moe_kernels_bench.py`'s `Call` (step 1555 routing, `random` assign). The
installed `remap_hidden_states` runs first in every check; its p2u / desc and the scale surface
are the reference. `RowsPerExpertCount` ranks with atomics, so the row order inside an expert
changes from call to call, and the reference is therefore taken from the same call. Scales are
random bytes, and the output is pre-filled with 0xAA, so wrong rows and missing writes both show.
All variants below are **bit-exact** on all 48 layers.

Card: 0x674f, bf16 GEMM probe 275–278 TFLOPS (same machine as `../../fusions/`).

## Why the repo kernel is slow

The grid is (expert, 4-column block): 128 × 16 = 2048 work-groups of 64 work-items. Each work-item
transposes 16 rows × 4 columns:
- With ~256 rows per expert and 16 rows per work-item, only 16 of the 64 work-items in a group
  have work (75% idle).
- Each active work-item first loads 16 row indices (p2u). It then makes 16 separate 4-byte loads
  from 16 random source rows, and those depend on the first loads.
- So the time is set by load latency, not bandwidth.

## Fix: padded quads, one dword per 4 scales

This is the same idea as `../silu_mul_quant_opt/` (quad4). Each expert is padded to a multiple of
4 rows, so a quad (4 padded rows) always lies inside one expert. For any column k, the quad's 4
scales form one aligned uint32 at `pad_base[e] * 64 + k * ld[e] + m`.

- One work-item per (quad, chunk of KC columns). Lanes of a sub-group take consecutive quads, so
  each column store is a coalesced run of dwords.
- Each lane reads its 4 rows as KC-byte vectors (contiguous) and transposes them in registers.
- Padding rows store 0, which replaces the tail zero fill.
- The expert of a quad comes from a binary search over the padded prefix (`desc` row 1), which is
  staged in SLM once per work-group.

## Result (48 layers of step 1555, `results/bench_48layers.log`)

µs per call:

| variant | change | clean | warm | after remap (model order) | vs repo |
|---|---|---|---|---|---|
| 0 | repo ScaleRemap | 15.77 | 12.90 | 15.39 | 1.00 |
| 1 | quad, 16 cols, SG16 | 6.66 | 5.25 | 7.51 | 0.49 |
| 2 | quad, 16 cols, SG32 | 5.44 | 4.03 | 6.30 | 0.41 |
| **4** | **quad, 32 cols, SG16, WG256** | **5.17** | **3.83** | **6.09** | **0.40** |
| 7 | quad, 32 cols, SG32 | 5.74 | 4.36 | 6.40 | 0.42 |
| 8 | quad, 64 cols (whole row), SG16 | 5.91 | 4.52 | 6.51 | 0.42 |
| 14 | quad, 32 cols, SG16, WG128 | 5.31 | 3.89 | 6.48 | 0.42 |

Chunks of 4 or 8 columns were slower (8–10 µs), and so were work-groups of 64.

**Variant 4: −9.3 µs/layer, ≈ −0.45 ms per m=4096 step (48 layers).**

## Fusing the scales into the RemapHiddenStates copy: not worth it

`bench_pair.py` times a copy of the repo's fp8 `RemapHiddenStates` path (one 128-wide work-group
per token, TopK fan-out) together with the scale scatter. The fused variants launch the quad
scale work-groups in front of the copy groups in one kernel, so the latency-bound part can overlap
the bandwidth-bound copy. The copy matches the installed kernel: v0 is 72.2 µs clean and 97.5 µs
after the post norm, against the installed 57.5 + 16.6 and 82.3 + 16.6
(`../moe_kernels_bench.py --parts remap`).

`results/bench_pair_48layers.log`, µs per call:

| variant | clean | warm | norm (model's dirty L2) |
|---|---|---|---|
| 0 copy + repo ScaleRemap | 72.18 | 99.99 | 97.45 |
| **1 copy + quad ScaleRemap (v4)** | **63.24** | **90.91** | **88.28** |
| 2 fused (32 cols) | 62.29 | 91.47 | 87.93 |
| 3 fused (16 cols) | 62.21 | 91.38 | 88.11 |

Fusion adds ≤ 1 µs on top of the separate quad kernel, and nothing in the warm state. It would
also make `RemapHiddenStates` more complex. Keep two kernels and just replace ScaleRemap.

## Porting to the repo: ready, see [`PR.md`](PR.md)

The repo-ready kernel is `scale_remap_quad.h` (variant 20 in the benches). It generalizes v4:
- KC = 32 / 16 / 8 / 4 is chosen by what divides `scale_k`.
- When `scale_k % 4 != 0`, it uses 2- or 1-byte loads with KC = 16 and masks the last chunk.
- It supports up to 1024 local experts and EP.
- `ScaleRemap` stays as the fallback when the surface is not 4-byte aligned.

Files:

| file | what |
|---|---|
| `scale_remap_quad.h` | the kernel and its launcher, written to be pasted into the repo |
| `test_scale_remap_quad.py` | v20 vs the repo kernel copy on 1187 synthetic launches (any scale_k, 1–1024 experts, skewed, empty experts, EP), whole buffer bit-identical (`results/test_scale_remap_quad.log`) |
| `perf_sweep.py` | ScaleRemap / main's ScaleRemapWide (#718, copied as variant 21) / ScaleRemapQuad over 7 model shapes × 513…32768 tokens (`results/perf_sweep.log`, `results/perf_sweep_vs_main.log`); Quad is faster everywhere, worst Quad / what main picks = 0.83 |
| `probes.cpp`, `bench_probe.py`, `build_probe.sh` | floor probes (section below, `results/probe_48layers.log`) |
| `patch/scale_remap_quad.patch` | the PR diff: `csrc/moe/remap_hidden_states.cpp` and `tests/fused_moe/test_remap_hidden_states.py` (against `origin/main` `78210311`, = branch `qiming/faster_ScaleRemap`) |
| `patch/build_patched.sh` | builds the patched `.cpp` alone as `torch.ops.srq_patched.remap_hidden_states`. The `vllm` namespace is renamed, so no SYCL kernel name collides with the installed `_moe_C` |
| `patch/run_repo_tests.sh` | runs the patched repo test file against that op: **322 passed** after the rebase on main (`results/repo_tests_patched.log`) |
| `patch/bench_patched_op.py` | the whole op, installed vs patched, 48 real layers (`results/bench_patched_op.log`) |

Whole `remap_hidden_states` at m=4096 (48 layers), µs per call, measured before the rebase on
main (patched = the installed `41b7449a` build + ScaleRemapQuad):

| | installed | patched |
|---|---|---|
| clean | 80.8 | 71.1 |
| warm | 101.2 | 91.5 |
| norm (model state) | 105.7 | 95.9 |

Not covered: the end-to-end MoE tests (`test_apply_experts_api.py` etc.), because they call
`_moe_C` internally. They need the real repo build.

After the rebase on main (#718's copy kernel included), 8 layers: 85.5 µs clean / 92.6 µs after the
norm, with ScaleRemapQuad at 4.9 / 5.8 µs.

**Existing bug, to fix in a separate PR** (not part of this one): with `expert_scale_desc=None`, the fp8
`RemapHiddenStates` copies scale rows with 16-byte vector accesses. When `scale_k % 16 != 0`
(hidden 2880 → 90) these are misaligned and the output is wrong.
`test_remap_hidden_states_mn_major_padded(513, 2880, 32, 8)` fails on the installed build.

## Is it at the hardware floor? (`probes.cpp`, 48 layers, clean L2, µs)

| probe | µs |
|---|---|
| ScaleRemapQuad (v4) | 5.13 |
| torch copy of the same 2.50 MB | 2.82 |
| torch fill of the 2.11 MB surface | 1.44 |
| stores only, real addresses | 2.83 |
| stores only, same dword count, 64 B aligned runs | 2.01–2.38 |
| loads only (desc, search, p2u, src) | 3.11 |
| host table instead of desc + search | 4.66 |
| search on the global desc (no SLM) | 5.56 |
| persistent work-groups (128–1024) | 5.43–5.62 |

The kernel is ~1.8× a copy of its bytes, but only ~2 µs away. The gap breaks down into three parts:
- **~1.5–2 µs:** loads and stores do not overlap. A single wave of 65 work-groups leaves nothing to
  hide the gather latency behind.
- **~0.5 µs:** finding the expert of a quad.
- **~0.45 µs:** column runs not aligned to 64 B. This is a property of the padded layout.

A software-pipelined persistent version might reach 3.5–4 µs, i.e. 1–1.5 µs/layer. Not done.

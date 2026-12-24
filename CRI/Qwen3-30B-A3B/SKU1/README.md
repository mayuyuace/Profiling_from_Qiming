# Qwen3-30B-A3B on CRI SKU1 (0x674c): m=4096 kernel repros

These are standalone repros of the m=4096 kernels from the vllm-xpu kernel_bench run `mxfp8/tp1`
(TP=1, mxfp8, fp8 query + KV, XPU_ATTN, `--max-num-batched-tokens 4096`). Each folder has its
own `run.sh`, `README.md` and `results/`. Every script compares with the in-model per-call times.

The model times in the table and in `data/` come from that run, which predates the q-quant fusion,
the silu_mul_quant / ScaleRemap work and main #718. The optimization studies (the `*_opt/` and
`fusions/` folders) were measured on a 0x674f SKU1 card with a 275–278 TFLOPS bf16 probe, and
compare within their own tables. The studies build their kernels outside the vllm-xpu-kernels
build (one `.cpp` → one `.so`, the repo `csrc/` read-only), so a change takes seconds to rebuild
instead of a full repo build.

| folder | kernels | model µs/layer | reproduced | main finding |
|---|---|---|---|---|
| [`fp8_attn/`](fp8_attn/README.md) | FMHA decode (SplitKV) + prefill | 212 + 281 | 97% / 103% | decode 73% MBU; prefill ~400 TF = 30% MFU |
| [`mxfp8_gemm/`](mxfp8_gemm/README.md) | qkv_proj, o_proj (oneDNN `jit:gemm`) | 112, 88 | 99%, 83–94% | 55–65% MFU, also in benchdnn; fp8 jit:gemm tops out at ~65%; `wtag=ab` is 4× slower (**oneDNN jira**) |
| [`moe_kernels/`](moe_kernels/README.md) | remap, silu_and_mul_mxfp8_quant, moe_gather | 108, 159, 127 | 100%, 99–102%, 99–102% | remap only matches with the model's **dirty L2** (post layernorm writes 33 MB). **silu_mul_quant** 159 → ~104 µs, PR ready ([`silu_mul_quant_opt/`](moe_kernels/silu_mul_quant_opt/README.md)). **ScaleRemap** 16.5 → 6.9 µs, PR ready, branch `qiming/faster_ScaleRemap` ([`scale_remap_opt/`](moe_kernels/scale_remap_opt/PR.md)). Main's new copy kernel RemapByteRowBlocks (#718) is at the uncached-store ceiling ([`remap_row_blocks_opt/`](moe_kernels/remap_row_blocks_opt/README.md)) |
| [`q_fp8_quant/`](q_fp8_quant/README.md) | attention `scaled_fp8_quant` | 63 | 96% | kernel is at 94% MBU; the model's time is `qk_norm_rope`'s writeback |
| [`fusions/`](fusions/README.md) | qk_norm_rope + q fp8 quant; post norm + mxfp8 + router | – | – | q quant fused into `fused_qk_norm_rope` (**done**, ~62 µs/layer, TTFT −3.3%). Post norm: the one-kernel fusion was not faster; the two-kernel split ([`post_norm_split/`](fusions/post_norm_split/README.md)) is bit-exact but nets ≈ 0 so far |

## End-to-end: ISL 8192 / OSL 1024, c = 2/8/32/128

[`e2e_i8192_o1024/`](e2e_i8192_o1024/README.md): graph-mode aiperf vs proj (97% / 119% / 106% /
94% of proj tok/s), per-kernel breakdown, and how to beat proj at c=2 (decode small-kernel
fusion, split-KV decode attention) and c=128 (decode attention at m=128, 68% of the decode step
and 1.31x roofline; prefill MoE permute/unpermute and gate_up in the mixed steps, which are ~1/3
of the time).

## Dirty L2: read this before trusting an isolated kernel number

The SKU1 L2 is 32 MB. A kernel that runs right after a large writer has to write back that
writer's dirty lines (up to 32 MB ≈ 25 µs), so it looks slower in the model than alone:

| kernel | clean L2 | after its real producer | model | producer |
|---|---|---|---|---|
| RemapHiddenStates | 57 µs | 84 µs | 84 µs | post layernorm `fused_add_rms_norm` (2 × 16.8 MB) |
| q `scaled_fp8_quant` | 35 µs | 61 µs | 63 µs | `fused_qk_norm_rope` (in place, ~38 MB) |

The cost really belongs to the producer, which in turn looks faster than it is. Judge such kernel
pairs together. Cache hints and reordering only move the writeback to another kernel. Only not
writing dead data removes it, i.e. fusion. Details: [`dirty_l2_analysis.md`](dirty_l2_analysis.md).
Status:
- **qk_norm_rope → q quant: done.** The q quant is fused into qk_norm_rope (~62 µs/layer, TTFT −3.3%).
- **post norm → remap: no gain found.**
  - The copy kernel of main #718 (RemapByteRowBlocks) stores past the caches. It barely evicts the
    norm's dirty lines and leaves none of its own, but that only moves the writeback. The kernel is
    already at the ceiling of uncached stores (~1.1 TB/s).
  - The only real saving is not writing the dead bf16 norm (16.8 MB). The two-kernel split does
    that and is bit-exact, but its two kernels are slower than the ones they replace, so the chain
    nets ≈ 0 so far.

## Where things stand (m=4096, per layer)

| item | state | gain |
|---|---|---|
| q quant fused into qk_norm_rope | done (vllm-xpu-kernels + vllm-xpu PRs) | ~62 µs, TTFT −3.3% |
| silu_and_mul_mxfp8_quant quad kernel | PR ready | 159 → ~104 µs |
| ScaleRemapQuad | PR ready (branch `qiming/faster_ScaleRemap`, rebased on main `78210311`) | 16.5 → 6.9 µs |
| post norm split (no bf16 norm write) | prototype, parked | ≈ 0 net (K1 / K2 slower than the kernels they replace) |
| RemapByteRowBlocks (main #718) | checked, nothing to take | at the uncached-store ceiling |
| moe_gather | not started | 127 µs at 78% MBU, ~10–20 µs possible |
| o_proj `per_token_group_quant_mxfp8` | not measured in isolation | 46 µs vs ~35 µs expected from its bytes |
| router top-k | not profiled in the model | `torch.topk` stand-in takes 41 µs in the chain bench |
| norm / qk_norm_rope / router kernels | not in `data/model_kernels_m4096.csv` | unknown; extract them from `run_kernels.log` |
| bug: fp8 remap with `expert_scale_desc=None` and `scale_k % 16 != 0` (e.g. hidden 2880) writes wrong scales (misaligned 16 B accesses) | found, separate PR to do | correctness; see `moe_kernels/scale_remap_opt/README.md` |

## Shared

- `data/rows_per_expert.csv`: per-call MoE routing of the run (step, layer, rows per expert).
- `data/model_kernels_m4096.csv`: in-model per-call kernel times (step, layer, op, kernel, µs),
  from `tools/extract_model_kernels.py <run_kernels.log>`.
- `data/kernel_vs_projection.xlsx`: kernel_bench vs LMProj summary of the run.
- `tools/gemm_probe.py`: checks that a card is idle before benchmarking (~365–375 TFLOPS bf16 on
  an idle 0x674c SKU1, 275–278 on the 0x674f card of the studies). Other users' processes on a
  card make every number meaningless.

Environment: torch-xpu + vllm (vllm-xpu `6cee31d98a`) + vllm_xpu_kernels
`0.1.dev779+g6405e5642` (oneDNN `ab72ddd7`); in a container run under `bash -l`.

```bash
for d in fp8_attn mxfp8_gemm moe_kernels q_fp8_quant; do VENV=/path/to/venv DEVICE=3 bash $d/run.sh; done
```
(`mxfp8_gemm` also needs `BENCHDNN=/path/to/benchdnn` for the benchdnn part.)

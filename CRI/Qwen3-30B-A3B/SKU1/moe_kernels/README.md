# Qwen3-30B-A3B MoE non-GEMM kernels (remap / silu_and_mul_mxfp8_quant / moe_gather), m=4096, CRI SKU1

This folder replays, one kernel at a time, the three MoE kernels around the grouped GEMMs. It uses
the **real per-layer routing** of the profiled run and compares every call with the **same
(step, layer) call in the model**.

| part | op | kernels | model µs / call |
|---|---|---|---|
| remap | `torch.ops._moe_C.remap_hidden_states` | RemapHiddenStates 83.6, ScaleRemap 17.3, + 5 small ones ~7 | 108.1 |
| act | `fused_act_quant_xpu("silu", ..., "mxfp8")` (`moe_gemm_2_quant_act_xpu`) | silu_and_mul_mxfp8_quant | 159.2 |
| gather | `torch.ops._moe_C.moe_gather` | MoeGather | 127.0 |

Shapes: m=4096 tokens, top-8 → 32768 routed rows, hidden 2048, inter 768, 128 experts, mxfp8.

## Current state (2026-12-10)

The model times above are from the profiled run. Since then:

| kernel | now | where |
|---|---|---|
| silu_and_mul_mxfp8_quant | 159 → ~104 µs (quad kernel, bit-exact), PR ready | [`silu_mul_quant_opt/`](silu_mul_quant_opt/README.md) |
| ScaleRemap | 16.5 → 6.9 µs in the op (ScaleRemapQuad, bit-exact), PR ready on branch `qiming/faster_ScaleRemap` (rebased on main `78210311`, ahead of main's ScaleRemapWide everywhere) | [`scale_remap_opt/`](scale_remap_opt/README.md) |
| RemapHiddenStates copy | replaced on main by RemapByteRowBlocks (#718, uncached stores): 73.8 µs clean / 80.4 µs after the norm (old: 57.5 / 82.5); at the uncached-store ceiling, nothing to take | [`remap_row_blocks_opt/`](remap_row_blocks_opt/README.md) |
| remap's 5 small kernels | ~7 µs, untouched (merging them would save ~3–4 µs) | |
| MoeGather | 127 µs at 78% MBU, untouched | |

Whole `remap_hidden_states` on the branch, 8 real layers: 85.5 µs with a clean L2 and 92.6 µs after
the norm (installed build before #718: 81.3 / 105.9). See `scale_remap_opt/patch/bench_patched_op.py`.

## Key finding: remap only reproduces with the model's L2 state

**Isolated, RemapHiddenStates is 54–57 µs. In the model it is 83.6 µs.** This is the gap you saw
before ("faster alone, slower in the model"). Neither the expert distribution nor the memory
allocation causes it. The cause is **dirty L2**: right before the MoE, the post-attention
`fused_add_rms_norm` writes residual + output, 2 × 16.8 MB bf16, which is more than the 32 MB L2.
Remap then has to write those dirty lines back while it writes its own 67 MB.

RemapHiddenStates, µs per call, mean of the 48 layers of step 1555 (`results/moe_kernels.log`,
`results/remap_ablation.log`):

| what runs before every call | strided assign | random assign |
|---|---|---|
| nothing, back to back (`warm`) | 76.4 | 77.8 |
| 128 MB read → clean L2 (`clean`) | **54.1** | **57.2** |
| 128 MB `copy_` (`dirty`) | 60.4 | 64.2 |
| post layernorm only (`norm`) | 78.5 | 82.6 |
| post layernorm + w13 quant + gate GEMM + topk (`chain`) | 80.6 | **84.0** |
| **model** | 83.6 | 83.6 |
| warm, output allocated every call (`--fresh-alloc`) | | 85.1 |
| chain + 2 ms idle before each call (`--gap-ms 2`) | | 84.2 |
| chain + 130 GiB held (`--hold-gib 130`) | | 84.3 |

- **Dirty L2 accounts for ~25 µs (+45%).** This matches writing back ~33 MB at ~1.3 TB/s.
  `norm` alone gives most of it. A torch `copy_` of 128 MB leaves few dirty lines, so it is not a
  good stand-in; use `norm` / `chain`.
- **Expert distribution accounts for ~3–4 µs.** `random` (each expert gets scattered tokens, like
  a real router) is slower than `strided` (each expert gets a contiguous token run, as the old
  `moe_bench` built `topk_ids`). Only per-expert counts were captured, not token ids; random is
  the realistic choice.
- Idle gaps (the per-op profiler) and memory held do not matter. Allocating the output every call
  only matters in `warm` mode, because then the previous remap's output is the dirty data.
- **ScaleRemap is ~17 µs in every mode** (model 17.3): only ~2.4 MB moves (0.14 TB/s). It is
  latency-bound and a real kernel problem, independent of the cache. **Prototyped** in
  [`scale_remap_opt/`](scale_remap_opt/README.md): a padded-quad kernel with one dword store per
  4 scales, 16.5 → 6.9 µs in the whole op (−9.7 µs/layer), bit-exact; PR ready (`PR.md`, patch
  in `scale_remap_opt/patch/`).

So the remap *kernel* runs at ~63% MBU with a clean L2 (57 µs for 75 MB). Its extra ~27 µs in the
model is **write-back of the post layernorm's output**: that traffic belongs to the norm (which
in turn looks faster than it is, 1.76 TB/s). Optimizing remap alone can recover at most
57 → ~45 µs; the writeback needs norm/remap fusion or a different producer (both tried, no gain
yet: [`../dirty_l2_analysis.md`](../dirty_l2_analysis.md)).

## act and gather reproduce in every mode

| part | model | clean | warm | chain | MBU (clean) |
|---|---|---|---|---|---|
| silu_and_mul_mxfp8_quant | 159.2 | 157.7 | 160.1 | 162.5 | **52%** (127 MB) |
| MoeGather | 127.0 | 126.0 | 129.6 | 139.1* | 78% (151 MB) |

\* For act and gather, `chain` emulates the grouped GEMM output with a torch copy, which is
pessimistic for gather. clean / warm already match the model, and assign does not matter.

- **silu_and_mul_mxfp8_quant was slow in the kernel itself**: 52% MBU in every L2 state. It reads
  32768×1536 bf16 and writes 32768×768 fp8 + e8m0 scales. **Done** in
  [`silu_mul_quant_opt/`](silu_mul_quant_opt/README.md): the cause was multi-lane byte stores of
  the e8m0 scales; a 4-padded-row "quad" kernel with one dword store per 4 scales runs
  158.9 → 103.9 µs clean, 162.5 → 114.9 µs chain (−35%, bit-exact, PR in `PR.md`). Note: with the
  default `VLLM_XPU_FUSED_MOE_USE_GATE_UP=1`, prefill ≥ 1024 tokens does not call this op.
- **MoeGather is reasonable** at 78% MBU; ~85% would save ~11 µs/layer.

## Reproduce

```bash
cd Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/moe_kernels
VENV=/path/to/venv DEVICE=3 bash run.sh        # ~5 min
```

`moe_kernels_bench.py` options:
- `--parts remap,act,gather`
- `--assign strided,random`
- `--cache warm,clean,dirty,norm,chain`
- `--steps 1555` (which step's 48 layer calls; empty = all 110 steps)
- `--fresh-alloc`, `--gap-ms`, `--hold-gib`
- `--per-call`, `--csv-out`

Inputs (shared, `../data/`):
- `rows_per_expert.csv`: per-call rows per expert, captured by the kernel_bench server with
  `VLLM_XPU_FUSED_MOE_DUMP_ROWS_PER_EXPERT=1`.
- `model_kernels_m4096.csv`: in-model per-call kernel times
  (`../tools/extract_model_kernels.py run_kernels.log`).

Make sure the card is idle (`../tools/gemm_probe.py`).

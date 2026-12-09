# Qwen3-30B-A3B on CRI SKU1 (0x674c): m=4096 kernel repros

These are standalone repros of the m=4096 kernels from the vllm-xpu kernel_bench run `mxfp8/tp1`
(TP=1, mxfp8, fp8 query + KV, XPU_ATTN, `--max-num-batched-tokens 4096`). Each folder has its
own `run.sh`, `README.md` and `results/`. Every script compares with the in-model per-call times.

| folder | kernels | model µs/layer | reproduced | main finding |
|---|---|---|---|---|
| [`fp8_attn/`](fp8_attn/README.md) | FMHA decode (SplitKV) + prefill | 212 + 281 | 97% / 103% | decode 73% MBU; prefill ~400 TF = 30% MFU |
| [`mxfp8_gemm/`](mxfp8_gemm/README.md) | qkv_proj, o_proj (oneDNN `jit:gemm`) | 112, 88 | 99%, 83–94% | 55–65% MFU, also in benchdnn; fp8 jit:gemm tops out at ~65%; `wtag=ab` is 4× slower (**oneDNN jira**) |
| [`moe_kernels/`](moe_kernels/README.md) | remap, silu_and_mul_mxfp8_quant, moe_gather | 108, 159, 127 | 100%, 99–102%, 99–102% | remap only matches with the model's **dirty L2** (post layernorm writes 33 MB); silu_mul_quant is a real 52%-MBU kernel |
| [`q_fp8_quant/`](q_fp8_quant/README.md) | attention `scaled_fp8_quant` | 63 | 96% | kernel is at 94% MBU; the model's time is `qk_norm_rope`'s writeback |

## Dirty L2: read this before trusting an isolated kernel number

The SKU1 L2 is 32 MB. A kernel that runs right after a large writer has to write back that
writer's dirty lines (up to 32 MB ≈ 25 µs), so it looks slower in the model than alone:

| kernel | clean L2 | after its real producer | model | producer |
|---|---|---|---|---|
| RemapHiddenStates | 57 µs | 84 µs | 84 µs | post layernorm `fused_add_rms_norm` (2 × 16.8 MB) |
| q `scaled_fp8_quant` | 35 µs | 61 µs | 63 µs | `fused_qk_norm_rope` (in place, ~38 MB) |

The cost really belongs to the producer, which in turn looks faster than it is. Judge such kernel
pairs together; fusing producer and consumer removes the round trip. Whether and how the two
cases can be fixed: [`dirty_l2_analysis.md`](dirty_l2_analysis.md) (q quant fused into
qk_norm_rope: ~3–3.7 ms/step; post norm → remap: only partly, needs an fp8 router input).

## Shared

- `data/rows_per_expert.csv`: per-call MoE routing of the run (step, layer, rows per expert).
- `data/model_kernels_m4096.csv`: in-model per-call kernel times (step, layer, op, kernel, µs),
  from `tools/extract_model_kernels.py <run_kernels.log>`.
- `data/kernel_vs_projection.xlsx`: kernel_bench vs LMProj summary of the run.
- `tools/gemm_probe.py`: checks that a card is idle before benchmarking (~365–375 TFLOPS bf16 on
  an idle SKU1). Other users' processes on a card make every number meaningless.

Environment: torch-xpu + vllm (vllm-xpu `6cee31d98a`) + vllm_xpu_kernels
`0.1.dev779+g6405e5642` (oneDNN `ab72ddd7`); in a container run under `bash -l`.

```bash
for d in fp8_attn mxfp8_gemm moe_kernels q_fp8_quant; do VENV=/path/to/venv DEVICE=3 bash $d/run.sh; done
```
(`mxfp8_gemm` also needs `BENCHDNN=/path/to/benchdnn` for the benchdnn part.)

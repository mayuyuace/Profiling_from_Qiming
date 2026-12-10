# Fusions for the two dirty-L2 cases (status 2026-12-10)

Follow-up of [`../dirty_l2_analysis.md`](../dirty_l2_analysis.md). Measured on a different SKU1
machine than the rest of this folder: bf16 4096^3 GEMM 275-278 TFLOPS (`../tools/gemm_probe.py`)
instead of ~365, so absolute times are a few us higher than in the other READMEs; compare
within a table only. Scripts keep absolute paths from the working directory
(`/mnt/cached_oses/qiming/tmp_fused_emu`), adjust them before rerunning.

| case | status | gain |
|---|---|---|
| qk_norm_rope -> q `scaled_fp8_quant` | **done**: `fused_qk_norm_rope` writes the fp8 q (vllm-xpu-kernels + vllm-xpu PRs) | ~62 us/layer, TTFT -3.3% |
| post layernorm -> MoE (w13 quant, gate, remap), one kernel (`post_norm_mxfp8/`) | prototyped, **parked** | none (75 vs 72 us) |
| same, split in two kernels, no bf16 norm write (`post_norm_split/`) | bit-exact prototype, **parked** | ≈ 0 net (338.8 -> 337.7 us chain) |

## 1. qk_norm_rope with an fp8 q output (`qk_norm_rope_fp8q/`)

`fused_qk_norm_rope(..., q_out, q_scale)`: q is normed + roped and written as fp8 e4m3 (static
per-tensor scale, same convert as `static_scaled_fp8_quant`), k roped in place, v untouched. The
dead bf16 q round trip (~67 MB/layer at m=4096) and the q quant kernel are gone.

Applies whenever attention takes an fp8 query: fp8 KV cache + `VLLM_XPU_SUPPORT_FP8_QUERY=1` +
per-tensor q scale (default 1.0 without a checkpoint scale), i.e. also for bf16-weight models with
`--kv-cache-dtype fp8`. Model side only `qwen3_moe/xpu/model.py` (`VLLM_XPU_USE_CUSTOM_MODEL=1`).

`--chain` replay (`emu.py`, wraps `../fp8_attn/attn_mfu_bench.py`), m=4096 steps, us/layer:

| | qk_norm_rope | q quant | kv_write | decode | prefill | total |
|---|---|---|---|---|---|---|
| baseline | 62.1 | 61.6 | 16.8 | 214.0 | 296.3 | 651.4 |
| fused (integrated, `_C` asm path) | 63.6 | - | 14.5 | 214.2 | 296.1 | 589.0 |

Model (Qwen3-30B-A3B MXFP8 + fp8 attn, TP1, max_num_batched_tokens 4096): TTFT 799.78 ->
773.68 ms; gsm8k unchanged.

Correctness: q / k bit-exact to `fused_qk_norm_rope` + `static_scaled_fp8_quant` except a few
1-ulp values (fp32 sum order of the RMS, the same noise as the original kernel's own
heads-per-warp variants); torch.compile / XPU graph give the eager result
(`test_bitexact.py`, `test_compile_graph.py`, kernels repo `tests/test_fused_qk_norm_rope.py`).

Integration pitfall (fixed): vllm-xpu-kernels builds `_C` with `-DVLLM_FP8_QUANT_DISABLE_ASM=1`
(portable, also for Xe2); the Xe3p `fcvt` versions of the quant sources live in
`libquant_asm_xe_3.so` (`csrc/quant_asm_entry.cpp`) and `csrc/quant_dispatch.cpp` routes to them at
runtime. Compiled only into `_C`, the kernel took the software fp8 convert: 73 vs 52 us isolated,
78.8 vs 63.6 us in the chain (`results/integrated_C_fallback_*` vs `integrated_C_asm_*`). Also
note: two libraries with the same SYCL kernel name in one process run the first loaded image,
so A/B the builds in separate processes (`isolated.py`).

## 2. post layernorm -> MoE (`post_norm_mxfp8/`)

**Does the writeback really have to happen?** (`l2_writeback.py`) A producer that writes W MB
nobody reads again slows the next read-only kernel by ~W MB at read bandwidth, saturating at
~30 MB (L2 = 32 MB): dead dirty lines are written back, there is no discard. Rewriting the same
lines while they are in L2 costs one writeback, not one per write. So only not writing helps.
Here the residual (16.8 MB) is needed by the next layer; only the normed bf16 (16.8 MB) is dead
after the gate GEMM and the w13 quant.

**Option A** (norm writes mxfp8, `emu_postnorm.py`, step 1555, us/call): norm + w13 quant + gate +
remap 173.5 -> 148.4 (existing `rms_norm_per_block_quant` 45.6 us, remap 108.8 -> 91.7).
Blocked: the checkpoint keeps every `mlp.gate` in bf16 on purpose, and there is no XPU kernel for
an mxfp8 activation x bf16 weight (`torch._scaled_mm` rejects mx scales, `probe_gate_fp8.py`).
The router would need an fp8 input (accuracy risk) plus a new GEMM.

**Option C** (one kernel: add + RMSNorm + mxfp8 + bf16 router logits, no bf16 normed output):

| m=4096, clean L2, us | norm part | gate part | total |
|---|---|---|---|
| current: `fused_add_rms_norm` + `per_token_group_quant_mxfp8` + `F.linear` | 35.5 + 19.6 | 16.8 | **71.8** |
| joint_matrix prototype (`postnorm_mx_gate.cpp`, TM=16) | 55.8 | 29.6 | 88.2 |
| cute v3 (`cute/postnorm_mx_gate_v3.cpp`, WM=32, SG 2x4) | 53.7 | 27.3 | **75.0** |

- Numerics are fine: residual and scales bit-exact, q <= 12 / 16.7M differ (1 ulp, sum order),
  logits 0.1% 1-ulp, router top-8 == current on 99.98-100% of rows (real layer-20 weights).
- cute GEMM alone (`cute/gate_gemm.cpp`, structure of sycl-tla `examples/cute/tutorial/xe_gemm.cpp`):
  20.0 us best (256x128x32, SG 8x2), bit-identical to oneDNN (16.8 us); bound by reading A.
- The A MMA fragment (`XE_DPAS_TT<8,float,bf16>`) gives lane l columns k0+l and k0+16+l of all
  SG_M rows, so rebuilding A as bf16(z * inv_rms[row] * w[k]) in registers is cheap
  (`cute/print_layout.cpp`).
- The norm part is the limit, not HBM: with m=1024 (all data in L2) it still takes 30 us vs 13.8
  for the two current kernels. Under grf 256 an EU runs 4 threads and every sub-group handles its
  rows serially; the current norm runs 256 work-items per row. More rows per sub-group made it
  slower (register pressure). The two parts do not overlap (all WGs in the same phase).
- In the MoE chain the expected gain of v3 is 0-7 us/layer (remap 92-101 us after it), below
  noise. It needs a ~50 us kernel (~30 us/layer); the only design that gets there is splitting
  sub-groups into norm / DPAS roles to overlap the parts. Parked in favour of
  `silu_and_mul_mxfp8_quant` (52% MBU, ~60 us/layer, `../moe_kernels/README.md`; since done,
  159 -> 104 us, `../moe_kernels/silu_mul_quant_opt/`).

For a bf16 model (bf16 MoE input) there is no w13 quant and the normed bf16 is read by the gate
and the experts, so it is not dead data; the dirty-L2 writeback there can only be moved, and
option A/C do not apply (not measured).

## 3. post layernorm split in two kernels (`post_norm_split/`)

The kernels are split so that the dead bf16 norm is never written, and neither kernel has to do
the other's work:
- **K1 `PostNormMx`**: the structure of `fused_add_rms_norm`, followed by the
  `per_token_group_quant_mxfp8` math. It writes the residual, xq, xs and `inv_rms` (16 KB).
- **K2 `RouterGemmNorm`**: a cute router GEMM that rebuilds `bf16(residual * inv_rms * w)` in its A
  prologue.

Correctness: K1 is bit-identical (all 48 checkpoint layers, m 1…8192). K2 rebuilds the norm
exactly. Against oneDNN, ~0.02% of the logits sit on rounding ties and differ by 1 ulp
(accumulation order); the top-8 set is unchanged in 589824 tokens.

Chain at m=4096 (48 real layers, the remap of branch `qiming/faster_ScaleRemap`):
- The downstream read is 15.7 us faster: the 16.8 MB norm is never written back, and the w13 quant
  kernel is gone.
- But K1 (55.4) is not faster than norm + quant (53.1), and K2 (19.0; prologue +5 us) is slower
  than oneDNN (12.4).
- Net ≈ 0.

To win, K1 would need to reach ~45 us and K2 ~14 us. See `post_norm_split/README.md` for the ideas
(double-buffered A rebuild, SLM-shared rebuild, 2 rows per K1 work-group). Parked: large change for
an uncertain ~20 us/layer.

# PR drafts: all-to-all + GEMM for the row-parallel o_proj in eager SP (MXFP8)

Two PRs. The DeepSymm one adds the op; the vLLM one uses it, opt-in per layer.

---

## PR 1: DeepSymm

### Title

async_tp: add fused_all_to_all_scaled_matmul_v2 (all-to-all of the FP8 input + one GEMM with the full weight)

### Description

#### Summary

Adds `fused_all_to_all_scaled_matmul_v2`. It produces the same result as
`fused_scaled_matmul_v2_reduce_scatter`, but it exchanges the quantized input instead of the
BF16 partial sums.

On PCIe-connected XPUs the reduce-scatter of a row-parallel layer is bandwidth bound. For
Qwen3-30B-A3B o_proj (K=4096, N=2048) at TP4, each rank sends 3 x 1024 x 2048 BF16 partials
(12 MB). With the all-to-all, each rank sends 3 x 1024 x 1024 FP8 values plus their E8M0
scales (about 3 MB), a quarter of the bytes. Each rank then runs one GEMM over the full K for
its own rows. The GEMM has the same FLOPs as before (M/G x K instead of M x K/G).

The trade-off is that the caller has to keep the full weight of the layer on every rank.

#### API

```python
fused_all_to_all_scaled_matmul_v2(
    A,          # [M, K/G]   this rank's K slice, all M rows (FP8)
    B,          # [K, N]     full weight
    A_scale,    # [M, K/(32G)] E8M0
    B_scale,    # [N, K/32]    E8M0
    recipe_a, recipe_b,  # BlockWise1x32 only
    group_name,
    bias=None, result_scale=None, out_dtype=None, use_fast_accum=False,
) -> Tensor     # [M/G, N]: rows [r*M/G, (r+1)*M/G) of concat_k(A_0..A_{G-1}) @ B
```

- `bias` is added on every rank, because every rank produces complete rows.
- Invalid recipes or shapes raise `ValueError`.

#### Implementation

All changes are in `deep_symm/async_tp/__init__.py` and are Python only.

- `_push_all_to_all_scaled_matmul` (default path):
  - Each rank pushes every peer that peer's rows of its K slice (data and scale) into a
    per-source slot of the peer's workspace.
  - One barrier confirms that all data has arrived.
  - The slots are concatenated along K. The local slice is read straight from the input and is
    never copied.
  - One `_scaled_mm` runs over the full K. Like the other MXFP8 paths, it uses the GEMM
    registered with `register_mxfp8_gemm` (vLLM registers `_xpu_C.fp8_gemm`), and falls back to
    `aten._scaled_mm_v2` when nothing is registered.
- It reuses the push-ring infrastructure: the double-buffered workspace (no opening barrier
  between consecutive push calls), the cached workspace views, `_PushRing`, and the
  graph-capture fallback.
- `_plain_all_to_all_scaled_matmul`: a reference implementation based on
  `all_to_all_single`. Setting `ASYNC_TP_PUSH_A2A=0` selects it.

#### Env knobs

| Env | Default | Meaning |
|---|---|---|
| `ASYNC_TP_PUSH_A2A` | 1 | 0 = use the `all_to_all_single` reference path |

#### Performance

o_proj of Qwen3-30B-A3B (N=2048, K=4096), MXFP8, input already quantized. 4x XPU over PCIe.
Times are in µs, the max over ranks, and the median of 3 rounds.
- "device" is XPU graph replay.
- "eager" is back-to-back eager calls.
- "current best" is the push-ring `fused_scaled_matmul_v2_reduce_scatter`.

| TP | M | vLLM XCCL RS (eager) | current best: device / eager | **this PR: device / eager** |
|---|---|---|---|---|
| 4 | 2048 | 177 | 156 / 154 | **74 / 97** |
| 4 | 3072 | 227 | 220 / 218 | **99 / 97** |
| 4 | 4096 | 300 | 288 / 286 | **123 / 120 (-58%)** |
| 2 | 2048 | 139 | 112 / 119 | **95 / 89** |
| 2 | 3072 | 181 | 157 / 153 | **134 / 128** |
| 2 | 4096 | 239 | 206 / 202 | **173 / 168 (-17%)** |

- The GEMM time is the same in both layouts (TP4, M=4096: 35 vs 38 µs), so the whole gain
  comes from communication.
- TP2 gains less, because the bytes only halve: the RS sends 1 BF16 chunk, the all-to-all sends
  the FP8 equivalent.
- Eager time is close to device time, so the extra host work does not limit the op.

#### Testing

New `tests/test_all_to_all_scaled_matmul.py`. Every case is checked on all ranks:
- **shapes**: 5 (M, K, N) shapes, down to 1 row per rank. The result must be bitwise equal to
  the `all_to_all_single` reference and within 1% relative error of the reduce-scatter of the
  K-sharded weight. The measured error is ≤ 3.5e-3, the same as the existing RS path.
- **plain_env**: `ASYNC_TP_PUSH_A2A=0` gives the same result.
- **bias**: the bias is added on every rank.
- **reuse**: new inputs on every call, so stale workspace data would show up.
- **args**: unsupported recipe, M not divisible by G, wrong K, and wrong scale rows all raise
  `ValueError`.
- **burst**: back-to-back calls with random M, mixed with push-ring AG/RS calls (they share the
  double-buffered workspace), with random per-rank device skew.
- **graph**: captured in an XPU graph and replayed with new inputs.

Results:
- TP2 and TP4, each with and without `inference_mode` / `fp8_gemm`, plus TP4 with `fp8_gemm`
  only: all pass.
- `tests/test_async_tp_push_stress.py` (regression) passes on TP2 and TP4.

```bash
mpirun -n 4 python -u tests/test_all_to_all_scaled_matmul.py --inference_mode --vllm_ops
```

`--vllm_ops` registers `_xpu_C.fp8_gemm` through `register_mxfp8_gemm`, as vLLM does.

Depends on the `register_mxfp8_gemm` change (DeepSymm `7efac49`). This branch should be
rebased onto it before merging. The two merge without conflicts.

---

## PR 2: vLLM

### Title

[XPU][Perf] Eager SP: run selected row-parallel MXFP8 layers as all-to-all + GEMM (VLLM_XPU_SP_A2A_RS_LAYERS)

### Description

#### Summary

With `--enable-eager-sp --enable-eager-sp-fuse-gemm-comms`, the row-parallel layers listed in
`VLLM_XPU_SP_A2A_RS_LAYERS` replace GEMM + reduce-scatter with DeepSymm's
`fused_all_to_all_scaled_matmul_v2`: an all-to-all of the FP8 input, then one GEMM with the
full weight. On Qwen3-30B-A3B at TP4 this reduces the o_proj traffic to a quarter and lowers
TTFT by 12%.

The feature is opt-in. With the env unset, nothing changes.

#### Changes

- `vllm/envs.py`: new `VLLM_XPU_SP_A2A_RS_LAYERS`. It is a comma-separated list of layer-name
  suffixes, for example `o_proj`. The default is empty, which means off.
- `fused_comm/deep_symm.py`, `DeepSymmMXFP8FusedCommKernel`:
  - **When the new path is used**: `fused_gemm_rs` switches to the all-to-all when the layer
    prefix matches, tp > 1, and the installed DeepSymm provides the op. Otherwise the existing
    reduce-scatter path runs.
  - **Full weight**:
    - The full weight and its scale are gathered from the TP ranks' K shards on first use and
      then cached. The cache is rebuilt if `layer.weight` is replaced.
    - The shard's weight layout (K- or N-contiguous) is kept.
    - The first use is in the memory-profiling run, so the extra memory is accounted for.
  - **Bias**: the full bias is added on every rank. The reduce-scatter path only adds it on
    rank 0.
  - **Fallback**: if the token count is not divisible by tp, the call falls back to the
    reduce-scatter path.

#### Memory

Every matched layer keeps its full weight on every rank. For Qwen3-30B-A3B o_proj that is
4096 x 2048 FP8 = 8 MB per layer, so 48 layers add about 300 MB per rank at TP4 and about
200 MB at TP2. Do not enable it for large layers such as the `down_proj` of dense models.

#### Performance

Qwen3-30B-A3B MXFP8, 4x XPU over PCIe, vLLM serve (input 3500 / output 1500, concurrency 68,
400 prompts). Both runs use eager SP with fused GEMM comms.

| | TTFT |
|---|---|
| TP4, reduce-scatter o_proj | 766 ms |
| TP4, `VLLM_XPU_SP_A2A_RS_LAYERS=o_proj` | **674 ms (-12%)** |

At TP2 the gain is within run-to-run noise. The op saves about 34 µs per layer there, which is
about 1.6 ms per prefill step.

#### Usage

```bash
VLLM_XPU_SP_A2A_RS_LAYERS=o_proj python3 -m vllm.entrypoints.openai.api_server ... \
  -tp 4 --enable-eager-sp --enable-eager-sp-fuse-gemm-comms ...
```

#### Testing

New `tests/kernels/test_xpu_deep_symm_a2a_rs.py`. It runs on CPU with DeepSymm, the TP group
and quantization faked. 14 tests pass:
- **gating**: the path is enabled only for a matching suffix, tp > 1, and a DeepSymm that has
  the op. It stays off for an empty env, a non-matching layer, tp=1, and an older DeepSymm.
- **gathered weight**: the gathered weight and scale are byte-identical to the full checkpoint
  tensors, for rank 0/1 and for both weight layouts. The gathered weights are cached and are
  gathered again after the weight is replaced.
- **bias**: the bias is passed on non-zero ranks too, and dropped with `skip_bias_add`.
- **fallbacks**: an odd token count falls back to the reduce-scatter path without gathering.
  A non-matching layer uses the reduce-scatter path.

Requires the DeepSymm PR above. Without it, the env has no effect.

The `fp8_gemm` registration (`qiming/_register_mxfp8_gemm`, `d95119552c`) touches the same
spot in `DeepSymmMXFP8FusedCommKernel.__init__`. Whichever lands second needs a trivial
conflict fix that keeps both additions. The unit tests work with and without the registration,
because the fake DeepSymm has no `register_mxfp8_gemm`.

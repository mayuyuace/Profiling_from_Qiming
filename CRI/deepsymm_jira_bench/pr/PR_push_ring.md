# PR draft

## Title

async_tp: push-ring AG/RS for MXFP8 sequence parallelism, low host overhead for eager SP prefill

## Description

### Summary

Speeds up `fused_all_gather_scaled_matmul_v2` / `fused_scaled_matmul_v2_reduce_scatter`
for MXFP8 (`BlockWise1x32`) on PCIe-connected XPUs. The target is vLLM eager sequence-parallel
prefill (`--enable-eager-sp-fuse-gemm-comms`): the SP steps run outside graphs, so host
overhead is on the critical path.

Before this PR, enabling fused GEMM comms made TTFT worse than leaving it off. With this PR
it lowers TTFT by about 11-12% on TP2 and TP4.

Only `deep_symm/async_tp/__init__.py` changes, plus a new stress test. The new paths apply only to:
- AG: `gather_dim=0`, 2D A and a row-sharded 2D scale, `return_A=False`
- RS: 2D A scattered along dim 0, `sum`/`avg`, scales other than 128x128 block

All other calls take the existing paths unchanged.

### Changes

1. **Push ring AG / RS** (`_push_all_gather_scaled_matmul`, `_push_scaled_matmul_reduce_scatter`)
   - Each rank pushes its shard (AG) or the peers' partials (RS) straight into the peers'
     workspace slots, then a single barrier confirms arrival. This replaces the per-step
     signals/events and RS's `stacked_partials + torch.sum`.
   - `single` mode: fewest launches. `split` mode: the local GEMM overlaps the pushes.
     `auto` uses split for TP2 and single otherwise.
2. **Host overhead reductions** (eager)
   - Cache the workspace rendezvous handle and the per-layout workspace views.
   - Double-buffered workspace: consecutive push calls alternate between the two halves, so the
     opening barrier is dropped. It falls back to barrier mode when another path used the
     workspace, when the workspace is reallocated, and permanently once a push call is
     graph-captured.
   - No backend-stream hops when nothing can overlap (single mode).
   - New `register_mxfp8_gemm(fn)` hook: callers can register an out-of-place MXFP8 e4m3
     GEMM that `_scaled_mm` uses instead of `aten._scaled_mm_v2`. DeepSymm itself never looks
     up vLLM ops; vLLM registers `torch.ops._xpu_C.fp8_gemm` from
     `DeepSymmMXFP8FusedCommKernel` (companion vLLM change). It runs the same kernels as aten
     (bitwise-identical output) at about half the host cost. Without a registration, aten is
     used. RS split mode also uses it, with one output per GEMM, so the output never needs to
     be contiguous.
     Effect (eager b2b per AG+RS pair): about -45-50 us host, -15-19% at M <= 2048, none at
     M = 4096 where the pair is device bound.
   - Cache the K-major layout of static B scales (validated by weakref), which skips aten's
     per-call clone and extra kernel.
   - `_log_async_tp_path` returns early when INFO logging is off.

### Env knobs (all default on / auto)

| Env | Default | Meaning |
|---|---|---|
| `ASYNC_TP_PUSH_AG`, `ASYNC_TP_PUSH_RS` | 1 | 0 = previous implementation |
| `ASYNC_TP_PUSH_AG_GEMM`, `ASYNC_TP_PUSH_RS_GEMM` | auto | `single` / `split` |
| `ASYNC_TP_PUSH_DOUBLE_BUFFER` | 1 | 0 = barrier at the start of every call |

The MXFP8 GEMM is chosen by registration, not an env: `register_mxfp8_gemm(None)` goes back to
aten.

### Performance

Qwen3-30B-A3B MXFP8, 4x XPU over PCIe, vLLM serve (input 3500 / output 1500,
concurrency 68, 400 prompts).
Baseline: eager SP with MoE SP (`--enable-eager-sp`) and without fused GEMM comms.
This PR: the same, plus `--enable-eager-sp-fuse-gemm-comms`.

| | TTFT, MoE SP only | TTFT, + fused GEMM comms (this PR) |
|---|---|---|
| TP2 | 978 ms | 862 ms (-11.9%) |
| TP4 | 816 ms | 727 ms (-10.9%) |

Op level, one AG+RS pair per layer, M=4096 tokens:

| | metric | a6a4deb | this PR | vLLM XCCL + fp8_gemm |
|---|---|---|---|---|
| TP4 | device time (graph) | 581 us | 485 us (-17%) | - |
| TP4 | eager back-to-back | 821 us | 486 us (-41%) | 635 us |
| TP2 | device time (graph) | 473 us | 379 us (-20%) | - |
| TP2 | eager back-to-back | 596 us | 408 us (-32%) | 562 us |

Host enqueue time per AG+RS pair (TP4, M=4096): ~351 us for the push ring without the host
optimizations, ~200 us with them.

### Testing

- Existing scaled AG/RS tests (`test_fused_scaled_matmul_v2_reducescatter.py`,
  `test_allgather_scaled_matmul_v2.py` with all scale modes and with/without `return_A`,
  `test_fused_scaled_matmul_reducescatter.py`, `test_allgather_scaled_matmul.py`):
  50/50 pass on TP2 and TP4.
- New `tests/test_async_tp_push_stress.py`: bursts of back-to-back fused AG/RS calls with
  random M and random per-rank device skew. Every result is checked against the `_plain_*`
  references (AG bitwise equal, RS relative error < 1%). The test exercises the
  double-buffered workspace, and it catches a deliberately broken variant (no barrier, no
  alternation). It passes on TP2 and TP4, with and without `inference_mode` / a registered
  `fp8_gemm` (`--vllm_ops`).

  ```bash
  mpirun -n 4 python -u tests/test_async_tp_push_stress.py --inference_mode --vllm_ops
  ```

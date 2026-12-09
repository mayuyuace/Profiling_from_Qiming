# Qwen3-30B-A3B fp8 attention at m=4096 on CRI SKU1

Question: in the m=4096 rows of `kernel_vs_projection.xlsx` the `attn` op runs **two FMHA
kernels per layer**. Is that expected, and are their times reasonable?

Short answer: yes. m=4096 steps mix chunked prefill and decode rows. The XPU_ATTN backend
splits each step into a decode-only call and a prefill-only call, so each layer launches two
kernels. Both run at the expected efficiency: decode reaches **~73% MBU** (memory bound) and
prefill reaches **~400 TFLOPS = ~30% MFU** (compute bound). This folder reproduces the model's
per-step times within 3% without running the model.

## Setup

| | |
|---|---|
| model | Qwen3-30B-A3B, 48 layers, 32 q heads / 4 KV heads, head_dim 128, block 64 |
| run | vllm-xpu kernel_bench `mxfp8/tp1`, TP=1, mxfp8 weights, **fp8 query + fp8 KV cache**, LBNHC KV layout |
| backend | `XPU_ATTN` (server log: `Using XPU_ATTN backend.`) |
| card | CRI **SKU1** `0x674c` → LMProj preset `CRI_160G`: **fp8 1310 TFLOPS** (2500 MHz), **1536 GB/s** |
| sw | vllm-xpu `6cee31d98a`, vllm_xpu_kernels `0.1.dev779+g6405e5642`, torch `2.16.0a0+gite670ef4` |

Note: SKU1 is not `cri4` (SKU4 `0x674f`: fp8 600 / bf16 300 TFLOPS, 1370 GB/s). On these cards
a bf16 GEMM alone reaches ~370 TFLOPS, which is above the cri4 bf16 peak of 300.

## Why there are two kernels

The m=4096 run has 110 steps. Each step holds 2–3 prefill rows (3970–4095 new tokens in total)
plus 1–126 decode rows (context ~3.5–5K). `vllm/v1/attention/backends/xpu_attn.py`
(`_forward_decoder_attention`) orders the batch decode-first and makes two calls:

| call | kernel | rows | bound |
|---|---|---|---|
| decode-only (`max_seqlen_q=1`) | `XeFMHAFwdSplitKVKernel<DecodeProblemShape>` (+ `ReduceSplitK` when it splits KV) | decode | memory |
| prefill-only | `XeFMHAFwdKernel<FMHAProblemShape>` (causal chunk prefill) | prefill | compute |

`kv_write` (`reshape_and_cache_flash`) and `q_fp8_quant` (`scaled_fp8_quant`) are also launched
once per layer.

## Reproduce

```bash
git clone https://github.com/mayuyuace/Profiling_from_Qiming.git
cd Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/fp8_attn
# any env with torch-xpu + vllm (XPU) + vllm_xpu_kernels; in a container use `bash -l`
VENV=/path/to/venv DEVICE=3 bash run.sh         # ~1 min
```

`run.sh` does three things:
1. `gemm_probe.py` checks that every card is idle before the run.
2. `attn_mfu_bench.py` replays all 110 steps.
3. `gemm_probe.py` runs again to check that the card stayed idle.

Outputs go to `results/`. Useful flags of `attn_mfu_bench.py`: `--num-steps N`,
`--peak-tflops/--peak-gbs` (for other SKUs), `--iters`.

- `--chain`: before every layer, run `fused_qk_norm_rope` (in place on qkv), then use
  `Attention.forward`'s order (q quant → kv_write → FMHA). The kernels then start from the
  model's L2 state. With it, all four attention kernels match the model within 4%; without it,
  the q quant is too fast (49 vs 63 µs). See `../dirty_l2_analysis.md`.
- `--order decode-first|prefill-first`: the order of the two FMHA calls. The backend runs
  decode-first. prefill-first makes decode ~10 µs slower, because the prefill's 33.5 MB output
  writeback then lands on it (`results/order_*.log`).

**The card must be idle.** An idle SKU1 card gives ~365–370 TFLOPS in `gemm_probe.py`. In our
first run, device 0 was shared with other users' `vLLM-Omni::DiffusionWorker` processes. On that
card every kernel was inflated (`ReduceSplitK` took 126 µs instead of 3 µs, `kv_write` took
100 µs instead of 17 µs) and decode time jumped between ~90 and ~300 µs on neighbouring steps.
Another card ran at half speed (~180 TFLOPS) for a while. If the results look bimodal, check
the card first.

### What the bench replays

For each m=4096 step in `data/steps_kernels.csv`, the bench builds one layer's inputs exactly
as the backend does:
- the real `(context_len, num_scheduled_tokens)` of every request, in decode-first order;
- vLLM's block ids, obtained by replaying the block allocator over the whole run;
- block table rows padded to `max_model_len/64` columns;
- the LBNHC fp8 KV cache;
- q/k/v as views of one fused qkv tensor;
- per-tensor scales expanded to `(num_seqs, kv_heads)`.

It then calls `reshape_and_cache_flash → scaled_fp8_quant → flash_attn_varlen_func(decode) →
flash_attn_varlen_func(prefill)`. KV caches rotate through ≥2 GiB of copies, so every call reads
cold KV, as the 48 layers do. Times come from torch.profiler (device time, mean of 10 iters).

### Metrics

```
FLOPs  = 4 * 128 * 32 * attended (q,k) pairs            # QK^T + PV
         prefill row (ctx c, n new tokens): n*c + n(n+1)/2   (causal)
         decode row  (ctx c):               c + 1
bytes  = KV read of attended tokens (ctx+n) * 4 kv_heads * 2 * 128 * 1B (fp8)
         + Q read (fp8) + O write (bf16)
TFLOPS = FLOPs / t     MFU = TFLOPS / 1310
GB/s   = bytes / t     MBU = GB/s   / 1536
```

## Results (device 3, idle; `results/m4096_mfu.log`)

Per layer, mean over 110 steps (TFLOPS and BW are mean FLOPs or bytes divided by mean time):

| kernel | µs | GFLOP | MB | TFLOPS | GB/s | MFU | MBU | in-model µs | bench/model |
|---|---|---|---|---|---|---|---|---|---|
| decode (SplitKV + ReduceSplitK) | 207.0 | 3.69 | 231 | 17.8 | 1117 | 1.4% | **72.7%** | 212.2 | 97.5% |
| prefill (FMHAFwd) | 289.3 | 115.5 | 56 | **399.1** | 192 | **30.5%** | 12.5% | 281.1 | 102.9% |
| kv_write | 17.8 | | | | | | | 16.7 | 106.7% |
| q_fp8_quant | 49.4 | | | | | | | 63.3 | 78.1% |

Decode kernel vs number of decode rows:

| decode rows | steps | GB/s | MBU |
|---|---|---|---|
| 0–31 | 27 | 836 | 54.4% |
| 32–63 | 28 | 1109 | 72.2% |
| 64–95 | 28 | 1154 | 75.2% |
| 96+ | 27 | 1125 | 73.2% |

Example steps (µs per layer; "model" is the in-model time for the same step):

| step | decode rows | decode bench | decode model | MBU | prefill bench | prefill model | MFU |
|---|---|---|---|---|---|---|---|
| 1505 | 1 | 12.6 | 13.1 | 18.6% | 257.7 | 250.6 | 30.6% |
| 1515 | 12 | 56.1 | 58.8 | 50.2% | | | |
| 1532 | 32 | 108.6 | 111.9 | 69.3% | | | |
| 1562 | 67 | 213.1 | 221.6 | 74.2% | | | |
| 1589 | 98 | 332.2 | 342.0 | 69.9% | | | |
| 1614 | 126 | 391.4 | 388.1 | 76.6% | | | |

Every step is listed in `results/m4096_mfu.csv`.

## Conclusions

1. **The two kernels are expected.** They come from the XPU_ATTN decode/prefill split. Their
   sum (~496 µs per layer) is the m=4096 attention cost. The decode share grows linearly with
   the number of decode rows (13 → 390 µs). The prefill share stays flat (~260–320 µs for ~4K
   tokens).
2. **Decode is reasonable:** 72–77% MBU once there are ≥32 decode rows, close to pure decode
   (m=128: ~1.2 TB/s). With few rows the kernel has too few work-groups: MBU is 19% at 1 row
   and 50% at 12 rows. There is a small drop around 98 rows (76% → 69%), which is likely the
   split-KV heuristic switching.
3. **Prefill is the main gap:** ~400 TFLOPS on every step (375–413), i.e. ~30% of the 1310 fp8
   peak. The pure 3500-token prefill in the same run reaches about the same rate (233 µs ≈
   431 TFLOPS). So running in a mixed batch does not slow prefill down; the kernel itself is the
   limit.
4. **`kernel_vs_projection.xlsx` understates the m=4096 attention.** Its
   `measured/projected = 0.843` compares only the prefill kernel against LMProj's whole
   attention node. The decode kernel row is marked "projected counted on the main-kernel row"
   and is left out. With both kernels the ratio is ≈1.48. LMProj also models a mixed step as one
   uniform shape (e.g. `118x2189x4096`) instead of separate prefill (causal FLOPs) and decode
   (KV bytes) terms.

## Files

| file | |
|---|---|
| `attn_mfu_bench.py` | self-contained replay plus TFLOPS/BW/MFU/MBU per kernel; per-step comparison with the model |
| `gemm_probe.py` | checks that each card is idle (bf16 GEMM TFLOPS) |
| `run.sh` | probe → bench → probe, outputs in `results/` |
| `extract_model_attn.py` | rebuilds `data/model_attn_per_step.csv` from kernel_bench `run_kernels.log` (360 MB, not included) |
| `data/steps_kernels.csv` | per-step requests of the profiled run (kernel_bench `mxfp8/tp1`, TRACE) |
| `data/model_attn_per_step.csv` | in-model per-step attention kernel times (µs per layer) |
| `data/kernel_vs_projection.xlsx` | kernel_bench vs LMProj summary of the same run |
| `results/` | logs and per-step csv of the run above |

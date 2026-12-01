# Qwen3-30B-A3B attention kernel bench (single rank, no model)

Date: 2026-12-01 · Hardware: CRI (cri4), 1 XPU · vllm-xpu `qiming/kernels_profiling_v2` + vllm-xpu-kernels `main` (`flash_attn_varlen_func`)

## What it does

`attn_bench.py` replays one decoder layer's attention on **one rank** exactly as the XPU_ATTN backend (`vllm_xpu_kernels`) runs it in the served model, without loading the model:

| step | op | notes |
|---|---|---|
| 1 | `ops.reshape_and_cache_flash` | write this step's K/V into the paged cache (`[blocks, kv_heads, 64, 2*128]`, transpose/split like the backend) |
| 2 | `ops.scaled_fp8_quant` | mxfp8 only (fp8 KV cache and fp8 query): static per-tensor query quant on the strided q view of qkv |
| 3 | `xpu_ops.flash_attn_varlen_func` | decode-first batch; a mixed batch runs as a decode-only call and then a prefill-only call (same args as `xpu_attn_kernels.py`) |

- **Geometry**: Qwen3-30B-A3B has 32 query heads, 4 KV heads, head_dim 128, block size 64. Heads are split per rank at the given TP (TP=4: 8 q heads, 1 KV head).
- **Workload**: the real per-step requests (context length and scheduled tokens) of a given `m` (tokens per step), from the kernel_bench `steps.csv`. That file is parsed from the TRACE run log (`run_step.log`), which records `context_len` and `num_scheduled_token` for every request of every step. By default the bench uses the first N steps of that `m`, where N is the number of steps the model profiled.
- **Reference = LMProj, same requests**: `compare_with_projection.py` projects attention with LMProj for exactly these steps (`lmproj_csv/len<m>.step<k>.csv.{prefill,decode}.csv`, `--requests` from the same `steps.csv`). With `--lmproj-csv-dir` the bench compares every step with that projection:
  - **decode-only step**: `fmha_decode` + `reduce_splitk` is compared with `attention[...]` in `decode.csv`;
  - **mixed step**: all attention kernels (the decode call plus the prefill call) are compared with `attention[...]` in `prefill.csv`, because LMProj projects the whole step's requests as one attention;
  - **query quant**: `q_fp8_quant` is compared with `quantize[fp8]` in `prefill.csv`;
  - **KV write**: `kv_write` is not modeled by LMProj.
- **Timing**: torch.profiler device time, grouped by kernel: `kv_write`, `q_fp8_quant`, `fmha_decode`, `reduce_splitk`, `fmha_prefill`. All values are us per layer.
- **Options**:
  - `--compare-xlsx`: also print the in-model kernels from `kernel_vs_projection.xlsx`, for reference only. That is the profiled run (`server_kernels.sh`), a different run from the TRACE run, so its request mix is not identical;
  - `--per-step`: print each step's decode/prefill count, max KV length, kernel times and LMProj value;
  - `--min-kv-gib`: rotate KV cache copies (default 2 GiB);
  - `--gap-ms`: device idle time between calls.

## Usage

```bash
# one config, inside the qiming container, one XPU
ZE_AFFINITY_MASK=0 python attn_bench.py --quant mxfp8 --tp 4 --m 72 \
    --steps-csv <kernel_bench>/mxfp8/tp4/steps.csv \
    --lmproj-csv-dir <kernel_bench>/mxfp8/tp4/lmproj_csv \
    --compare-xlsx <kernel_bench>/mxfp8/tp4/kernel_vs_projection.xlsx --per-step

# all six configs x (decode, 4096) -> logs/
docker exec qiming bash -lc 'bash /mnt/disk1/qiming/Profiling_from_Qiming/CRI/Qwen3-30B-A3B/attn_bench/run_all.sh'
```

`<kernel_bench>` is `/mnt/disk1/qiming/vllm-xpu/tools/profiler/kernel_bench`. A full sweep takes about 15 minutes on one XPU.

## Results (bench vs LMProj on the same requests, us per layer)

`LMProj/bench` is the share of the LMProj projection that the kernel achieves (100% = runs at the projection). LMProj is a hardware-peak (roofline) value.

### Decode

| config | m | steps | bench attention | LMProj attention | **LMProj/bench** | bench q fp8 quant / LMProj | bench KV write (not modeled) |
|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 72 | 308.0 | 279.8 | **90.9%** | – | 1.63 |
| bf16 TP=2 | 62 | 63 | 185.5 | 166.8 | **89.9%** | – | 1.55 |
| bf16 TP=4 | 68 | 58 | 99.6 | 91.5 | **91.9%** | – | 1.54 |
| mxfp8 TP=1 | 72 | 54 | 208.6 | 194.0 | **93.0%** | 2.15 / 0.65 (30%) | 2.17 |
| mxfp8 TP=2 | 74 | 53 | 106.8 | 99.7 | **93.3%** | 1.66 / 0.33 (20%) | 2.02 |
| mxfp8 TP=4 | 72 | 54 | 65.8 | 48.5 | **73.8%** | 1.48 / 0.16 (11%) | 1.78 |

Bench attention = `fmha_decode` + `reduce_splitk`; only mxfp8 TP=4 uses split-KV.

### m=4096 (mixed chunked-prefill steps)

| config | steps | bench attention (decode call + prefill call) | LMProj attention | **LMProj/bench** | bench q fp8 quant / LMProj | bench KV write |
|---|---|---|---|---|---|---|
| bf16 TP=1 | 43 | 695.1 (169.9 + 525.3) | 537.1 | **77.3%** | – | 18.3 |
| bf16 TP=2 | 52 | 387.2 (111.1 + 276.1) | 281.6 | **72.7%** | – | 9.0 |
| bf16 TP=4 | 57 | 220.8 (62.9 + 157.8) | 144.8 | **65.6%** | – | 4.7 |
| mxfp8 TP=1 | 61 | 453.3 (122.8 + 330.5) | 295.8 | **65.3%** | 49.9 / 36.8 (74%) | 18.9 |
| mxfp8 TP=2 | 62 | 243.5 (68.3 + 175.2) | 148.8 | **61.1%** | 29.1 / 18.4 (63%) | 8.3 |
| mxfp8 TP=4 | 61 | 142.8 (43.0 + 99.9) | 74.0 | **51.8%** | 10.6 / 9.2 (87%) | 5.1 |

`steps` is the number of steps that have both a bench run and a LMProj per-step csv (`steps.csv` may hold fewer m=4096 steps than the model profiled).

Per-step data (kernel times plus the LMProj value) is in `logs/<quant>_tp<N>_m<m>.log`.

## Findings

1. **Decode attention reaches 90–93% of LMProj in 5 of 6 configs.** The exception is mxfp8 TP=4 at 74%, which is the only config that uses split-KV.

2. **Performance cliff in mxfp8 TP=4 decode at max KV length 3584 → 3585** (8 q heads, 1 KV head, fp8 KV, 72 requests). LMProj stays flat across the boundary, the kernel does not:

   | step | max_seq | fmha decode | ReduceSplitK | LMProj | LMProj/bench |
   |---|---|---|---|---|---|
   | 20 | 3584 | 56.6 us | 2.74 us | 48.41 us | 81.6% |
   | 21 | 3585 | 66.8 us | 2.41 us | 48.41 us | 69.9% |

   One more token makes the decode kernel about 18% slower while ReduceSplitK gets shorter, which points to the split-KV kernel picking fewer splits once `max_seqlen_k` passes 3584 (56 blocks × 64). This is inferred from the data; the kernel source was not checked. Even below the cliff mxfp8 TP=4 only reaches about 81%. The other five decode configs are flat over the same KV range. Repro: `--quant mxfp8 --tp 4 --m 72 --per-step` (see `logs/mxfp8_tp4_m72.log`).

3. **Mixed m=4096 steps reach only 52–77% of LMProj, and get worse with TP and with fp8.** Two reasons:
   - The backend runs a mixed step as two kernel calls (decode, then prefill), while LMProj projects the step as one attention. The decode call alone costs 43–170 us per layer.
   - The prefill fmha itself is about 93% of the in-model kernel time for bf16 and about 83% for mxfp8.

4. **Small kernels LMProj prices near zero.**
   - The fp8 query quant takes 1.5–2.2 us in decode, where LMProj projects 0.16–0.65 us (11–30%); at m=4096 it is at 63–87%.
   - The KV cache write is 1.5–2.2 us in decode and 4.7–18.9 us at m=4096; LMProj does not model it.

5. **Things that were ruled out** (mxfp8 TP=4, m=72, 20 steps; fmha decode was 56.4–56.8 us in every case):
   - **KV cache cold vs hot**: rotating 0 / 0.5 / 2 / 8 / 16 GiB of KV copies made no difference. The other inputs (query, output, block table) are under 0.3% of the bytes.
   - **Idle gaps between calls**: gaps of 0.1 / 1 / 10 ms made no difference to fmha.

6. **In-model kernels (reference only, `--compare-xlsx`).** The bench is within 2–13% of the in-model decode kernels. The profiled run and the TRACE run behind `steps.csv` are different runs, so their request mix is not identical; for example mixed steps have a different number of decode rows. This explains the larger gaps at m=4096. To compare with the model one to one, enable `TRACE=1 TRACE_SYNC=0` in `server_kernels.sh` so the profiled run logs its own per-step requests.

## Files

| file | content |
|---|---|
| `attn_bench.py` | the bench (copy of vllm-xpu `tools/profiler/kernel_bench/attn_bench.py`) |
| `run_all.sh` | six configs × (decode batch, 4096) on one XPU |
| `logs/*.log` | results of the run above, with per-step lines |

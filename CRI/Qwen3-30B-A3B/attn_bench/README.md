# Qwen3-30B-A3B attention kernel bench (single rank, no model)

Date: 2026-12-01 · Hardware: CRI (cri4, `8086:674f`), 1 XPU · vllm-xpu-kernels `0.1.dev753+g3571a75af` (`flash_attn_varlen_func`)

## What it does

`attn_bench.py` replays one decoder layer's attention on **one rank** the way the served model runs it, without loading the model:

| step | op | notes |
|---|---|---|
| 1 | `ops.reshape_and_cache_flash` | write this step's K/V into the paged cache |
| 2 | `ops.scaled_fp8_quant` | mxfp8 only (fp8 KV cache + `VLLM_XPU_SUPPORT_FP8_QUERY=1`): static per-tensor quant of the strided q view of qkv |
| 3 | `xpu_ops.flash_attn_varlen_func` | the attention kernel(s), called the way the selected backend calls them |

Everything below is matched to the served model (kernel_bench `server_kernels.sh`). Each item was checked against vLLM's source or the server log:

- **Backend** (`--backend`, default `flash_attn`): the kernel_bench servers do not pick an attention backend, so XPU defaults to **FLASH_ATTN** (server log: `Using Flash Attention backend.`).
  - FLASH_ATTN makes **one call per step**. A mixed (prefill + decode) step runs with `is_mix_batch=True`: chunk prefill for the prefill rows, plus the paged decode kernel for the decode rows **with a single KV split**.
  - `xpu_attn` replays the XPU_ATTN backend instead. It splits a mixed step into a decode-only call, where the kernel picks split-KV, and a prefill-only call.
  - Decode-only steps are the same in both backends: one call with `max_seqlen_q=1`, and the kernel picks split-KV.
- **Batch order**: decodes first, then by scheduled tokens ascending, like the V2 runner's `sort_batch_req_ids`.
- **Geometry**: Qwen3-30B-A3B has 32 q heads, 4 KV heads, head_dim 128, block size 64. Heads are split per rank at the given TP (TP=4: 8 q heads, 1 KV head).
- **KV layout** (`--kv-layout`, default `LBNHC`): the server logs `Using LBNHC KV cache layout`, i.e. each block is physically `[token, kv_head, 2*128]` with K and V interleaved per head. The backend reads it through `kv_cache.transpose(1, 2).split(128, -1)`. `LBHNC` (the plain contiguous logical shape) only differs with more than one KV head per rank.
- **Block ids** (`--block-alloc`, default `trace`): rebuilt by replaying vLLM's allocator (`block_pool.py`) over every step in the steps csv from server start:
  - the free queue starts ordered by block id (block 0 is the null block);
  - each step tops every request up to `ceil((context + scheduled) / 64)` blocks from the queue head;
  - a finished request's blocks are freed tail-first and **prepended** (LIFO reuse; no prefix caching).

  As a result, each request's prefill blocks are mostly one contiguous run. The first request even gets the readiness-check request's blocks in descending order, and decode blocks interleave across requests. `sequential` / `random` are simpler alternatives.
- **Block table** (`--max-model-len`, default 8192): rows have `cdiv(max_model_len, 64)` = 128 columns, zero padded. This is the V2 runner's persistent buffer, so the row stride is the same.
- **Data**: K/V and q are normally distributed bf16 with both signs (like q_norm/k_norm + RoPE output), stored as fp8 bytes for an fp8 cache. k/v/q scales are 1.
- **Cold KV**: enough per-layer KV copies to total at least `--min-kv-gib` (default 2 GiB) are rotated, so each call reads its KV cold like a new layer.

**Workload**: the real per-step requests (context length, scheduled tokens and request id) of a given `m` (tokens per step), from `steps_kernels.csv`. That file is the TRACE log of the profiled run itself (`TRACE=1` in `server_kernels.sh`), so the steps are exactly the ones the model profiled. By default the bench runs as many steps of that `m` as the model profiled.

**Reference = LMProj, same requests** (`--lmproj-csv-dir`): kernel_bench's `compare_with_projection.py` projects attention for exactly these steps (`lmproj_csv/len<m>.step<k>.csv.{prefill,decode}.csv`, `--requests` from the same steps csv). The bench compares every step with it:
- **decode-only step**: `fmha_decode` + `reduce_splitk` is compared with `attention[...]` in `decode.csv`;
- **mixed step**: all attention kernels are compared with `attention[...]` in `prefill.csv`, because LMProj projects the step's requests as one attention;
- **query quant**: `q_fp8_quant` is compared with `quantize[fp8]` in `prefill.csv`;
- **KV write**: `kv_write` is not modeled by LMProj.

`--compare-xlsx` also prints the in-model kernels from `kernel_vs_projection.xlsx`; this was used to validate the reproduction.

Other options:
- `--per-step`: print each step's decode/prefill count, max KV length, kernel times and LMProj value;
- `--kv-pool-blocks`: per-layer KV pool size;
- `--gap-ms`: device idle time between calls.

## Usage

Everything the bench reads is in this repo, under `../data/<quant>/tp<N>/` (see `../data/README.md`).

```bash
# one config, one XPU, from this directory
ZE_AFFINITY_MASK=0 python attn_bench.py --quant mxfp8 --tp 4 --m 72 \
    --steps-csv ../data/mxfp8/tp4/steps_kernels.csv \
    --lmproj-csv-dir ../data/mxfp8/tp4/lmproj_csv \
    --compare-xlsx ../data/mxfp8/tp4/kernel_vs_projection.xlsx --per-step

# all six configs x (decode batch, 4096) -> logs/
VENV=/path/to/venv bash run_all.sh      # VENV optional: else the python on PATH
```

Needs a Python env with torch-xpu, vllm and vllm_xpu_kernels (the same kernels build as the profiled server), and the oneAPI runtime (in the container, run under `bash -l`). `DEVICE` selects the XPU, `KB` an alternative data tree, `OUT` the log directory. A full sweep takes about 15 minutes on one XPU.

## Results

Run 2026-12-01 09:49 with the current defaults (`--backend flash_attn`, LBNHC, trace block ids). `LMProj/bench` is the share of the LMProj projection that the kernel achieves (100% = runs at the projection; LMProj is a hardware-peak value). `bench/model` checks the reproduction against the in-model kernels. All values are us per layer.

### Decode

| config | m | steps | bench attention | LMProj attention | **LMProj/bench** | bench/model | bench q fp8 quant / LMProj | bench KV write (not modeled) |
|---|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 72 | 310.1 | 279.8 | **90.3%** | 98.2% | – | 1.61 |
| bf16 TP=2 | 62 | 63 | 182.3 | 166.8 | **91.5%** | 97.4% | – | 1.52 |
| bf16 TP=4 | 68 | 58 | 99.8 | 91.5 | **91.7%** | 95.6% | – | 1.52 |
| mxfp8 TP=1 | 72 | 54 | 214.9 | 194.0 | **90.3%** | 98.7% | 2.12 / 0.65 (30%) | 2.11 |
| mxfp8 TP=2 | 74 | 53 | 111.1 | 99.7 | **89.7%** | 93.1% | 1.62 / 0.33 (20%) | 1.97 |
| mxfp8 TP=4 | 72 | 54 | 67.3 | 48.5 | **72.0%** | 90.0% | 1.52 / 0.16 (11%) | 1.83 |

Bench attention = `fmha_decode` + `reduce_splitk`; only mxfp8 TP=4 uses split-KV (64.8 + 2.5 us, model 71.4 + 3.3 us).

### m=4096 (mixed chunked-prefill steps, one FLASH_ATTN call per step)

| config | steps | bench attention (decode rows + prefill rows) | LMProj attention | **LMProj/bench** | bench/model (attention; decode rows, prefill rows) | bench q fp8 quant / LMProj | bench KV write |
|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 43 | 746.1 (172.7 + 573.4) | 537.1 | **72.0%** | 100.7%; 97%, 102% | – | 12.1 |
| bf16 TP=2 | 52 | 419.4 (115.7 + 303.8) | 281.6 | **67.1%** | 98.1%; 88%, 102% | – | 6.8 |
| bf16 TP=4 | 57 | 242.1 (70.5 + 171.6) | 144.8 | **59.8%** | 94.1%; 80%, 102% | – | 4.7 |
| mxfp8 TP=1 | 61 | 553.0 (144.9 + 408.1) | 295.8 | **53.5%** | 100.1%; 95%, 102% | 38.9 / 36.8 (95%) | 14.1 |
| mxfp8 TP=2 | 62 | 304.5 (88.7 + 215.9) | 148.8 | **48.9%** | 98.8%; 91%, 102% | 19.9 / 18.4 (92%) | 8.7 |
| mxfp8 TP=4 | 61 | 176.3 (57.0 + 119.3) | 74.0 | **41.9%** | 95.5%; 85%, 102% | 11.5 / 9.2 (80%) | 5.5 |

The decode rows are the paged decode kernel with a single KV split (finding 1); they are a large part of why the mixed steps are far from LMProj, which projects the step as one attention.

## Findings

1. **The served model uses FLASH_ATTN, and its mixed steps run the decode rows unsplit.** With `is_mix_batch=True` the kernel (`flash_api.cpp`) runs the paged decode part with `num_kv_splits = 1`. For mxfp8 TP=4 at m=4096 this means:

   | decode rows in the step | FLASH_ATTN (model) | XPU_ATTN-style split call (bench) |
   |---|---|---|
   | 1 | 50.7 us, no ReduceSplitK | 4.6 + 3.6 us (ReduceSplitK) |
   | 24 | 59.6 us | 30.8 + 2.8 us |
   | 70 | 87.7 us | 72.5 + 3.6 us |

   One work-group reads a whole 3.5K-token context per request, so even a single decode row costs about 50 us per layer. The prefill rows are identical in both, e.g. 72.6 vs 74.0 us and 109.8 vs 109.2 us. Selecting the XPU_ATTN backend in serving (`--attention-backend XPU_ATTN`) should remove most of this cost during prefill-heavy phases; this was not measured end to end.

2. **Performance cliff in mxfp8 TP=4 decode at max KV length 3584 → 3585** (8 q heads, 1 KV head, fp8 KV, 72 requests). LMProj stays flat across the boundary, the kernel does not:

   | step | max_seq | fmha decode | ReduceSplitK | LMProj | LMProj/bench |
   |---|---|---|---|---|---|
   | 20 | 3584 | 56.6 us | 2.74 us | 48.41 us | 81.6% |
   | 21 | 3585 | 66.8 us | 2.41 us | 48.41 us | 69.9% |

   One more token makes the decode kernel about 18% slower while ReduceSplitK gets shorter. This points to the split heuristic (`paged_decode_tuning::num_splits`) picking fewer splits once `max_seqlen_k` passes 3584 (56 blocks × 64); it is inferred from the data, the kernel source was not stepped through. The other five decode configs do not use split-KV and are flat over the same range. Repro: `--quant mxfp8 --tp 4 --m 72 --per-step`.

3. **What had to be matched to reproduce the model**, in order of impact:
   - **Backend** (finding 1): mixed steps.
   - **KV layout**: fp8 KV, more than one KV head (TP=1/2). The fp8-KV decode kernel is up to 10% slower in the model's LBNHC layout than in a plain contiguous cache. For mxfp8 TP=1 decode over 20 steps, fmha decode went from 207.6 us (LBHNC + random) to 228.4 us (LBNHC + random) and 213.4 us (LBNHC + sequential), against 217.6 us in the model.
   - **Block placement**: about 7% between random and in-order ids; the replayed allocation is within 1–3% of in-order.
   - **Steps**: use the profiled run's own steps (`steps_kernels.csv`). A different run has a different request mix, and mxfp8 TP=4 has the cliff in finding 2.
   - **Small effects**: block table width/stride and the value distribution of the data.

4. **Things that were ruled out** (mxfp8 TP=4, m=72, 20 steps; fmha decode was 56.4–56.8 us in every case):
   - **KV cache cold vs hot**: rotating 0 / 0.5 / 2 / 8 / 16 GiB of KV copies made no difference. The other inputs are under 0.3% of the bytes.
   - **Idle gaps between calls**: gaps of 0.1 / 1 / 10 ms made no difference to fmha.
   - **KV pool size**: a 180K-block pool made no difference.
   - **GPU clock**: fixed at 2500 MHz on this host (`/sys/class/drm/card*/device/tile0/gt0/freq0`, min = max = 2500).

5. **Small kernels LMProj prices near zero.**
   - The fp8 query quant takes 1.5–2.2 us in decode, where LMProj projects 0.16–0.65 us (11–30%).
   - The KV cache write is 1.5–2.2 us in decode and 4.7–18.9 us at m=4096; LMProj does not model it.

6. **Decode attention vs LMProj**: 90–92% in 5 of 6 configs; mxfp8 TP=4 is at 72% (split-KV, finding 2).

7. **Remaining bench vs model gap.** Total attention is within 0–10% of the model, prefill rows within 2%. The bench is still faster on decode: 4–10% at TP=2/4 in decode-only steps, and 3–20% on the decode rows of mixed steps (largest at TP=4). Not yet explained; cache state left by the other kernels of the layer is a candidate, since the bench runs attention in isolation.

## Files

| file | content |
|---|---|
| `attn_bench.py` | the bench (this repo is the maintained copy) |
| `run_all.sh` | six configs × (decode batch, 4096) on one XPU, inputs from `../data` |
| `logs/*.log` | results of the run above, with per-step lines |

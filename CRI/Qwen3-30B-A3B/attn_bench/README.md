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

- **Backend** (`--backend`, default `xpu_attn`). Both backends call the same op, `xpu_ops.flash_attn_varlen_func`; the op picks the kernels from `max_seqlen_q` and `is_mix_batch` (`flash_api.cpp`):
  - `xpu_attn` (XPU_ATTN backend, **the default and the Results below**) splits a mixed step into a decode-only call (`max_seqlen_q=1`: paged decode, the kernel picks split-KV) and a prefill-only call (`is_mix_batch=False`: chunk prefill only).
  - `flash_attn` (FLASH_ATTN backend) makes **one call per step** with `is_mix_batch=True`: chunk prefill over the whole batch (decode rows masked out), plus the paged decode kernel for the decode rows **with a single KV split**. This is what the profiled model ran: the kernel_bench servers do not pick a backend, so XPU defaults to FLASH_ATTN (server log: `Using Flash Attention backend.`).
  - Decode-only steps are the same in both backends.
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
- **KV write**: LMProj has no separate node for it, but adds it (KV bytes / peak BW) **inside** its `attention[...]` node, so the bench attention above (without `kv_write`) is compared with a value that includes it. The term is small (0.01–6 us).

**Per-kernel comparison** (`--lmproj-split`, `lmproj_split.py`): LMProj projects each request of the step separately (`proj_attention_decode_latency_s(context, length)`) and sums them, plus the KV write. `lmproj_split.py` runs `lmproj graph` in-process with the same flags as `compare_with_projection.py` (`cri4`, `--quant`, and `--fp8-attention --kv-cache-quant fp8` for mxfp8), records those terms, and splits the node into:
- decode rows (requests with 1 scheduled token) ↔ `fmha_decode` (+ `reduce_splitk`, which LMProj does not model);
- prefill rows ↔ `fmha_prefill`;
- rest of the node (KV write; Qwen3 has no score bias, and with fp8 KV no mxfp8 qkv quant) ↔ `kv_write`.

The split adds up exactly to the csv's `attention[...]` value (checked on bf16 TP=1, mxfp8 TP=1/4, decode and m=4096). It needs LMProj importable from `--lmproj-src` (default `/mnt/cached_oses/qiming/LMProj`). `python lmproj_split.py --quant mxfp8 --tp 4 --requests 3500:1,0:2048` prints the split of one step.

`--compare-xlsx` also prints the in-model kernels from `kernel_vs_projection.xlsx`; this was used to validate the reproduction.

Other options:
- `--per-step`: print each step's decode/prefill count, max KV length, kernel times and LMProj value (and the LMProj split with `--lmproj-split`);
- `--kv-pool-blocks`: per-layer KV pool size;
- `--gap-ms`: device idle time between calls.

## Usage

Everything the bench reads is in this repo, under `../data/<quant>/tp<N>/` (see `../data/README.md`).

```bash
# one config, one XPU, from this directory
ZE_AFFINITY_MASK=0 python attn_bench.py --quant mxfp8 --tp 4 --m 72 \
    --steps-csv ../data/mxfp8/tp4/steps_kernels.csv \
    --lmproj-csv-dir ../data/mxfp8/tp4/lmproj_csv \
    --compare-xlsx ../data/mxfp8/tp4/kernel_vs_projection.xlsx --lmproj-split --per-step

# all six configs x (decode batch, 4096) -> logs/
VENV=/path/to/venv bash run_all.sh      # VENV optional: else the python on PATH
```

Needs a Python env with torch-xpu, vllm and vllm_xpu_kernels (the same kernels build as the profiled server), and the oneAPI runtime (in the container, run under `bash -l`). `DEVICE` selects the XPU, `KB` an alternative data tree, `OUT` the log directory. A full sweep takes about 15 minutes on one XPU.

## Results

Run 2026-12-02 with the current defaults (`--backend xpu_attn`, LBNHC, trace block ids, `--lmproj-split`); full output in `logs/`. All values are us per layer, averaged over the steps.

**LMProj/bench** is the share of the LMProj projection that the kernel achieves (100% = the kernel runs at the projection; LMProj is a hardware-peak value). Every row compares one kernel with the matching per-request terms of LMProj's `attention[...]` node (see *Per-kernel comparison* above):

| row | bench kernel(s) | LMProj term |
|---|---|---|
| decode rows | `fmha_decode` + `reduce_splitk` | requests with 1 scheduled token (no split-KV / reduce model) |
| prefill rows | `fmha_prefill` (chunk prefill) | requests with > 1 scheduled token |
| KV write | `kv_write` (`reshape_and_cache_flash`) | KV bytes / peak BW, inside the attention node |
| q fp8 quant | `q_fp8_quant` | `quantize[fp8]` node |
| attention | sum of the above, without q quant | `attention[...]` node |

### Decode (decode-only steps; same kernels in both backends)

| config | m | steps | decode rows bench / LMProj | **LMProj/bench** | KV write bench / LMProj | q fp8 quant bench / LMProj | attention **LMProj/bench** |
|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 72 | 307.2 / 279.8 | **91.1%** | 1.62 / 0.08 | – | **90.6%** |
| bf16 TP=2 | 62 | 63 | 182.3 / 166.8 | **91.5%** | 1.53 / 0.05 | – | **90.8%** |
| bf16 TP=4 | 68 | 58 | 99.9 / 91.5 | **91.6%** | 1.54 / 0.03 | – | **90.2%** |
| mxfp8 TP=1 | 72 | 54 | 215.2 / 193.9 | **90.1%** | 2.13 / 0.05 | 2.13 / 0.65 (30%) | **89.2%** |
| mxfp8 TP=2 | 74 | 53 | 110.9 / 99.6 | **89.8%** | 1.97 / 0.03 | 1.62 / 0.33 (20%) | **88.3%** |
| mxfp8 TP=4 | 72 | 54 | 67.3 (64.8 + 2.5) / 48.5 | **72.0%** | 1.85 / 0.01 | 1.53 / 0.16 (11%) | **70.1%** |

Only mxfp8 TP=4 uses split-KV (`fmha_decode` + `reduce_splitk`); without the reduce it is 74.8%. The bench reproduces the model's decode kernels within 1–10% (bench/model 90–99%, `logs/*_m{52,62,68,72,74}.log`).

### m=4096 (mixed chunked-prefill steps, XPU_ATTN: decode call + prefill call)

| config | steps | decode rows bench / LMProj | **LMProj/bench** | prefill rows bench / LMProj | **LMProj/bench** | KV write bench / LMProj | q fp8 quant bench / LMProj | attention bench / LMProj | **LMProj/bench** |
|---|---|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 43 | 168.6 / 132.5 | **78.6%** | 530.1 / 398.5 | **75.2%** | 17.9 / 6.1 | – | 716.5 / 537.1 | **75.0%** |
| bf16 TP=2 | 52 | 109.5 / 80.3 | **73.3%** | 279.0 / 198.3 | **71.1%** | 8.8 / 3.1 | – | 397.3 / 281.6 | **70.9%** |
| bf16 TP=4 | 57 | 62.5 / 44.0 | **70.4%** | 158.1 / 99.2 | **62.8%** | 4.6 / 1.5 | – | 225.2 / 144.8 | **64.3%** |
| mxfp8 TP=1 | 61 | 126.5 / 94.3 | **74.6%** | 328.7 / 198.4 | **60.4%** | 17.4 / 3.1 | 49.1 / 36.8 (75%) | 472.6 / 295.8 | **62.6%** |
| mxfp8 TP=2 | 62 | 70.2 / 47.9 | **68.3%** | 175.2 / 99.3 | **56.7%** | 8.3 / 1.5 | 29.1 / 18.4 (63%) | 253.7 / 148.8 | **58.7%** |
| mxfp8 TP=4 | 61 | 43.0 / 23.6 | **54.8%** | 99.5 / 49.6 | **49.9%** | 5.1 / 0.8 | 10.5 / 9.2 (88%) | 147.6 / 74.0 | **50.1%** |

Decode rows include `reduce_splitk` (0.7–3.0 us).

### The profiled model (FLASH_ATTN) at m=4096

The model ran FLASH_ATTN, so at m=4096 its kernels differ from the XPU_ATTN bench above (decode-only steps are identical). Same steps, us per layer (model values from `kernel_vs_projection.xlsx`):

| config | decode rows model (FLASH_ATTN) → bench (XPU_ATTN) | prefill rows model → bench | decode + prefill model → bench | attention LMProj/model → LMProj/bench |
|---|---|---|---|---|
| bf16 TP=1 | 178.7 → 168.6 | 562.4 → 530.1 | 741.1 → 698.7 (−6%) | 70.6% → 75.0% |
| bf16 TP=2 | 131.0 → 109.5 | 296.7 → 279.0 | 427.7 → 388.5 (−9%) | 65.0% → 70.9% |
| bf16 TP=4 | 88.5 → 62.5 | 168.8 → 158.1 | 257.3 → 220.6 (−14%) | 55.4% → 64.3% |
| mxfp8 TP=1 | 152.6 → 126.5 | 399.9 → 328.7 | 552.5 → 455.2 (−18%) | 52.0% → 62.6% |
| mxfp8 TP=2 | 97.2 → 70.2 | 211.2 → 175.2 | 308.4 → 245.3 (−20%) | 47.1% → 58.7% |
| mxfp8 TP=4 | 67.2 → 43.0 | 117.3 → 99.5 | 184.5 → 142.5 (−23%) | 39.1% → 50.1% |

LMProj/model uses the model's decode + prefill + KV write. The model's 2.2–2.5 us of `other` kernels are left out.

## Findings

1. **LMProj vs bench, kernel by kernel.**
   - **Decode attention** runs at 90–92% of LMProj in 5 of 6 configs. mxfp8 TP=4 is at 72% (split-KV, finding 4).
   - **Prefill attention (chunk prefill) is the largest gap**: 50–75% of LMProj. It gets worse at higher TP (fewer heads per rank) and with fp8 (bf16 75/71/63%, mxfp8 60/57/50% at TP=1/2/4). The earlier explanation that mixed steps are slow mostly because of the unsplit decode rows (finding 2) is only part of it: prefill rows are as far from LMProj as the decode rows.
   - **Decode rows in mixed steps** (XPU_ATTN, split-KV allowed): 55–79% of LMProj. This is lower than in the decode-only steps, because a mixed step has only 1–70 decode rows (fewer work-groups) and a long context.
   - **KV write**: LMProj adds it inside the attention node as bytes / peak BW. That is 0.01–6 us, while the kernel takes 1.5–2.1 us in decode and 4.6–17.9 us at m=4096 (15–35%). Its fixed launch/latency cost is not modeled.
   - **fp8 query quant**: 11–30% of LMProj in decode, where the kernel is about 1.5–2 us at any size. At m=4096 it is 63–88%.

2. **The model's FLASH_ATTN is 6–23% slower than XPU_ATTN on mixed steps** (table above; the gap is larger at higher TP and with fp8). Under FLASH_ATTN, `is_mix_batch=True` makes the kernel (`flash_api.cpp`) run:
   - the decode rows through paged decode with `num_kv_splits = 1`. One work-group reads a whole 3.5K-token context per request, so even one decode row costs about 50 us per layer. mxfp8 TP=4 example:

     | decode rows in the step | FLASH_ATTN (model) | XPU_ATTN (bench) |
     |---|---|---|
     | 1 | 50.7 us, no ReduceSplitK | 4.6 + 3.6 us (ReduceSplitK) |
     | 24 | 59.6 us | 30.8 + 2.8 us |
     | 70 | 87.7 us | 72.5 + 3.6 us |

   - chunk prefill over the **whole** batch, with the decode rows masked out. With only one decode row the prefill kernel takes the same time in both backends (72.6 vs 74.0 us). With many decode rows it costs more: averaged over all steps, `fmha_prefill` is 119.3 us under FLASH_ATTN (bench `--backend flash_attn`, 102% of the model) against 99.5 us under XPU_ATTN for mxfp8 TP=4. This is inferred from the timings, not from the kernel source.

   Serving with `--attention-backend XPU_ATTN` should therefore remove most of this cost during prefill-heavy phases. This was not measured end to end.

3. **LMProj/model vs LMProj/bench.** For the profiled model (FLASH_ATTN), attention reaches only 39–71% of LMProj at m=4096. With XPU_ATTN the same steps reach 50–75%; what remains is mostly the chunk prefill kernel (finding 1).

4. **Performance cliff in mxfp8 TP=4 decode at max KV length 3584 → 3585** (8 q heads, 1 KV head, fp8 KV, 72 requests). LMProj stays flat across the boundary, the kernel does not:

   | step | max_seq | fmha decode | ReduceSplitK | LMProj | LMProj/bench |
   |---|---|---|---|---|---|
   | 20 | 3584 | 56.6 us | 2.74 us | 48.41 us | 81.6% |
   | 21 | 3585 | 66.8 us | 2.41 us | 48.41 us | 69.9% |

   One more token makes the decode kernel about 18% slower while ReduceSplitK gets shorter. This points to the split heuristic (`paged_decode_tuning::num_splits`) picking fewer splits once `max_seqlen_k` passes 3584 (56 blocks × 64); it is inferred from the data, the kernel source was not stepped through. The other five decode configs do not use split-KV and are flat over the same range. Repro: `--quant mxfp8 --tp 4 --m 72 --per-step`.

5. **What had to be matched to reproduce the model**, in order of impact:
   - **Backend** (finding 2): mixed steps. `--backend flash_attn` reproduces the model's m=4096 attention within 0–6% (prefill rows within 2%, decode rows 80–97%).
   - **KV layout**: fp8 KV, more than one KV head (TP=1/2). The fp8-KV decode kernel is up to 10% slower in the model's LBNHC layout than in a plain contiguous cache. For mxfp8 TP=1 decode over 20 steps, fmha decode went from 207.6 us (LBHNC + random) to 228.4 us (LBNHC + random) and 213.4 us (LBNHC + sequential), against 217.6 us in the model.
   - **Block placement**: about 7% between random and in-order ids; the replayed allocation is within 1–3% of in-order.
   - **Steps**: use the profiled run's own steps (`steps_kernels.csv`). A different run has a different request mix, and mxfp8 TP=4 has the cliff in finding 4.
   - **Small effects**: block table width/stride and the value distribution of the data.

6. **Things that were ruled out** (mxfp8 TP=4, m=72, 20 steps; fmha decode was 56.4–56.8 us in every case):
   - **KV cache cold vs hot**: rotating 0 / 0.5 / 2 / 8 / 16 GiB of KV copies made no difference. The other inputs are under 0.3% of the bytes.
   - **Idle gaps between calls**: gaps of 0.1 / 1 / 10 ms made no difference to fmha.
   - **KV pool size**: a 180K-block pool made no difference.
   - **GPU clock**: fixed at 2500 MHz on this host (`/sys/class/drm/card*/device/tile0/gt0/freq0`, min = max = 2500).

7. **Remaining bench vs model gap (decode-only steps).** The bench is 1–10% faster than the model on decode, largest at TP=2/4. Not yet explained; cache state left by the other kernels of the layer is a candidate, since the bench runs attention in isolation.

## Files

| file | content |
|---|---|
| `attn_bench.py` | the bench (this repo is the maintained copy) |
| `lmproj_split.py` | splits LMProj's attention node into decode rows / prefill rows / KV write (`--lmproj-split`) |
| `run_all.sh` | six configs × (decode batch, 4096) on one XPU, inputs from `../data` |
| `logs/*.log` | results of the run above, with per-step lines |

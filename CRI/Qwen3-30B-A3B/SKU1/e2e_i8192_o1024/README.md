# SKU1 Qwen3-30B-A3B MXFP8 TP1, ISL 8192 / OSL 1024 — results & analysis

Date: 2026-12-24. Card: `ZE_AFFINITY_MASK=4` (single card), container image
`pytorch-ipex-spr:baseimage_main_u24.04_3484_1211_update_oneccl_torch`, venv `qiming_3484`.

Code used (everything needed is in `patches/`, see [Reproduce](#reproduce)):
- vllm-xpu: `origin/main` `0828b3a49e` + `patches/vllm-xpu_kernels_profiling_v3.patch`
  (kernel profiling, measure gate, compare_with_projection fixes; was branch
  `qiming/kernels_profiling_v3`).
- vllm_xpu_kernels: installed wheel `0.1.dev817+gcebd01f2f` (native `.so` from main
  `cebd01f2`), with `vllm_xpu_kernels/fused_moe_interface.py` replaced by
  `patches/vllm_xpu_kernels_fused_moe_interface.py` (vllm-xpu-kernels branch
  `qiming/profiling_kernels_v2` working tree incl. uncommitted changes, plus
  `patches/vllm-xpu-kernels_profiling_gate.patch`). Python-only swap; the `.so` was not
  rebuilt.

## Setup

- Server: exactly the command in `common.sh` (graph mode, `--max-num-batched-tokens 10240`,
  `--max-model-len 10240`, fp8 KV, XPU_ATTN, block 64, no prefix caching).
- Client: aiperf, coding corpus, ISL 8192 / OSL 1024 fixed, `--prefill-concurrency 1`,
  requests = 5 x concurrency, 2 warmup requests.
- Modes (server restarted for each): `perf` (graph, numbers below), `step`
  (eager + TRACE), `kernels` (eager + per-kernel profiling, 240 steps).
- step/kernels only capture the measured requests: the client sends the 2 warmup
  requests as a separate aiperf run, then creates `.measure_gate`; server-side TRACE,
  vLLM profiling and kernel-package MoE profiling all stay off until the gate exists.
- Proj: `proj.sh` (`main.py -m qwen3-30b -d cri -g 1 -p '1 -1' -f -e 0.8 -c 0 -i 8192
  -o 1024 -q -b 8192 <B>`). `-b` must equal ISL: main.py always prefills a full `-b`
  chunk, so `-b 10240` over-counts prefill by 25%.

## End-to-end (graph mode) vs proj

| c | ITL avg | TTFT avg / p50 | out tok/s | proj tok/s | meas/proj |
|---|---|---|---|---|---|
| 2 | 6.68 ms | 237 / 205 ms | 288 | 297.35 | 97% |
| 8 | 13.72 ms | 224 / 215 ms | 566 | 476.57 | 119% |
| 32 | 34.36 ms | 301 / 326 ms | 900 | 850.96 | 106% |
| 128 | 85.75 ms | 348 / 362 ms | 1412 | 1498.84 | 94% |

c=128 first run (`data/c128/*_run1_anomalous.csv`) gave 400 tok/s: decode-only throughput dropped
from ~1850 to ~400 tok/s after the first wave. Not reproduced on rerun (stable ~1850);
eager run on the same card was normal. Treated as an environment issue (card likely
shared at the time), not a graph-mode bug. Note: after the rebase the server warns
`Unknown vLLM environment variable: VLLM_XPU_ENABLE_XPU_GRAPH`.

## How proj computes throughput

`proj_quick_mixed_run`: B stationary, evenly staggered requests; per 1024-step cycle,
B mixed steps (one `-b`-token prefill + B-1 decodes) and 1024-B pure decode steps.

```
tok/s = B * o / [ (1024 - B) * t_dec + B * t_mix ]
TPOT  = [ t_dec * (o - B) + t_mix * (B - 1) ] / (o - 1)
```

`t_mix` / `t_dec` are median-context steps with `-e 0.8` and the
AGGRESSIVE_ATTENTION / LOW_LATENCY_ADJUSTMENT tweaks applied.

## Decomposition: decode vs mixed (prefill) steps

| | t_dec meas | t_dec proj | t_mix meas | t_mix proj | mixed share of time | tok/s meas | tok/s proj |
|---|---|---|---|---|---|---|---|
| c=2 | ~6.49 ms | 6.46 ms | ~200 ms | 141 ms | ~6% | 288 | 297 |
| c=128 | ~68.5 ms | 71.0 ms | ~231 ms | 186 ms | ~33% | 1412 | 1499 |

- c=2: t_dec from ITL/TTFT. c=128: t_dec from decode-only windows (1868 tok/s), t_mix
  solved from 10 s server-log windows (prompt + generation throughput); plugging both
  back gives ~1440 tok/s vs 1412 measured.
- Pure decode already matches or beats proj in both configs. The gap to proj is in
  the mixed steps. At c=2 that is ~3% (prefill only ~6% of time). At c=128 every 8192
  prefill stalls 127 decoders for one step: 128 mixed steps x +45 ms = +5.7 s per cycle,
  which is the whole 6% gap.

## c=128: mixed step (eager kernels, m=8272, 205 ms) vs main.py proj

From the first kernels run (`data/c128/kernel_vs_projection_ramp_m81.xlsx`, ramp phase).

| part | measured | proj | delta |
|---|---|---|---|
| MoE total (gate_up 35.2, gemm2 21.9, gather 11.3, remap 7.7, quant 1.8, gate 3.2, topk 0.6) | 81.7 ms | 44.5 ms | +37 ms |
| - permute/unpermute (gather + remap) | 19.0 ms | ~6.8 ms | +12 ms |
| - fused gate_up (733 vs 464 us/layer) | 35.2 ms | 22.3 ms | +13 ms |
| - gemm2 | 21.9 ms | 16.3 ms | +5.6 ms |
| attention (prefill FMHA 56.2 + 127 decodes 27.4) | 83.6 ms | 78.3 ms | +5 ms |
| o_proj | 13.7 ms | 7.3 ms | +6.4 ms |
| qkv_proj | 10.3 ms | 9.3 ms | +1 ms |

Decode-only at c=128 (68.5 ms graph) is already below main.py proj (71 ms); see the
decode table below for the per-kernel view.

## Decode per-kernel efficiency across concurrency (eager kernels)

us per step, (measured / LMProj roofline). c=128 m=128 is a second kernels run with
`KERNEL_PROFILE_SKIP_STEPS=400` (skips the ramp: with `--prefill-concurrency 1` each new
request costs 1 mixed + ~2 decode steps, so 240 steps after the gate only reach m=81);
all 240 profiled steps are m=128 decode, activated experts 98.2 per layer.

| kernel | c=2 | c=32 | c=128 ramp (m=81) | c=128 (m=128) |
|---|---|---|---|---|
| attn | 1008 (1.88) | 9718 (1.13) | 27370 (1.26) | 46132 (1.31) |
| attn per request | 504 | 304 | 338 | 360 |
| MoE gemm1 | 1807 (1.27) | 8237 (1.13) | 10185 (0.78*) | 11711 (1.15) |
| MoE gemm2 | 931 (1.30) | 4127 (1.13) | 5116 (0.77*) | 5899 (1.14) |
| qkv_proj | 473 (1.39) | 470 (1.34) | 507 (1.38) | 534 (1.39) |
| o_proj | 459 (1.69) | 467 (1.69) | 565 (2.00) | 640 (2.21) |
| compute_logits | 420 (1.03) | 460 (1.11) | 501 (1.18) | 528 (1.22) |
| small kernels (remap, moe quant_act, input_ln, gather, topk, qk_norm_rope, gate, post_ln, w13 quant) | 1136 (18%) | 1297 (5.2%) | 1659 (3.6%) | 1938 (2.9%) |
| step total | 6326 | 25038 | 46382 | 67958 (roofline 52418, 1.29) |

\* no measured activated-expert count at m=81 (it is only printed at num_rows == CONC), so
the projection used a higher default; the m=128 run fixes it (1.15 / 1.14).

- Bandwidth-bound GEMMs (qkv, o_proj, logits, gate) are equally (in)efficient at every
  concurrency. o_proj gets worse with m (1.69 -> 2.21).
- MoE grouped GEMMs: ~1.13-1.15 from c=8 up; c=2 is ~1.3 (per activated expert ~8% slower).
- Attention: c=2 is the outlier (504 us per request vs 304-360); at c=128 m=128 it is
  68% of the decode step and 1.31x roofline (contexts ~8.2-9.2k).
- Small fixed-cost kernels: ~1.1-1.9 ms/step regardless of c; 18% of the step at c=2.

## c=2: decode step (eager kernels, 6.33 ms; LMProj roofline 3.73 ms)

| part | measured | roofline / proj | saving |
|---|---|---|---|
| small fixed-cost kernels (remap 0.27, moe quant_act 0.17, input_ln 0.12, gather 0.11, topk 0.11, qk_norm_rope 0.11, gate 0.11, post_ln 0.10) | ~1.1 ms (17%) | ~0.05 ms | ~0.7-0.9 ms |
| decode attention (2 req, ~8.2k ctx) | 1.01 ms | 0.56 ms | ~0.45 ms |
| MoE gemm1 + gemm2 | 2.74 ms | 2.30 ms (main.py) | ~0.45 ms |
| qkv_proj + o_proj | 0.93 ms | 0.61 ms | ~0.3 ms |
| prefill once per request (200 -> 141 ms) | | | ~+1.7% tok/s |

## Optimization plan

c=128 (target: mixed step 231 -> ~180 ms => ~1550 tok/s, above proj):
1. Prefill MoE permute/unpermute (~12 ms): extend the `GATE_UP_ROWS` path (fused gate_up
   reads routed rows from the caller's hidden states; today MXFP4 only) to MXFP8 to
   drop remap's permuted copy; fuse gather into the gemm2 epilogue.
2. Fused gate_up (~13 ms) and gemm2 (~5 ms) tile/scheduler tuning for prefill shapes.
3. o_proj GEMM shape tuning (~6 ms; K=4096, N=2048, slower than qkv_proj).
4. Prefill FP8 FMHA (~5-13 ms).
5. Decode attention at m=128 (46.1 ms eager = 68% of the decode step, 1.31x the LMProj
   roofline of 35.1 ms): reaching roofline saves ~11 ms on each of the 896 decode steps
   per cycle (~10 s of ~91 s, ~+12% tok/s), more than items 1-4 together. Measured after
   the first version of this plan, which wrongly assumed decode attention was already at
   the bandwidth limit.
6. Scheduling experiment (no kernel change): smaller `--max-num-batched-tokens`
   (2048-4096) to overlap compute-bound prefill chunks with bandwidth-bound decodes.
   Needs measurement; no longer comparable to `-b 8192` proj.

c=2 (target: decode 6.33 -> ~4.6 ms => ~+30% tok/s; fusion alone ~+10-13%):
1. Fuse the small decode kernels: router (gate GEMM + topk_softmax + remap) in one
   kernel; gemm2 activation quant into the gemm1 epilogue (decode uses cutlass grouped
   GEMM + separate act/quant because fused gate_up needs >= 1024 rows per MoE call,
   `GATE_UP_MIN_ROWS`); gather into gemm2; norm + residual fusion.
2. Decode attention split-KV: batch 2 x 4 KV heads = 8 work items, not enough to fill
   the card.
3. Small-M MoE grouped GEMM and qkv/o GEMM bandwidth efficiency.

Suggested next step: a kernel-bench case for a single c=128 mixed step (m ~8.3k) in
graph mode as the baseline for the prefill MoE work.

## Known tool issues (not fixed)

- `compare_with_projection.py`: in mixed steps the decode attention kernel shows up as
  a mangled `KernelFunctor...` name (no `DecodeProblemShape`), so it is counted as
  not-modeled (27 ms at c=128).
- c=2: the two m=8192 prefills were profiled but are missing from
  `kernel_vs_projection.xlsx`; m=1 decode steps are never profiled (`> 1` token rule).

## Reproduce

1. vllm-xpu: `git checkout 0828b3a49e && git apply patches/vllm-xpu_kernels_profiling_v3.patch`
   (editable install, Python only, no rebuild).
2. vllm_xpu_kernels: copy `patches/vllm_xpu_kernels_fused_moe_interface.py` over
   `<venv>/lib/python3.12/site-packages/vllm_xpu_kernels/fused_moe_interface.py` (inside the
   container; the site-packages tree is root-owned), delete its `__pycache__` entry.
   For a newer kernels checkout, apply only `patches/vllm-xpu-kernels_profiling_gate.patch`.
3. Check the card is idle (`sudo fuser -v /dev/dri/renderD*`; card 4 = `renderD132`, PCI
   `bc:00.0`, or `../tools/gemm_probe.py`).
4. Run, from the host:
   ```bash
   docker exec -d qiming bash -lc "DEVICE=4 VLLM_XPU=/path/to/vllm-xpu \
     nohup bash $PWD/scripts/launch.sh"
   # subsets: CONCS="128" MODES="perf" SKIP_ANALYSIS=1 ...
   ```
   `launch.sh` sets the proxies / venv, runs `proj.sh` then `run.sh`. Raw logs go to
   `scripts/results/` (git-ignored; ~0.6 GB per kernels log).

Scripts (`scripts/`):
- `common.sh`: model, server args/env (= question.txt command), CONC/REQ, output dir, gate file.
- `server.sh`: `MODE=perf` (graph), `step` (eager + TRACE), `kernels` (eager + per-kernel
  profiling, `KERNEL_PROFILE_MAX_STEPS` default 240, `KERNEL_PROFILE_SKIP_STEPS` default 0).
- `client_aiperf.sh`: the aiperf command; for step/kernels the 2 warmup requests run as a
  separate aiperf call, then `.measure_gate` is created.
- `run.sh`: loop over `CONCS` x `MODES`, restart the server for each, then `analysis.sh`.
- `analysis.sh`: needs `VLLM_XPU` (patched checkout) for `tools/profiler/*.py`.
- `proj.sh`: main.py projection, one batch size per call, `-b 8192`.

Commands as used:
```bash
# server (perf mode); step/kernels add --enforce-eager + profiling env (server.sh)
VLLM_PLUGINS="" VLLM_USE_V2_MODEL_RUNNER=1 VLLM_XPU_SUPPORT_FP8_QUERY=1 \
VLLM_USE_BREAKABLE_CUDAGRAPH=1 VLLM_XPU_ENABLE_XPU_GRAPH=1 VLLM_XPU_USE_CUSTOM_MODEL=1 \
python3 -m vllm.entrypoints.openai.api_server --model $model \
  --host 0.0.0.0 --port 8231 --trust-remote-code \
  --gpu-memory-utilization 0.85 --max-model-len 10240 \
  --max-num-batched-tokens 10240 --max-num-seqs 128 \
  --attention-backend XPU_ATTN --kv-cache-dtype fp8 \
  --block-size 64 --no-enable-prefix-caching --no-enable-log-requests

# client, c in 2 8 32 128, n = 5c
aiperf profile --model $model --tokenizer $model --tokenizer-trust-remote-code \
  --url http://127.0.0.1:8231 --endpoint-type completions --streaming --use-server-token-count \
  --prompt-corpus coding --isl 8192 --isl-stddev 0 --osl 1024 --osl-stddev 0 \
  --extra-inputs 'ignore_eos:true' 'min_tokens:1024' 'temperature:0' \
  --concurrency $c --prefill-concurrency 1 --request-count $n \
  --warmup-request-count 2 --warmup-concurrency $c --warmup-prefill-concurrency 1 \
  --random-seed 42 --no-gpu-telemetry --ui none --output-artifact-dir <dir>

# proj, B in 2 8 32 128
cd LMProj/reference/projection/llama3
AGGRESSIVE_ATTENTION=1 LOW_LATENCY_ADJUSTMENT=1 python3 -B main.py -m qwen3-30b -d cri -g 1 \
  -p '1 -1' -f -e 0.8 -c 0 -i 8192 -o 1024 -q -b 8192 $B
```

## Files

`data/` (small extracts only; raw server logs are not kept):
- `c<N>/aiperf_perf.csv`: graph-mode aiperf summary (`profile_export_aiperf.csv`).
- `c<N>/server_timeline_{perf,step}.csv`: vLLM 10 s stats (prompt / generation tok/s,
  running, KV usage) from the perf and step server logs.
- `c<N>/steps.csv.gz`: eager per-step trace (step mode).
- `c<N>/kernel_vs_projection.xlsx`: per-kernel times vs LMProj (kernels mode). For c128 this
  is the m=128 decode run (`KERNEL_PROFILE_SKIP_STEPS=400`); the first run (ramp, decode up
  to m=81, mixed steps m~8.2k) is `c128/kernel_vs_projection_ramp_m81.xlsx`.
- `c<N>/avg_activated_experts.log`: measured activated experts per MoE layer (c128: 98.2;
  ramp run: none, see `*_ramp_m81.log`).
- `c128/aiperf_perf_run1_anomalous.csv`, `c128/server_timeline_perf_run1_anomalous.csv`:
  the first c=128 run (400 tok/s, decode drop after the first wave).
- `proj_c<N>.log`: proj output with `-b 8192`.

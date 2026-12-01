# Qwen3-30B-A3B MoE grouped-GEMM bench (single rank, no model)

Date: 2026-12-01 · Hardware: CRI (cri4, `8086:674f`), 1 XPU · vllm-xpu-kernels `0.1.dev753+g3571a75af` (`XpuFusedMoe`) · `VLLM_XPU_FUSED_MOE_USE_GATE_UP=0` like the kernel_bench servers

## What it does

`moe_bench.py` runs the routed-experts part of one MoE layer on **one rank** through `vllm_xpu_kernels.fused_moe_interface.XpuFusedMoe.apply`, the same entry vLLM uses. The kernel sequence and arguments therefore match the served model (scheduler, `num_tokens`, B prepack, e8m0 scale layout):

`remap_hidden_states` → **grouped GEMM 1** (w13, gate_up) → act (+ mx quant) → **grouped GEMM 2** (w2, down) → `moe_gather`

- **Geometry**: Qwen3-30B-A3B has hidden 2048, moe_intermediate 768, 128 experts, top-8. Each rank holds every expert with N split by TP: gate_up N = 1536 / 768 / 384 and down K = 768 / 384 / 192 at TP 1 / 2 / 4.
- **Weights**: random values in the layout vLLM loads (bf16, or fp8 plus e8m0 block scales for mxfp8). `XpuFusedMoe` rewrites and prepacks them like at model load. Enough per-layer copies (at least 2 GiB in total) are rotated so the weights are read cold, as every layer has its own weights in the model.
- **Routing (rows per expert) is the main input**; `topk_ids` are built so the per-expert row counts match exactly. `--dist-file` takes one line of 128 counts per MoE call; the bench runs the first 48 lines (one step of 48 layers). `run_all.sh` picks the source in this order:
  1. **Real routing of the profiled run** (default when present): `../data/<quant>/tp<N>/rows_per_expert/rows_per_expert_m<m>.txt` for the decode batch and for 4096. It is captured by `server_kernels.sh` with `VLLM_XPU_FUSED_MOE_DUMP_ROWS_PER_EXPERT=1` (startup dummy runs dropped).

     | | active experts | top-1 / top-8 share | hottest expert hit by | Gini |
     |---|---|---|---|---|
     | decode bf16 (m=52/62/68) | 57.7 / 77.0 / 72.1 | 8.5–9.8% / 45–52% | 68–79% of tokens | 0.75–0.82 |
     | decode mxfp8 (m=72/74/72) | 63.0 / 59.5 / 59.2 | 10.2–10.4% / 57% | 82–83% of tokens | 0.83–0.84 |
     | m=4096 (all configs) | 101–106 | 11.2–11.5% / 57–59% | 90–92% of tokens | 0.81–0.82 |
  2. **Fallback for 4096**: the older captures in `../token_distribution/*_rows_per_expert.txt` (a different run: 82–89 active experts, top-8 66–70%, Gini 0.86–0.87).
  3. **Fallback for decode**: synthetic skewed routing. Experts get a Zipf popularity (rank^-α, shuffled per layer) and each token picks 8 distinct experts; α is fitted so the mean active-expert count matches `avg_activated_experts.log`. It is more concentrated than the real decode routing (top-8 60–70%, the hottest expert takes every token).
- **Timing**: torch.profiler device time per call, split into `remap` / `gemm1` / `act` / `gemm2` / `gather` (grouped GEMMs alternate gemm1 and gemm2 in launch order).
- **Reference = LMProj** (`--lmproj-csv-dir`, `len<m>.csv.<phase>.csv`, fused_moe children):

  | bench part | LMProj node |
  |---|---|
  | gemm1 | `grouped_gemm(up)` |
  | gemm2 | `grouped_gemm(down)` |
  | remap | `permute` |
  | act | `silu+mul` (+ `quantize[...]`) |
  | gather | `reduce` |

  Decode csvs are generated with `--active-experts` set to the measured count. Prefill csvs assume balanced routing over all 128 experts.

  `--compare-xlsx` also prints the in-model kernels from `kernel_vs_projection.xlsx` as a reproduction check.

## Usage

Everything the bench reads is in this repo, under `../data/<quant>/tp<N>/` (see `../data/README.md`).

```bash
# decode, real routing of the profiled run (one XPU, from this directory)
ZE_AFFINITY_MASK=0 python moe_bench.py --quant mxfp8 --tp 4 \
    --dist-file ../data/mxfp8/tp4/rows_per_expert/rows_per_expert_m72.txt \
    --lmproj-csv-dir ../data/mxfp8/tp4/lmproj_csv \
    --compare-xlsx ../data/mxfp8/tp4/kernel_vs_projection.xlsx --per-dist

# decode, synthetic routing fitted to a mean active-expert count
ZE_AFFINITY_MASK=0 python moe_bench.py --quant mxfp8 --tp 4 --m 72 --active-experts 59.2 \
    --lmproj-csv-dir ../data/mxfp8/tp4/lmproj_csv

# all six configs x (decode, 4096) -> logs/
VENV=/path/to/venv bash run_all.sh      # VENV optional: else the python on PATH
```

Needs a Python env with torch-xpu and vllm_xpu_kernels (the same kernels build as the profiled server), and the oneAPI runtime (in the container, run under `bash -l`). `DEVICE` selects the XPU, `KB` an alternative data tree, `TD` the fallback routing directory, `OUT` the log directory. A full sweep takes about 10 minutes on one XPU.

Other options:
- `--alpha`: set the Zipf exponent directly instead of fitting it;
- `--num-dists`: number of routing samples;
- `--gate-up`: allow the fused gate/up kernel;
- `--min-weight-gib`: total size of the rotated weight copies.

## Results (us per layer per rank)

Run 2026-12-01 09:49 with the real routing of the profiled run (`../data/<quant>/tp<N>/rows_per_expert/`, 48 MoE calls each).

`LMProj/bench` is the share of the LMProj projection that the bench achieves (100% = runs at the projection; LMProj is a hardware-peak value). `bench/model` checks the reproduction against the in-model kernels.

### Decode

| config | m | active | gemm1: bench / LMProj | gemm2: bench / LMProj | MoE total: bench / LMProj | bench/model (gemm1, gemm2, total) |
|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 58.9 | 281.2 / 268.5 (**95%**) | 140.0 / 134.9 (**96%**) | 433.8 / 407.3 (**94%**) | 102%, 102%, 102% |
| bf16 TP=2 | 62 | 71.1 | 176.1 / 178.8 (**102%**) | 86.3 / 90.2 (**105%**) | 275.0 / 272.8 (**99%**) | 91%, 92%, 92% |
| bf16 TP=4 | 68 | 74.2 | 96.3 / 84.6 (**88%**) | 46.9 / 43.1 (**92%**) | 156.0 / 131.4 (**84%**) | 100%, 102%, 100% |
| mxfp8 TP=1 | 72 | 69.2 | 173.2 / 151.5 (**87%**) | 87.6 / 76.8 (**88%**) | 280.5 / 233.8 (**83%**) | 108%, 109%, 107% |
| mxfp8 TP=2 | 74 | 68.3 | 90.5 / 72.7 (**80%**) | 45.5 / 37.6 (**83%**) | 155.0 / 114.5 (**74%**) | 106%, 111%, 106% |
| mxfp8 TP=4 | 72 | 66.2 | 49.4 / 36.2 (**73%**) | 24.2 / 19.4 (**80%**) | 90.2 / 59.0 (**65%**) | 106%, 109%, 104% |

### m=4096 (prefill)

| config | active / Gini | gemm1: bench / LMProj | gemm2: bench / LMProj | remap | gather | MoE total: bench / LMProj | bench/model (gemm1, gemm2, total) |
|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 102.5 / 0.79 | 993.0 / 790.2 (**80%**) | 482.2 / 428.6 (**89%**) | 162.3 / 98.0 (60%) | 129.3 / 98.0 (76%) | 1871.2 / 1525.0 (**82%**) | 99%, 100%, 98% |
| bf16 TP=2 | 102.2 / 0.79 | 497.3 / 444.1 (**89%**) | 295.6 / 263.3 (**89%**) | 162.7 / 98.0 (60%) | 129.2 / 98.0 (76%) | 1134.1 / 958.4 (**85%**) | 100%, 99%, 98% |
| bf16 TP=4 | 103.4 / 0.79 | 328.1 / 271.0 (**83%**) | 214.6 / 180.6 (**84%**) | 162.8 / 98.0 (60%) | 129.4 / 98.0 (76%) | 859.7 / 675.2 (**79%**) | 99%, 100%, 98% |
| mxfp8 TP=1 | 103.7 / 0.79 | 567.0 / 434.5 (**77%**) | 305.4 / 278.3 (**91%**) | 77.2 / 50.5 (65%) | 129.3 / 98.0 (76%) | 1237.3 / 1027.1 (**83%**) | 98%, 100%, 97% |
| mxfp8 TP=2 | 104.0 / 0.79 | 287.9 / 242.5 (**84%**) | 219.8 / 193.0 (**88%**) | 77.3 / 50.5 (65%) | 129.5 / 98.0 (76%) | 803.5 / 667.0 (**83%**) | 99%, 100%, 96% |
| mxfp8 TP=4 | 103.8 / 0.79 | 189.7 / 146.5 (**77%**) | 167.4 / 150.4 (**90%**) | 77.1 / 50.5 (65%) | 131.3 / 98.0 (75%) | 614.1 / 486.9 (**79%**) | 98%, 100%, 96% |

Per-sample data is in `logs/<quant>_tp<N>_m<m>.log`.

## Findings

1. **The bench reproduces the in-model MoE GEMMs.**
   - Prefill: both grouped GEMMs within 0–2% of the in-model kernels.
   - Decode: bf16 TP=1/4 within 2%; bf16 TP=2 is 8% faster than the model, mxfp8 is 6–11% slower. The bench replays 48 routing samples of the profiled run, not exactly the in-model calls, so a few percent of spread is expected in decode.
   - The one sizeable non-GEMM gap is mxfp8 prefill remap: 77 us in the bench vs 105–109 us in the model.

2. **Decode GEMMs fall off with TP and with mxfp8:**

   | | gemm1 TP=1 → 2 → 4 | gemm2 TP=1 → 2 → 4 |
   |---|---|---|
   | bf16 | 95% → 102% → 88% | 96% → 105% → 92% |
   | mxfp8 | 87% → 80% → 73% | 88% → 83% → 80% |

   The per-rank N of gate_up shrinks from 1536 to 384 while each active expert only gets a handful of rows (decode m = 52–74 × top-8 over 59–74 experts). Fixed costs and tail effects then grow relative to the weight read; mxfp8 halves the bytes per expert, so it suffers more. **mxfp8 TP=4 gemm1 at 73% is the weakest decode GEMM.**

3. **Prefill gate_up is the weakest prefill GEMM.** gemm1 reaches 77–89% (mxfp8 TP=1/4: 77%, bf16 TP=1: 80%), gemm2 84–91%. LMProj's prefill projection assumes balanced routing over 128 experts; the real routing has about 103 active experts, Gini 0.79, and the top 8 experts hold 57–59% of the rows.

4. **The non-GEMM MoE kernels are far from LMProj.**
   - In decode, remap (6–11 us, 9–24% of LMProj) and gather (2.6–4.4 us, 29–66%) are fixed-cost kernels that LMProj prices at about 1–2 us.
   - In prefill they cost 77–163 us (remap) and about 130 us (gather) per layer, at 60–76% of LMProj, while act/quant is at or above the projection (85–112%).
   - In the decode totals these small kernels pull the MoE total below the GEMMs, e.g. mxfp8 TP=4 total 65% vs gemm2 80%.

5. **The routing skew matters for the GEMM time itself.** At the same m, gemm1 varies widely between routing samples:
   - mxfp8 TP=4 decode: 39.2–64.7 us for 53–89 active experts;
   - bf16 TP=1 decode: 210.8–410.8 us for 44–87 active experts.

   Benchmarking with uniform routing (or only the mean active count) would therefore misplace the decode GEMMs.

## Files

| file | content |
|---|---|
| `moe_bench.py` | the bench (this repo is the maintained copy) |
| `run_all.sh` | six configs × (decode batch, 4096) on one XPU, inputs from `../data` |
| `logs/*.log` | results of the run above, with per-sample lines |

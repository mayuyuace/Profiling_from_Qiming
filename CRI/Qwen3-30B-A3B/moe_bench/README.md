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
- **Reference = LMProj**: the bench compares **grouped GEMM 1 and 2 with LMProj, kernel by kernel**: gemm1 ↔ `grouped_gemm(up)` and gemm2 ↔ `grouped_gemm(down)` (fused_moe children). Two LMProj values are printed:
  - **csv** (`--lmproj-csv-dir`, `len<m>.csv.<phase>.csv`, from kernel_bench's `compare_with_projection.py`). These use **LMProj's own routing**, not the bench's:
    - decode: `--active-experts` = the run's mean active count from `avg_activated_experts.log`, rounded (58 / 77 / 72 / 63 / 60 / 59), with rows spread evenly over them;
    - prefill: simulated random routing over all 128 experts.
  - **same routing** (`--lmproj-routing`, `lmproj_moe_split.py`). LMProj's `proj_fused_moe_latency_s` takes per-expert row counts (`activation=`), but its projector never passes them. `lmproj_moe_split.py` runs `lmproj graph` in-process with the csv's flags, records the projector's arguments for this m, and re-calls the function with each bench sample's rows per expert. Without a routing it reproduces the csv values exactly (all 12 configs).

  Which LMProj value is used:
  - **Decode: the same-routing value.** The decode GEMMs are bound by weight reads, so the number of active experts matters. The bench's 48 samples have 58.9 / 71.1 / 74.2 / 69.2 / 68.3 / 66.2 active experts; the csv assumes 58 / 77 / 72 / 63 / 60 / 59, which is 6–9 fewer for mxfp8.
  - **Prefill: the csv value.** LMProj prices each expert as its own GEMM and adds them. With the real, skewed routing (about 103 active experts, Gini 0.79), hot experts are compute-bound and cold ones memory-bound. The sum then exceeds the kernel time in several configs (LMProj/bench 102–115%), so it is not a peak reference.

  The non-GEMM parts (remap / act / gather) are still printed against the csv but are not discussed here.

  `--compare-xlsx` also prints the in-model kernels from `kernel_vs_projection.xlsx` as a reproduction check.

## Usage

Everything the bench reads is in this repo, under `../data/<quant>/tp<N>/` (see `../data/README.md`).

```bash
# decode, real routing of the profiled run (one XPU, from this directory)
ZE_AFFINITY_MASK=0 python moe_bench.py --quant mxfp8 --tp 4 \
    --dist-file ../data/mxfp8/tp4/rows_per_expert/rows_per_expert_m72.txt \
    --lmproj-csv-dir ../data/mxfp8/tp4/lmproj_csv \
    --compare-xlsx ../data/mxfp8/tp4/kernel_vs_projection.xlsx --lmproj-routing --per-dist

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
- `--min-weight-gib`: total size of the rotated weight copies;
- `--lmproj-routing` / `--lmproj-src`: LMProj grouped GEMM projection for the bench's routing (needs LMProj importable, default `/mnt/cached_oses/qiming/LMProj`).

## Results (us per layer per rank)

Run 2026-12-02 with the real routing of the profiled run (`../data/<quant>/tp<N>/rows_per_expert/`, 48 MoE calls each) and `--lmproj-routing`; full output in `logs/`.

`LMProj/bench` is the share of the LMProj projection that the kernel achieves (100% = runs at the projection; LMProj is a hardware-peak value). `bench/model` checks the reproduction against the in-model kernels.

### Decode (LMProj with the bench's routing)

| config | m | active | gemm1 bench / LMProj | **gemm1 LMProj/bench** | gemm2 bench / LMProj | **gemm2 LMProj/bench** | csv LMProj/bench (gemm1, gemm2) | bench/model (gemm1, gemm2) |
|---|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 58.9 | 280.8 / 272.7 | **97.1%** | 140.1 / 137.0 | **97.8%** | 95.6%, 96.3% | 102%, 102% |
| bf16 TP=2 | 62 | 71.1 | 175.9 / 165.2 | **93.9%** | 86.3 / 83.4 | **96.6%** | 101.7%, 104.5% | 91%, 92% |
| bf16 TP=4 | 68 | 74.2 | 96.3 / 87.2 | **90.5%** | 46.9 / 44.4 | **94.6%** | 87.9%, 91.9% | 100%, 102% |
| mxfp8 TP=1 | 72 | 69.2 | 172.6 / 166.2 | **96.3%** | 87.5 / 84.2 | **96.2%** | 87.8%, 87.8% | 108%, 109% |
| mxfp8 TP=2 | 74 | 68.3 | 90.5 / 82.5 | **91.2%** | 45.4 / 42.6 | **93.7%** | 80.3%, 82.9% | 106%, 111% |
| mxfp8 TP=4 | 72 | 66.2 | 49.4 / 40.5 | **82.0%** | 24.2 / 21.6 | **89.1%** | 73.3%, 80.3% | 106%, 109% |

### m=4096 (prefill; LMProj csv, balanced routing)

| config | active / Gini | gemm1 bench / LMProj | **gemm1 LMProj/bench** | gemm2 bench / LMProj | **gemm2 LMProj/bench** | bench/model (gemm1, gemm2) |
|---|---|---|---|---|---|---|
| bf16 TP=1 | 102.5 / 0.79 | 994.7 / 790.2 | **79.4%** | 483.5 / 428.6 | **88.7%** | 99%, 100% |
| bf16 TP=2 | 102.2 / 0.79 | 498.2 / 444.1 | **89.1%** | 295.7 / 263.3 | **89.0%** | 100%, 99% |
| bf16 TP=4 | 103.4 / 0.79 | 328.6 / 271.0 | **82.5%** | 214.7 / 180.6 | **84.1%** | 99%, 100% |
| mxfp8 TP=1 | 103.7 / 0.79 | 569.4 / 434.5 | **76.3%** | 305.8 / 278.3 | **91.0%** | 98%, 100% |
| mxfp8 TP=2 | 104.0 / 0.79 | 288.0 / 242.5 | **84.2%** | 219.8 / 193.0 | **87.8%** | 100%, 100% |
| mxfp8 TP=4 | 103.8 / 0.79 | 190.0 / 146.5 | **77.1%** | 167.4 / 150.4 | **89.9%** | 99%, 101% |

The csv assumes all 128 experts evenly loaded; the real routing has about 103 active experts and the top 8 hold 57–59% of the rows. With the real routing, LMProj/bench would be 105.1 / 107.4%, 114.6 / 91.2%, 102.2 / 77.6%, 95.4 / 92.9%, 103.2 / 81.4% and 91.4 / 85.6% (gemm1 / gemm2, same order). Several are above 100%, so they are not used (see *Reference* above).

Per-sample data is in `logs/<quant>_tp<N>_m<m>.log`.

## Findings

The models and numbers below are fitted from the per-sample lines in `logs/`; the kernel source was not examined.

1. **The bench reproduces the in-model MoE GEMMs.**
   - Prefill: both grouped GEMMs within 0–2% of the in-model kernels.
   - Decode: bf16 TP=1/4 within 2%; bf16 TP=2 is 8% faster than the model, mxfp8 is 6–11% slower. The bench replays 48 routing samples of the profiled run, not exactly the in-model calls, so a few percent of spread is expected in decode.

2. **Decode: the gap to LMProj is a fixed cost per call; the weight reads already run at the projected bandwidth.** All 288 decode samples (6 configs × 48) fit a simple model:

   | | model | max error |
   |---|---|---|
   | gemm1 | 10.3 us + active experts × weight bytes per expert / **1.369 TB/s** | 9.3% |
   | gemm2 | 4.7 us + active experts × weight bytes per expert / **1.367 TB/s** | 3.6% |

   - The fitted bandwidth equals the bandwidth LMProj uses for cri4 (about 1370 GB/s).
   - What remains is a fixed cost per call that does not depend on the active count or the expert size: about 10 us for gemm1 and 4.7 us for gemm2. LMProj does not model it (`kernel_overhead_us` is 0 in the cri4 preset).
   - The less weight each expert has, the larger the fixed cost's share, which is why LMProj/bench drops with TP and with mxfp8:

     | config | gemm1 | fixed share | gemm2 | fixed share | gemm1 / gemm2 LMProj/bench |
     |---|---|---|---|---|---|
     | bf16 TP=1 | 280.8 us | 4% | 140.1 us | 3% | 97% / 98% |
     | bf16 TP=2 | 175.9 us | 6% | 86.2 us | 5% | 94% / 97% |
     | bf16 TP=4 | 96.3 us | 11% | 46.9 us | 10% | 91% / 95% |
     | mxfp8 TP=1 | 172.6 us | 6% | 87.5 us | 5% | 96% / 96% |
     | mxfp8 TP=2 | 90.5 us | 11% | 45.4 us | 10% | 91% / 94% |
     | mxfp8 TP=4 | 49.4 us | **21%** | 24.2 us | **19%** | **82%** / 89% |

   - Within a config, samples with more active experts reach a slightly higher share (mxfp8 TP=4: 81.1% for the 16 samples with the fewest active experts, about 57; 82.8% for the 16 with the most, about 75). This is consistent with the fixed cost being spread over more weight reads.
   - The fixed cost of gemm1 (about 10 us) is twice that of gemm2. Its cause (scheduling, launch, prologue/tail) is not known. Bringing it down is the main lever for decode, and it matters most at TP=4 and with mxfp8.

3. **Prefill: gate_up (gemm1) is below LMProj even when the routing matches LMProj's assumption.**
   - Per sample, the GEMM time follows the active-expert count (correlation with gemm1 time 0.73–0.98), not the size of the hottest expert (correlation −0.06 to −0.46). So the time is not driven by a hot-expert tail.
   - The csv assumes all 128 experts are active. Restricted to the samples with at least 120 active experts (9–10 per config), LMProj/bench is:

     | config | gemm1 | gemm2 |
     |---|---|---|
     | bf16 TP=1 | 76.9% | 82.9% |
     | bf16 TP=2 | 82.6% | 83.1% |
     | bf16 TP=4 | 76.6% | 79.8% |
     | mxfp8 TP=1 | 74.5% | 86.0% |
     | mxfp8 TP=2 | 79.0% | 84.5% |
     | mxfp8 TP=4 | **72.7%** | 85.5% |

     These are lower than the all-sample averages in Results (76–89% / 84–91%). Samples with fewer active experts read fewer weights, while the csv always prices 128 experts.
   - gemm1 reaches 73–83% and gemm2 80–86% under LMProj's routing, so gate_up is the main prefill gap, and mxfp8 is somewhat worse.

4. **Summary.**

   | | main gap | direction |
   |---|---|---|
   | decode | fixed cost per call: gemm1 about 10 us, gemm2 about 4.7 us | weight reads already at the projected bandwidth; reduce the fixed cost (largest gain at TP=4 / mxfp8) |
   | prefill | gemm1 efficiency: 73–83% with all experts active | gate_up kernel efficiency; not the routing skew |

5. **The routing matters for the GEMM time itself.** At the same m, gemm1 varies widely between routing samples:
   - mxfp8 TP=4 decode: 39.8–64.0 us for 53–89 active experts;
   - bf16 TP=1 decode: 212.0–410.8 us for 44–87 active experts;
   - prefill: 69–128 active experts, with gemm1 varying by 15–24% between the fastest and slowest sample.

   A projection for a different routing (a different active count, or uniform rows) therefore shifts LMProj/bench by up to about 10 points.

## Files

| file | content |
|---|---|
| `moe_bench.py` | the bench (this repo is the maintained copy) |
| `lmproj_moe_split.py` | LMProj grouped GEMM projection for the bench's routing (`--lmproj-routing`) |
| `run_all.sh` | six configs × (decode batch, 4096) on one XPU, inputs from `../data` |
| `logs/*.log` | results of the run above, with per-sample lines |

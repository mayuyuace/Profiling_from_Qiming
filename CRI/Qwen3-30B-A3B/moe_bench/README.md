# Qwen3-30B-A3B MoE grouped-GEMM bench (single rank, no model)

Date: 2026-12-01 · Hardware: CRI (cri4), 1 XPU · vllm-xpu-kernels `qiming/profiling_kernels_v2` (`XpuFusedMoe`, installed copy of `fused_moe_interface.py`) · `VLLM_XPU_FUSED_MOE_USE_GATE_UP=0` like the kernel_bench servers

## What it does

`moe_bench.py` runs the routed-experts part of one MoE layer on **one rank** through `vllm_xpu_kernels.fused_moe_interface.XpuFusedMoe.apply`, the same entry vLLM uses. The kernel sequence and arguments therefore match the served model (scheduler, `num_tokens`, B prepack, e8m0 scale layout):

`remap_hidden_states` → **grouped GEMM 1** (w13, gate_up) → act (+ mx quant) → **grouped GEMM 2** (w2, down) → `moe_gather`

- **Geometry**: Qwen3-30B-A3B has hidden 2048, moe_intermediate 768, 128 experts, top-8. Each rank holds every expert with N split by TP: gate_up N = 1536 / 768 / 384 and down K = 768 / 384 / 192 at TP 1 / 2 / 4.
- **Weights**: random values in the layout vLLM loads (bf16, or fp8 plus e8m0 block scales for mxfp8). `XpuFusedMoe` rewrites and prepacks them like at model load. Enough per-layer copies (at least 2 GiB in total) are rotated so the weights are read cold, as every layer has its own weights in the model.
- **Routing (rows per expert) is the main input**; `topk_ids` are built so the per-expert row counts match exactly:
  - **m=4096 (prefill)**: the real captures in `../token_distribution/*_rows_per_expert.txt`, one line of 128 counts per MoE call. The bench runs the first 48 lines (one step of 48 layers). bf16 configs use `bf16_tp1`, mxfp8 configs use `mxfp8_tp4`; routing does not depend on TP.
  - **decode**: no capture exists, so routing is synthetic and skewed. Experts get a Zipf popularity (rank^-α, shuffled per layer) and each token picks 8 distinct experts from it. α is fitted so the mean active-expert count matches the run's measured `avg_activated_experts`.

    Check against the real decode captures in `vllm-xpu-kernels/benchmark/benchmark_moe.py` (19–32 tokens), which have top-8 experts holding 47–66% of the rows and Gini 0.79–0.88: the synthetic routing has top-8 at 60–70% and Gini 0.81–0.87. It is slightly more concentrated, because the hottest expert gets every token.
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

```bash
# decode, synthetic routing fitted to the measured active experts
ZE_AFFINITY_MASK=0 python moe_bench.py --quant mxfp8 --tp 4 --m 72 --active-experts 60.61 \
    --lmproj-csv-dir <kernel_bench>/mxfp8/tp4/lmproj_csv \
    --compare-xlsx <kernel_bench>/mxfp8/tp4/kernel_vs_projection.xlsx --per-dist

# prefill, real routing captures
ZE_AFFINITY_MASK=0 python moe_bench.py --quant mxfp8 --tp 4 \
    --dist-file ../token_distribution/mxfp8_tp4_rows_per_expert.txt \
    --lmproj-csv-dir <kernel_bench>/mxfp8/tp4/lmproj_csv

# all six configs x (decode, 4096) -> logs/
docker exec qiming bash -lc 'bash /mnt/disk1/qiming/Profiling_from_Qiming/CRI/Qwen3-30B-A3B/moe_bench/run_all.sh'
```

`<kernel_bench>` is `/mnt/disk1/qiming/vllm-xpu/tools/profiler/kernel_bench`. A full sweep takes about 10 minutes on one XPU.

Other options:
- `--alpha`: set the Zipf exponent directly instead of fitting it;
- `--num-dists`: number of routing samples;
- `--gate-up`: allow the fused gate/up kernel;
- `--min-weight-gib`: total size of the rotated weight copies.

## Results (us per layer per rank)

`LMProj/bench` is the share of the LMProj projection that the bench achieves (100% = runs at the projection; LMProj is a hardware-peak value). `bench/model` checks the reproduction against the in-model kernels.

### Decode (synthetic skewed routing, active experts = measured)

| config | m | active | gemm1: bench / LMProj | gemm2: bench / LMProj | MoE total: bench / LMProj | bench/model (gemm1, gemm2, total) |
|---|---|---|---|---|---|---|
| bf16 TP=1 | 52 | 57.8 | 276.1 / 268.5 (**97%**) | 137.5 / 134.9 (**98%**) | 426.3 / 407.3 (**96%**) | 100%, 100%, 100% |
| bf16 TP=2 | 62 | 76.9 | 189.7 / 178.8 (**94%**) | 92.9 / 90.2 (**97%**) | 295.4 / 272.8 (**92%**) | 98%, 100%, 99% |
| bf16 TP=4 | 68 | 71.2 | 95.4 / 83.5 (**88%**) | 45.6 / 42.5 (**93%**) | 154.0 / 129.7 (**84%**) | 100%, 100%, 99% |
| mxfp8 TP=1 | 72 | 63.1 | 161.2 / 151.5 (**94%**) | 81.4 / 76.8 (**94%**) | 263.8 / 233.8 (**89%**) | 100%, 101%, 100% |
| mxfp8 TP=2 | 74 | 58.2 | 80.4 / 70.3 (**88%**) | 40.1 / 36.5 (**91%**) | 140.9 / 111.0 (**79%**) | 96%, 100%, 98% |
| mxfp8 TP=4 | 72 | 60.6 | 49.2 / 37.4 (**76%**) | 23.0 / 20.0 (**87%**) | 89.8 / 60.7 (**68%**) | 104%, 102%, 102% |

### m=4096 (real routing captures, 48 layers of one step)

| config | active / Gini | gemm1: bench / LMProj | gemm2: bench / LMProj | remap | gather | MoE total: bench / LMProj | bench/model (gemm1, gemm2, total) |
|---|---|---|---|---|---|---|---|
| bf16 TP=1 | 81.4 / 0.87 | 964.4 / 790.2 (**82%**) | 466.4 / 428.6 (**92%**) | 163.7 / 98.0 (60%) | 129.8 / 98.0 (76%) | 1828.7 / 1525.0 (**83%**) | 96%, 97%, 96% |
| bf16 TP=2 | 81.4 / 0.87 | 479.3 / 444.1 (**93%**) | 282.5 / 263.3 (**93%**) | 163.6 / 98.0 (60%) | 129.6 / 98.0 (76%) | 1104.4 / 958.4 (**87%**) | 96%, 95%, 96% |
| bf16 TP=4 | 81.4 / 0.87 | 302.5 / 271.0 (**90%**) | 203.7 / 180.6 (**89%**) | 164.2 / 98.0 (60%) | 130.2 / 98.0 (75%) | 825.7 / 675.2 (**82%**) | 91%, 95%, 94% |
| mxfp8 TP=1 | 87.3 / 0.86 | 554.2 / 434.5 (**78%**) | 295.6 / 278.3 (**94%**) | 78.1 / 50.5 (65%) | 129.9 / 98.0 (75%) | 1218.6 / 1027.1 (**84%**) | 96%, 97%, 95% |
| mxfp8 TP=2 | 87.3 / 0.86 | 276.0 / 242.5 (**88%**) | 213.3 / 193.0 (**91%**) | 78.0 / 50.5 (65%) | 129.9 / 98.0 (75%) | 787.7 / 667.0 (**85%**) | 95%, 97%, 94% |
| mxfp8 TP=4 | 87.3 / 0.86 | 180.7 / 146.5 (**81%**) | 161.2 / 150.4 (**93%**) | 78.1 / 50.5 (65%) | 132.0 / 98.0 (74%) | 600.9 / 486.9 (**81%**) | 94%, 97%, 94% |

Per-sample data is in `logs/<quant>_tp<N>_m<m>.log`.

## Findings

1. **The bench reproduces the in-model MoE GEMMs.** With realistic routing both grouped GEMMs land within 2–4% of the in-model kernels in decode and within 3–9% in prefill, so kernel tuning can be done on the bench alone.

2. **Decode GEMMs are close to LMProj at TP=1 and degrade with TP, gate_up (gemm1) more than down (gemm2):**

   | | gemm1 TP=1 → 2 → 4 | gemm2 TP=1 → 2 → 4 |
   |---|---|---|
   | bf16 | 97% → 94% → 88% | 98% → 97% → 93% |
   | mxfp8 | 94% → 88% → 76% | 94% → 91% → 87% |

   The per-rank N of gate_up shrinks from 1536 to 384 while each active expert only gets a handful of rows (decode m = 52–74 × top-8 over 58–77 experts). Fixed costs and tail effects then grow relative to the weight read; mxfp8 halves the bytes per expert, so it suffers more. **mxfp8 TP=4 gemm1 at 76% is the weakest decode GEMM.**

3. **Prefill gate_up is the weakest prefill GEMM, especially for mxfp8.** gemm1 reaches 78–93% (mxfp8 TP=1: 78%, TP=4: 81%; bf16 TP=1: 82%), while gemm2 stays at 89–94%. Note that LMProj's prefill projection assumes balanced routing over 128 experts, while the real routing is highly skewed: 81–87 active experts, Gini about 0.87, and the top 8 experts holding 66–70% of the rows.

4. **The non-GEMM MoE kernels are far from LMProj.**
   - In decode, remap (6–12 us, 8–24% of LMProj) and gather (2.6–4.4 us, 29–66%) are fixed-cost kernels that LMProj prices at about 1 us.
   - In prefill they cost 78–164 us (remap) and about 130 us (gather) per layer, at 60–76% of LMProj, while act/quant is at or above the projection (85–111%).
   - In the decode totals these small kernels are what pull the MoE total below the GEMMs, for example mxfp8 TP=4 total 68% vs gemm2 87%.

5. **The routing skew matters for the GEMM time itself.** At the same m, gemm1 varies widely between routing samples:
   - mxfp8 TP=4 decode: 34.7–57.5 us for 46–72 active experts;
   - bf16 TP=1 decode: 233.7–309.5 us for 48–65 active experts.

   Benchmarking with uniform routing (or only the mean active count) would therefore misplace the decode GEMMs.

## Files

| file | content |
|---|---|
| `moe_bench.py` | the bench (copy of vllm-xpu `tools/profiler/kernel_bench/moe_bench.py`) |
| `run_all.sh` | six configs × (decode batch with fitted routing, 4096 with real routing) on one XPU |
| `logs/*.log` | results of the run above, with per-sample lines |

# Qwen3-30B-A3B TP2/TP4 Collective Validation

Generated: 2026-12-01 06:02:56

## Scope

- BF16 all_reduce `[M, 2048]`: per-layer attention / MoE output, M = step tokens (decode batch 52-74, full chunked-prefill step 4096).
- BF16 lm_head all_gather `[M, vocab/tp] -> [M, 151936]`: M = requests sampled in the step (decode batch, or a few to ~70 in mixed steps); vLLM never gathers 4096 rows here.
- LMProj: `allreduce_latency_s` / `allgather_latency_s`, hardware preset `CRIWS-128G` (`cri4`). LMProj is a hardware-peak (roofline) value.
- Measured: XPU profiler device time per call, min over ranks (`dev_min`); host wall time per call, max over ranks (`e2e_max`).
- Gap: `Measured/LMProj` (100% = equal to the projection) and `LMProj/Measured` (share of the projection achieved).

## Results

### all_reduce

| TP | M | Shape | Message (MB) | Measured dev_min (us) | Measured e2e max (us) | LMProj (us) | Measured/LMProj | LMProj/Measured | Impl |
|---:|---:|---|---:|---:|---:|---:|---:|---:|---|
| 2 | 52 | [52,2048] | 0.21 | 10.92 | 33.16 | 6.76 | 161.6% | 61.9% | dist.all_reduce_out |
| 2 | 62 | [62,2048] | 0.25 | 11.78 | 21.10 | 7.48 | 157.4% | 63.5% | dist.all_reduce_out |
| 2 | 68 | [68,2048] | 0.28 | 12.34 | 23.45 | 7.91 | 155.9% | 64.1% | dist.all_reduce_out |
| 2 | 72 | [72,2048] | 0.29 | 12.79 | 20.02 | 8.20 | 156.0% | 64.1% | dist.all_reduce_out |
| 2 | 74 | [74,2048] | 0.30 | 13.05 | 24.80 | 8.35 | 156.4% | 63.9% | dist.all_reduce_out |
| 2 | 4096 | [4096,2048] | 16.78 | 345.29 | 351.58 | 298.89 | 115.5% | 86.6% | dist.all_reduce_out |
| 4 | 52 | [52,2048] | 0.21 | 14.76 | 40.07 | 11.63 | 126.9% | 78.8% | dist.all_reduce_out |
| 4 | 62 | [62,2048] | 0.25 | 16.82 | 21.57 | 12.72 | 132.3% | 75.6% | dist.all_reduce_out |
| 4 | 68 | [68,2048] | 0.28 | 17.99 | 23.18 | 13.37 | 134.6% | 74.3% | dist.all_reduce_out |
| 4 | 72 | [72,2048] | 0.29 | 19.16 | 22.04 | 13.80 | 138.8% | 72.0% | dist.all_reduce_out |
| 4 | 74 | [74,2048] | 0.30 | 19.38 | 23.48 | 14.02 | 138.3% | 72.3% | dist.all_reduce_out |
| 4 | 4096 | [4096,2048] | 16.78 | 505.11 | 527.50 | 449.84 | 112.3% | 89.1% | dist.all_reduce_out |

### all_gather

| TP | M | Shape | Message (MB) | Measured dev_min (us) | Measured e2e max (us) | LMProj (us) | Measured/LMProj | LMProj/Measured | Impl |
|---:|---:|---|---:|---:|---:|---:|---:|---:|---|
| 2 | 4 | [4,75968] -> [4,151936] | 1.22 | 20.98 | 41.26 | 13.72 | 153.0% | 65.4% | dist.all_gather_into_tensor |
| 2 | 16 | [16,75968] -> [16,151936] | 4.86 | 59.40 | 82.17 | 45.87 | 129.5% | 77.2% | dist.all_gather_into_tensor |
| 2 | 32 | [32,75968] -> [32,151936] | 9.72 | 104.31 | 108.36 | 88.75 | 117.5% | 85.1% | dist.all_gather_into_tensor |
| 2 | 52 | [52,75968] -> [52,151936] | 15.80 | 164.35 | 171.92 | 142.34 | 115.5% | 86.6% | dist.all_gather_into_tensor |
| 2 | 62 | [62,75968] -> [62,151936] | 18.84 | 195.94 | 203.44 | 169.14 | 115.8% | 86.3% | dist.all_gather_into_tensor |
| 2 | 68 | [68,75968] -> [68,151936] | 20.66 | 233.43 | 241.13 | 185.22 | 126.0% | 79.3% | dist.all_gather_into_tensor |
| 2 | 72 | [72,75968] -> [72,151936] | 21.88 | 271.53 | 277.79 | 195.93 | 138.6% | 72.2% | dist.all_gather_into_tensor |
| 2 | 74 | [74,75968] -> [74,151936] | 22.49 | 287.39 | 294.35 | 201.29 | 142.8% | 70.0% | dist.all_gather_into_tensor |
| 4 | 4 | [4,37984] -> [4,151936] | 1.22 | 27.99 | 41.31 | 19.08 | 146.7% | 68.1% | dist.all_gather_into_tensor |
| 4 | 16 | [16,37984] -> [16,151936] | 4.86 | 80.28 | 133.88 | 67.31 | 119.3% | 83.8% | dist.all_gather_into_tensor |
| 4 | 32 | [32,37984] -> [32,151936] | 9.72 | 152.86 | 170.30 | 131.62 | 116.1% | 86.1% | dist.all_gather_into_tensor |
| 4 | 52 | [52,37984] -> [52,151936] | 15.80 | 242.55 | 249.87 | 212.01 | 114.4% | 87.4% | dist.all_gather_into_tensor |
| 4 | 62 | [62,37984] -> [62,151936] | 18.84 | 305.84 | 314.23 | 252.21 | 121.3% | 82.5% | dist.all_gather_into_tensor |
| 4 | 68 | [68,37984] -> [68,151936] | 20.66 | 320.06 | 327.52 | 276.32 | 115.8% | 86.3% | dist.all_gather_into_tensor |
| 4 | 72 | [72,37984] -> [72,151936] | 21.88 | 338.56 | 346.78 | 292.40 | 115.8% | 86.4% | dist.all_gather_into_tensor |
| 4 | 74 | [74,37984] -> [74,151936] | 22.49 | 368.03 | 375.88 | 300.44 | 122.5% | 81.6% | dist.all_gather_into_tensor |


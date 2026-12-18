# Qwen3-30B-A3B: Why Measured Performance Is >115% of Projection (CRI SKU4, 3500/1500)

## TL;DR

- Every point above 115% is driven by the same root cause as Qwen3-235B MXFP4 TP4: **the projection models MoE routing as uniformly random**.
  - At concurrency 54–82 with top_k=8, uniform routing activates ~124–127 of 128 experts.
  - Re-collected at the measured concurrencies, decode steps activate only **53–72 experts**.
  - As a result, decode MoE weight traffic is overestimated by ~2x.
- After aligning to the measured number of active experts, "vs. projection" drops to **94%–108%**.
- `AGGRESSIVE_ATTENTION` has a large impact, but it is already set correctly, so it is **not** the cause:
  - In the projection, `AGGRESSIVE_ATTENTION=1` models an FP8 KV cache and FP8 attention. Decode attention is bandwidth bound, so this flag roughly halves attention time and changes the projection by 15–45%.
  - It must match the real `--kv-cache-dtype`, and it already does: BF16 runs use a BF16 KV cache (`AGGR=0`), and MXFP8 runs use `--kv-cache-dtype fp8` (`AGGR=1`), as confirmed by `Fp8KVCacheDataType` in the profiled kernels.
  - Unlike the 235B case (FP8 KV modeled as BF16, −9 pp), there is no mismatch here.
- The MoE GEMM kernels are already close to roofline. For example, BF16 TP1 decode up+down measures 19.85 ms/step, versus a 19.4 ms roofline under real routing.
- MXFP8 TP4 (C=82) is at 107.7%, which is below the 115% threshold. TP4 has a small MoE share, and its short steps cause the low-latency mode to lower efficiency to 0.7.

## 1. Reproducing the Projection

Script: `LMProj/reference/projection/llama3/main.py` (pure Python, no GPU needed)

```bash
# BF16
LOW_LATENCY_ADJUSTMENT=1 AGGRESSIVE_ATTENTION=0 python3 main.py -d criws -e 0.8 -m qwen3-30b \
    -i 3500 -o 1500 -q -b 3500 [-g N -p "N -1"] <C>
# MXFP8
LOW_LATENCY_ADJUSTMENT=1 AGGRESSIVE_ATTENTION=1 python3 main.py -d criws -e 0.8 -m qwen3-30b -f \
    -i 3500 -o 1500 -q -b 3500 [-g N -p "N -1"] <C>
```

| Config | C | Projection (tok/s) | Measured (tok/s) | vs. proj (reproduced) | vs. proj (table) |
|---|---|---|---|---|---|
| BF16 TP1 | 54 | 700.5 | 1126.0 | 160.7% | 161.8% |
| BF16 TP2 | 64 | 1442.2 | 2048.7 | 142.1% | not yet |
| BF16 TP4 | 70 | 2507.7 | 3285.4 | 131.0% | 132.1% |
| MXFP8 TP1 | 74 | 1628.1 | 2295.9 | 141.0% | 140.6% |
| MXFP8 TP2 | 70 | 2593.1 | 3349.8 | 129.2% | 130.1% |
| MXFP8 TP4 | 82 | 4496.9 | 4843.9 | 107.7% | 108.6% |

The reproduced values are within ~1 pp of the table, likely due to minor changes in LMProj.

## 2. Measured Decode Active Experts (Re-collected 2026-12-17)

Collection method (`collect_activated/`):
- Server arguments match `model_run.txt`, except that `--enforce-eager` is used and XPU graph is disabled so the active-expert count can be printed. This only affects speed, not routing.
- Concurrency matches `proj_vs.md`; random 3500/1500, `--ignore-eos`, no warmup, `num_prompts` = 2 × concurrency.
- Counting uses `VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=<C>`: only MoE calls with exactly C tokens are counted, i.e. pure-decode steps at full concurrency.
- Cards and memory: TP1 on card 4; TP2 on cards 6–7; TP4 on cards 4–7 with `--gpu-memory-util` 0.55, because another user was holding memory on card 5. Lowering the memory fraction only reduces KV cache capacity and does not affect routing.
- All requests succeeded, with 0 failures.

| Config | C | Avg active experts | min–max | Samples | Previous data (kernel_bench, different concurrency) |
|---|---|---|---|---|---|
| BF16 TP1 | 54 | **58.39** | 33–99 | 139,440 | 57.7 (m=52) |
| BF16 TP2 | 64 | **66.70** | 40–105 | 276,960 | 77.0 (m=62) |
| BF16 TP4 | 70 | **72.43** | 46–110 | 552,000 | 72.1 (m=68) |
| MXFP8 TP1 | 74 | **53.30** | 30–96 | 137,760 | 63.0 (m=72) |
| MXFP8 TP2 | 70 | **56.89** | 30–102 | 276,000 | 59.5 (m=74) |
| MXFP8 TP4 | 82 | **57.43** | 35–98 | 547,968 | 59.2 (m=72) |

Note: with multiple cards, every rank prints the same value, so the sample count is multiplied by TP while the average is unaffected.

Expected active experts under uniform routing are 128·(1−(1−8/128)^C):

| C | 54 | 64 | 70 | 74 | 82 |
|---|---|---|---|---|---|
| Expected active experts | 124.1 | 125.9 | 126.6 | 126.9 | 127.5 |

## 3. Gap Breakdown

Method: set `ROUTED_EXPERTS="<P>:512"` to limit the expert pool available to decode steps to P.
- P is fitted so that the expected number of active experts matches the measured average in the table above.
- The 3500-token prefill chunk is unaffected and is still modeled with 128 experts.

| Config | Default | Real routing (P) | Routing impact | Decode MoE (ms/step) | MHA | Comm | Efficiency |
|---|---|---|---|---|---|---|---|
| BF16 TP1 | 160.7% | **105.9%** (58) | −54.8 pp | 41.2 → 19.4 | 16.7 | 0 | 0.8 |
| BF16 TP2 | 142.1% | **104.1%** (67) | −38.0 pp | 21.2 → 11.3 | 9.9 | 1.0 | 0.8 |
| BF16 TP4 | 131.0% | **107.8%** (72) | −23.2 pp | 10.7 → 6.2 | 5.4 | 1.3 | 0.74 → 0.7 |
| MXFP8 TP1 | 141.0% | **93.9%** (53) | −47.1 pp | 22.1 → 9.3 | 11.4 | 0 | 0.8 |
| MXFP8 TP2 | 129.2% | **95.6%** (57) | −33.6 pp | 11.0 → 5.1 | 5.4 | 0.9 | 0.73 → 0.7 |
| MXFP8 TP4 | 107.7% | **94.2%** (57) | −13.5 pp | 5.7 → 2.6 | 3.2 | 1.2 | 0.7 → 0.6 |

Note: MoE, MHA, and Comm are shown before dividing by the efficiency factor. The Efficiency column shows the value used for default → real routing.

The routing gap shrinks as TP grows: MoE time is split across TP ranks, so attention and allreduce take up a larger share. Shorter steps also cause the low-latency mode to lower efficiency more (to 0.7 or 0.6), which offsets part of the routing gap. This is why MXFP8 TP4 stays below 115%.

### AGGRESSIVE_ATTENTION Cross-Check

What the flag does (`proj_llama_v3.py:27-36`): `AGGRESSIVE_ATTENTION=1` sets `kv_int8=1` (KV cache at 1 byte per element), `mha_compute_fp8=1` (attention at FP8 throughput), and `kv_access_rounding=0` (no rounding of KV reads up to whole blocks). Decode attention is bandwidth bound on KV reads, so the flag roughly halves MHA time (BF16 TP1: 16.7 → 8.3 ms/step) and changes the projection by 15–45%. It must match the real KV dtype:

| Config | Real KV dtype | Evidence | Correct setting | Used in table |
|---|---|---|---|---|
| BF16 | BF16 | No `--kv-cache-dtype`; `reshape_and_cache` uses `Fp8KVCacheDataType 0` (auto) | `AGGR=0` | `AGGR=0` ✓ |
| MXFP8 | FP8 | `--kv-cache-dtype fp8`; `Fp8KVCacheDataType 1` | `AGGR=1` | `AGGR=1` ✓ |

Flipping the flag:

| Config | Opposite AGGR | Plus real routing |
|---|---|---|
| BF16 TP1 (`AGGR=1`) | 138.1% | 83.3% |
| BF16 TP2 (`AGGR=1`) | 121.4% | 89.4% |
| BF16 TP4 (`AGGR=1`) | 118.1% | 89.1% |
| MXFP8 TP1 (`AGGR=0`) | 187.4% | 140.3% |
| MXFP8 TP2 (`AGGR=0`) | 153.3% | 131.9% |
| MXFP8 TP4 (`AGGR=0`) | 135.4% | 111.2% |

With the opposite setting, results move well away from 100%, which confirms that the defaults match the actual KV cache dtype.

### Sources of the Remaining −6% to +8%

- **BF16 is slightly above (104–108%)**: mainly due to `-e 0.8` and `LOW_LATENCY_ADJUSTMENT`. For short steps, efficiency is automatically lowered to 0.7, which makes the projection conservative.
- **MXFP8 is slightly below (94–96%)**: some small kernels measure slower than projected, offsetting the conservative efficiency factor.
  - The earlier profiling shows: remap_hidden_states ~0.5 ms vs. 0.04 ms projected; gate and moe_gemm quant are also slower; in MXFP8 TP4, attention is 3.77 ms vs. 2.34 ms and allreduce is 0.90 ms vs. 0.66 ms.
  - MXFP8 MoE GEMMs are small, so these fixed overheads take a larger share of the step.

## 4. Recommendations

1. For Quick Projection of Qwen3-30B and similar small MoE models, set `ROUTED_EXPERTS` (or use `-l` with real activation files). Otherwise, small-batch decode is systematically under-projected by 25–55 pp (~13–23 pp at TP4).
2. Keep `AGGRESSIVE_ATTENTION` consistent with the actual `--kv-cache-dtype`. The current default bat settings are correct.
3. For short-step points such as TP4, review whether it is reasonable for `LOW_LATENCY_ADJUSTMENT` to lower efficiency to 0.6–0.7. The MXFP8 remap, gate, attention, and allreduce kernels also have room for optimization.

## Appendix: Reproduction

- Projection: `qwen3_30b_proj_repro.py`, which only calls the projection script and already includes the new active-expert counts.
- Active-expert collection: `collect_activated/`
  - `run_collect.sh`: main collection script
  - `launch_tp2_tp4.sh`: in-container launcher for the TP2 and TP4 runs
  - `summarize.sh`: computes the averages
  - `logs/`: server and client logs and `*.avg_activated_experts.log` for each config

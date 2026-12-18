Hi all,

I looked into the Qwen3-30B-A3B points that are >115% vs. Quick Projection on SKU4 (3500/1500). The root cause is the same as for Qwen3-235B MXFP4 TP4: **the projection assumes uniform MoE routing, which heavily overestimates decode MoE weight traffic**. After aligning the routing to measured data, all points land at **94%–108%**.

**1. Uniform MoE routing (dominant, −13 to −55 pp)**
- At C=54–82 with top_k=8, uniform routing (`rand_experts`) activates ~124–127 of 128 experts per decode step.
- Measured decode routing activates only **53–72 experts** (re-collected with `VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=<C>`, `proj_vs` concurrencies, random 3500/1500).
- Since decode MoE is bandwidth bound, the projected MoE time is ~2x too high. For example, BF16 TP1 decode MoE is 41.2 → 19.4 ms/step; the measured MoE GEMM is 19.85 ms/step, which is already at roofline.
- The gap shrinks with TP (MoE is a smaller share of the step, and comm/attention a larger one), which is why MXFP8 TP4 is only 107.7%.

**2. AGGRESSIVE_ATTENTION: high impact, but already set correctly (not the cause)**
- In the projection, `AGGRESSIVE_ATTENTION=1` models an FP8 KV cache and FP8 attention. Decode attention is bandwidth bound, so this flag roughly halves attention time and changes the projection by 15–45%.
- It must match the real `--kv-cache-dtype`, and it already does: BF16 runs use a BF16 KV cache (`AGGR=0`), and MXFP8 runs use `--kv-cache-dtype fp8` (`AGGR=1`), as confirmed by `Fp8KVCacheDataType` in the profiled kernels.
- Unlike the 235B case (FP8 KV modeled as BF16, −9 pp), there is no mismatch here. Flipping the flag moves the corrected results to 83–89% for BF16 and 111–140% for MXFP8, away from ~100%.

**Results** (Cong's projection: `LOW_LATENCY_ADJUSTMENT=1 -d criws -e 0.8 -q -b 3500`; real routing via `ROUTED_EXPERTS="<P>:512"`):

| Config | C | Measured tok/s | Projection tok/s | vs. proj | Measured active experts | vs. proj w/ real routing |
|---|---|---|---|---|---|---|
| BF16 TP1 | 54 | 1126.0 | 700.5 | 160.7% | 58.4 | **105.9%** |
| BF16 TP2 | 64 | 2048.7 | 1442.2 | 142.1% | 66.7 | **104.1%** |
| BF16 TP4 | 70 | 3285.4 | 2507.7 | 131.0% | 72.4 | **107.8%** |
| MXFP8 TP1 | 74 | 2295.9 | 1628.1 | 141.0% | 53.3 | **93.9%** |
| MXFP8 TP2 | 70 | 3349.8 | 2593.1 | 129.2% | 56.9 | **95.6%** |
| MXFP8 TP4 | 82 | 4843.9 | 4496.9 | 107.7% | 57.4 | **94.2%** |

**Remaining −6% to +8%**
- **BF16 (+4–8%)**: comes from the conservative efficiency factor (`-e 0.8`), which drops further to 0.7 for short steps under `LOW_LATENCY_ADJUSTMENT`.
- **MXFP8 (−4–6%)**: some small kernels (remap, gate, and at TP4 attention/allreduce) run slower than projected. Since the MXFP8 MoE GEMMs are small, these fixed overheads take a larger share of the step. This is inferred from earlier profiling.

**Suggested actions**
1. For small-MoE models like Qwen3-30B, run Quick Projection with measured routing (`ROUTED_EXPERTS=...` or `-l <activation file>`). Otherwise, decode is under-projected by 25–55 pp at TP1/2 (13–23 pp at TP4).
2. Keep `AGGRESSIVE_ATTENTION` aligned with `--kv-cache-dtype`. The current settings are correct.

Details and scripts: `qwen3_30b_proj_analysis_en.md` (中文版: `qwen3_30b_proj_analysis.md`), `qwen3_30b_proj_repro.py`, `collect_activated/`.

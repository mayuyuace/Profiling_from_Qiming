# OneDNN_bench

Kernel and model profiling on Intel CRI (Xe3p).

| path | what |
|---|---|
| [`CRI/Qwen3-30B-A3B/SKU1/`](CRI/Qwen3-30B-A3B/SKU1/README.md) | m=4096 kernel repros of the Qwen3-30B-A3B mxfp8 TP1 run and the optimization studies built on them (silu_mul_quant, ScaleRemap, q-quant fusion, post-norm / dirty-L2 analysis); status table in its README |
| [`CRI/Qwen3-30B-A3B/OP_BREAKDOWN.md`](CRI/Qwen3-30B-A3B/OP_BREAKDOWN.md) | model-forward breakdown vs LMProj (6 configs) |
| [`CRI/Qwen3-30B-A3B/attn_bench/`](CRI/Qwen3-30B-A3B/attn_bench/README.md) | attention kernel bench (single rank, no model) |
| [`CRI/Qwen3-30B-A3B/moe_bench/`](CRI/Qwen3-30B-A3B/moe_bench/README.md) | MoE grouped-GEMM bench (single rank, no model) |
| [`CRI/Qwen3-30B-A3B/comm_projection_validation/`](CRI/Qwen3-30B-A3B/comm_projection_validation/REPORT.md) | TP2/TP4 collective validation |
| [`CRI/Qwen3-30B-A3B/2026_10_09/`](CRI/Qwen3-30B-A3B/2026_10_09/REPORT.md) | oneDNN benchdnn matmul report (bandwidth / MBU) |
| [`CRI/Qwen3-30B-A3B/data/`](CRI/Qwen3-30B-A3B/data/README.md) | bench inputs from the kernel_bench profiled runs |
| [`CRI/deepsymm_jira_bench/`](CRI/deepsymm_jira_bench/README.md) | DeepSymm SP / async-TP optimization (4× XPU over PCIe) |
| [`CRI/alu_bench/`](CRI/alu_bench/README.md) | ALU vs bandwidth: XPU vs NV |
| [`CRI/kernel_overhead_bench/`](CRI/kernel_overhead_bench/CONCLUSIONS.md) | kernel fixed overhead / per-row parallelism: XPU vs NVIDIA |
| [`CRI/slm_atomic_bench/`](CRI/slm_atomic_bench/CONCLUSIONS.md) | SLM atomics: XPU vs NVIDIA |
| [`CRI/moe_gather_bench/`](CRI/moe_gather_bench/IN_FLIGHT_BYTES.md) | moe_gather: in-flight bytes needed to saturate DRAM (~0.6 MB, bandwidth × latency), how pad lanes / SLM set it, and the chunked + SLM-cap launch that shipped (−3.9 to −7.6% vs main) |

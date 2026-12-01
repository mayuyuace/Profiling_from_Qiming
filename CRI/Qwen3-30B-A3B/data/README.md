# Bench inputs (Qwen3-30B-A3B, kernel_bench profiled runs)

Inputs for `../attn_bench` and `../moe_bench`, copied from the vllm-xpu kernel_bench
results (`tools/profiler/kernel_bench`, after its `run_all.sh` + `analysis.sh`), so the
benches run from this repo alone. Run date 2026-12-01, CRI (`8086:674f`),
vllm-xpu-kernels `0.1.dev753+g3571a75af`, max_model_len 8192, block size 64.

Layout: `<quant>/tp<N>/` for bf16 / mxfp8 × TP 1/2/4 (decode batch m = 52/62/68 and 72/74/72).

| file | used by | content |
|---|---|---|
| `steps_kernels.csv` | attn | per-step requests of the profiled run (TRACE log); first two steps are startup dummies |
| `lmproj_csv/len<m>*.csv` | attn, moe | LMProj projection for the decode m and 4096 (per step for attention) |
| `rows_per_expert/rows_per_expert_m<m>.txt` | moe | real routing: one line of 128 per-expert row counts per MoE call |
| `avg_activated_experts.log` | moe | mean active experts (fallback for synthetic decode routing) |
| `kernel_vs_projection.xlsx` | attn, moe | in-model kernel times (reference only) |

Refresh after a new profiled run:

```bash
bash collect.sh /path/to/vllm-xpu/tools/profiler/kernel_bench
```

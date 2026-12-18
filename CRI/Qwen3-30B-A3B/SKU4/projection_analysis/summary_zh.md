大家好，

我分析了 SKU4 上 Qwen3-30B-A3B 那些 >115% vs. Quick Projection 的点（3500/1500）。根因和 Qwen3-235B MXFP4 TP4 一样：**projection 假设 MoE 路由是均匀分布，严重高估了 decode 阶段的 MoE 权重读取量**。按实测路由修正后，所有点都落在 **94%–108%**。

**1. 均匀 MoE 路由（主因，−13 到 −55 个百分点）**
- 并发数 54–82、top_k=8 时，均匀路由（`rand_experts`）每个 decode step 会激活 128 个专家中的约 124–127 个。
- 实测 decode 只激活 **53–72 个**（用 `VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=<C>` 重新收集，并发数与 `proj_vs` 一致，random 3500/1500）。
- decode 阶段的 MoE 受带宽限制，所以 projection 的 MoE 时间高了约 2 倍。例如 BF16 TP1 的 decode MoE 从 41.2 降到 19.4 ms/step；实测 MoE GEMM 是 19.85 ms/step，已经达到 roofline。
- TP 越大偏差越小（MoE 在一个 step 里的占比变小，通信和 attention 占比变大），所以 MXFP8 TP4 只有 107.7%。

**2. AGGRESSIVE_ATTENTION：影响很大，但已经设对了（不是原因）**
- 在 projection 里，`AGGRESSIVE_ATTENTION=1` 表示按 FP8 KV cache 和 FP8 attention 建模。decode 阶段的 attention 受带宽限制，这个开关会让 attention 时间差不多减半，projection 变化 15–45%。
- 它必须和实际的 `--kv-cache-dtype` 一致，而现在已经一致：BF16 用 BF16 KV（`AGGR=0`），MXFP8 用 `--kv-cache-dtype fp8`（`AGGR=1`）。profiling kernel 里的 `Fp8KVCacheDataType` 可以佐证。
- 和 235B 不同（那边实际是 FP8 KV，却按 BF16 建模，偏差 −9 个百分点），30B 没有这个不一致。反过来设的话，修正后的结果 BF16 会变成 83–89%，MXFP8 会变成 111–140%，都会偏离 100%。

**结果**（Cong 的 projection：`LOW_LATENCY_ADJUSTMENT=1 -d criws -e 0.8 -q -b 3500`；实测路由通过 `ROUTED_EXPERTS="<P>:512"` 设置）：

| 配置 | 并发 | 实测 tok/s | projection tok/s | vs. proj | 实测激活专家数 | 按实测路由修正后 |
|---|---|---|---|---|---|---|
| BF16 TP1 | 54 | 1126.0 | 700.5 | 160.7% | 58.4 | **105.9%** |
| BF16 TP2 | 64 | 2048.7 | 1442.2 | 142.1% | 66.7 | **104.1%** |
| BF16 TP4 | 70 | 3285.4 | 2507.7 | 131.0% | 72.4 | **107.8%** |
| MXFP8 TP1 | 74 | 2295.9 | 1628.1 | 141.0% | 53.3 | **93.9%** |
| MXFP8 TP2 | 70 | 3349.8 | 2593.1 | 129.2% | 56.9 | **95.6%** |
| MXFP8 TP4 | 82 | 4843.9 | 4496.9 | 107.7% | 57.4 | **94.2%** |

**剩余 −6% 到 +8% 的偏差**
- **BF16（+4–8%）**：来自保守的效率系数（`-e 0.8`）。step 很短时，`LOW_LATENCY_ADJUSTMENT` 还会把它进一步降到 0.7。
- **MXFP8（−4–6%）**：一些小 kernel（remap、gate，以及 TP4 的 attention 和 allreduce）实测比 projection 慢。MXFP8 的 MoE GEMM 很小，这些固定开销在一个 step 里的占比更高。这一点是根据之前的 profiling 推断的。

**建议**
1. 对 Qwen3-30B 这类小 MoE 模型做 Quick Projection 时，用实测路由（`ROUTED_EXPERTS=...` 或 `-l <激活文件>`）。否则 TP1/TP2 的 decode 会被低估 25–55 个百分点（TP4 约 13–23 个百分点）。
2. `AGGRESSIVE_ATTENTION` 要和 `--kv-cache-dtype` 保持一致。目前的设置是正确的。

详细内容和脚本：`qwen3_30b_proj_analysis.md`（英文版：`qwen3_30b_proj_analysis_en.md`）、`qwen3_30b_proj_repro.py`、`collect_activated/`。

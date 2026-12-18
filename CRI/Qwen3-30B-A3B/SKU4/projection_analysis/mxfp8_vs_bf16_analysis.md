# MXFP8 vs BF16：为什么 MXFP8 相对 projection 更低，差在哪里

日期：2026-12-18。数据：`../data/<quant>/tp<N>/kernel_vs_projection.xlsx`（kernel_bench，LMProj `cri4` roofline）、`proj_vs.md`（E2E 实测）、`qwen3_30b_proj_repro.py`（Quick Projection，按全程实测激活专家数修正路由）。

## 1. 现象

按实测路由修正后：

| | TP1 | TP2 | TP4 |
|---|---|---|---|
| BF16 vs. projection（吞吐） | 105.9% | 104.1% | 107.8% |
| MXFP8 vs. projection（吞吐） | 93.9% | 95.6% | 94.2% |

MXFP8 在每个 TP 都比 BF16 低约 10 个点，而且 TP1/2/4 基本持平。

## 2. 用“预留时间”和“实际浪费”来理解

- **理论时间：** projection 打折前的 decode step 时间（按带宽和算力的 roofline）。
- **projection 预留：** projection 的 TPOT − 理论时间（效率系数和 prefill 插入两部分合起来）。
- **实际浪费：** 实测 TPOT − 理论时间。

| 配置 | 理论时间 | projection TPOT | projection 预留 | 实测 TPOT | 实际浪费 | TPOT 比值 |
|---|---|---|---|---|---|---|
| BF16 TP1 | 37.9 | 50.7 | 12.8 | 45.5 | 7.6 | 111% |
| BF16 TP2 | 23.4 | 32.5 | 9.0 | 29.2 | 5.8 | 111% |
| BF16 TP4 | 13.9 | 22.9 | 9.1 | 20.0 | 6.1 | 115% |
| MXFP8 TP1 | 21.9 | 30.2 | 8.3 | 29.9 | 8.0 | 101% |
| MXFP8 TP2 | 12.4 | 19.9 | 7.6 | 19.6 | 7.3 | 102% |
| MXFP8 TP4 | 8.0 | 15.9 | 7.9 | 16.0 | 8.0 | 99% |

单位 ms/step。

- **BF16：** 预留比实际浪费多，实测比 projection 快。
- **MXFP8：** 预留刚好等于实际浪费，实测和 projection 持平。
- projection 按比例预留是合理的（decode 用 XPU graph，可以看成都是 device 时间）。问题是 **MXFP8 按比例算的实际浪费更多**：浪费占理论时间的比例，BF16 是 20% / 25% / 44%，MXFP8 是 36% / 59% / 101%。

### 为什么 TP1/2/4 持平
TP 越大，step 越短，MXFP8 的 kernel 效率从 0.82 降到 0.75、0.64。`LOW_LATENCY_ADJUSTMENT` 按 step 时长把 projection 的效率系数从 0.8 降到 0.7、0.6，正好跟上了这个下降：

| MXFP8 | TP1 | TP2 | TP4 |
|---|---|---|---|
| projection 预留 / 理论时间 | 38% | 61% | 99% |
| 实际浪费 / 理论时间 | 36% | 59% | 101% |

## 3. MXFP8 多出来的浪费在哪（按比例口径）

| 每个 step 多出来的时间（ms） | TP1 | TP2 | TP4 | 可信度 |
|---|---|---|---|---|
| ① 同一个 kernel 变慢（attention、remap、MoE GEMM、QKV/O） | 0.4 | 1.3 | 1.2 | 高（直接测的） |
| ② 结构问题（时间不随 FP8 缩短的 kernel 占比变大） | 1.4 | 1.1 | 1.3 | 中（由整体效率差推算） |
| **decode kernel 合计** | **1.8** | **2.4** | **2.5** | |
| ③ decode kernel 之外（主要是 prefill 插入） | ~1.1 | ~1.3 | ~1.3 | 低（实测 TPOT 减去 kernel 后的剩余，±1 ms） |

① 和 ② 的拆分是近似的，两者合计是直接算出来的。整体上，**约 2/3 在 decode kernel，1/3 在 kernel 之外**。

### ① 同一个 kernel 在 MXFP8 下变慢
方法：按 MXFP8 自己的 roofline，但效率取同一 TP 下 BF16 的值，看实测多出多少。

| kernel | TP1 | TP2 | TP4 | 说明 |
|---|---|---|---|---|
| attention | +0.09 | +0.49 | +0.76 | 效率 87% / 85% / 70%，BF16 是 87% / 94% / 88%。TP4 每卡只有 1 个 KV head |
| remap_hidden_states | +0.26 | +0.25 | +0.28 | 效率 10–11%，BF16 是 26–30%。要多写 FP8 数据和 scale |
| MoE GEMM | +0.38 | +0.35 | +0.15 | 效率 86–94%，BF16 90–97% |
| QKV/O GEMM（FP8） | +0.02 | +0.15 | +0.16 | 效率 69% / 55% / 39% |
| act+quant | +0.06 | +0.08 | +0.02 | |
| 其他（norm、gather、sample、通信、router） | −0.4 | +0.03 | −0.2 | 和 BF16 基本一样 |
| 合计 | +0.4 | +1.3 | +1.2 | |

### ② 结构问题
这些 kernel 两种格式下时间几乎一样，本身效率也低。大头（MoE GEMM、attention）在 MXFP8 下缩短约 40% 后，它们的占比就变大了：

| kernel | 每个 step（ms） | 效率 |
|---|---|---|
| router（gate + topk） | 0.27 | ~7% |
| norm、RoPE | 0.33–0.47 | 33–46% |
| sample、prepare_inputs | 0.37–0.41 | 没有建模 |
| moe_gather | 0.13–0.23 | 28–71% |
| LM head（GEMM + all-gather） | 0.46–0.54 | 85–92% |
| allreduce（TP2/TP4） | 1.1–1.9 | 65–77% |

MoE GEMM 和 attention 占 decode step 的比例，BF16 是 90% / 84% / 74%，MXFP8 降到 86% / 73% / 59%。

### ③ decode kernel 之外

| | TP1 | TP2 | TP4 |
|---|---|---|---|
| BF16：实测 TPOT − 稳态 decode kernel | 2.31 | 2.65 | 2.66 |
| MXFP8：实测 TPOT − 稳态 decode kernel | 3.07 | 3.21 | 3.52 |
| 实际 / projection 的 prefill 预留 | BF16 0.69，MXFP8 1.10 | BF16 0.84，MXFP8 1.40 | BF16 0.85，MXFP8 1.34 |

“稳态 decode kernel”：profiling 的 kernel 时间做了两处修正，attention 按上下文从约 3558 放大到 4250，MoE 按全程激活专家数缩小。

可能的原因（**推断，未验证**）：
- `cudagraph_mode: FULL_DECODE_ONLY` 只把纯 decode step 放进 graph，带 prefill chunk 的混合 step 还是 eager，有 host 发 kernel 的开销。MXFP8 并发更高（74/70/82，BF16 是 54/64/70），每个 step 平均插入的 prefill 更多；MXFP8 每层的 kernel 也更多。
- FP8 prefill FMHA 的 MFU 只有 65–70%，BF16 是 84–87%。
- 实测开了 eager-sp，kernel_bench 没开，所以 prefill 的通信没有可比数据。

## 4. 能救回多少（粗估）

| | TP1 | TP2 | TP4 |
|---|---|---|---|
| 实测 MXFP8 TPOT | 29.9 | 19.6 | 16.0 |
| ① 修到 BF16 水平 | −0.4 | −1.3 | −1.2 |
| ③ 修到 BF16 水平（估计） | −1.1 | −1.3 | −1.3 |
| 修完后的 TPOT | ~28.4 | ~17.0 | ~13.5 |

② 只能靠让这些小 kernel 本身变快（融合），对 BF16 也有用，这里没有算进去。

优化优先级：
1. FP8 split-KV decode attention（TP4 每卡 1 个 KV head，TP2 每卡 2 个）。
2. MXFP8 的 remap（或把激活量化融合进 remap）。
3. FP8 prefill FMHA（MFU 65–70%）。
4. 小 kernel 和通信的融合：q3f 的 F1/F5/F6（`vllm-xpu-qwen3moe-fusion`），以及 gate+topk、norm+residual 等。按 q3f README 的 kernel 级数据，TP2 约省 0.4 ms/step；TP4 没测过，但这部分 kernel 在 MXFP8 TP4 占 decode step 约 20%。

需要验证 ③ 的话：用 graph 模式加 `TRACE=1 TRACE_SYNC=0` 跑一次 MXFP8 TP4 的实测配置，分开看纯 decode step 和混合 step 的 device 时间和 host 时间。

## 5. 注意事项

- kernel 数据来自 eager 模式下前 120 个 step：上下文偏短，激活专家数偏高。上面已经按线性估算做了修正，但每项仍有约 ±3% 的误差。
- BF16 和 MXFP8 用的并发不同（MXFP8 更高），会影响 prefill 插入的频率。
- “TPOT 比值”是 projection TPOT ÷ 实测 TPOT，趋势和吞吐比值一致，数值略有不同。

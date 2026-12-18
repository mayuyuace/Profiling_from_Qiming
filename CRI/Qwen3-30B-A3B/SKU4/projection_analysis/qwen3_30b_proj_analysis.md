# Qwen3-30B-A3B：实测性能为何高出 projection 115% 以上（CRI SKU4，3500/1500）

## TL;DR

- 所有 >115% 的点，主因都是 **projection 把 MoE 路由按均匀随机建模**（和 235B MXFP4 TP4 的结论相同）。
  - 并发数 54–82、top_k=8 时，均匀路由会激活约 124–127/128 个专家。
  - 按实测并发重新收集，decode 阶段只激活 **53–72 个**。
  - decode 阶段的 MoE 权重读取量因此被高估约 2 倍。
- 按实测激活专家数修正后，“vs. projection”回落到 **94%–108%**。
- `AGGRESSIVE_ATTENTION` 影响很大，但已经设对了，所以**不是**原因：
  - 在 projection 里，`AGGRESSIVE_ATTENTION=1` 表示按 FP8 KV cache 和 FP8 attention 建模。decode 阶段的 attention 受带宽限制，这个开关会让 attention 时间差不多减半，projection 变化 15–45%。
  - 它必须和实际的 `--kv-cache-dtype` 一致，而现在已经一致：BF16 用 BF16 KV（`AGGR=0`），MXFP8 用 `--kv-cache-dtype fp8`（`AGGR=1`）。profiling kernel 里的 `Fp8KVCacheDataType` 可以佐证。
  - 和 235B 不同（那边实际是 FP8 KV，却按 BF16 建模，偏差 −9 个百分点），30B 没有这个不一致。
- MoE GEMM kernel 本身已接近 roofline。例如 BF16 TP1 decode 实测 up+down 为 19.85 ms/step，按实测路由算出的 roofline 是 19.4 ms。
- MXFP8 TP4（C=82）为 107.7%，未超过 115%。原因是 TP4 的 MoE 占比小，而且 step 短，低延迟模式会把效率下调到 0.7。

## 1. 复现 projection

脚本：`LMProj/reference/projection/llama3/main.py`（纯 Python，不需要 GPU）

```bash
# BF16
LOW_LATENCY_ADJUSTMENT=1 AGGRESSIVE_ATTENTION=0 python3 main.py -d criws -e 0.8 -m qwen3-30b \
    -i 3500 -o 1500 -q -b 3500 [-g N -p "N -1"] <C>
# MXFP8
LOW_LATENCY_ADJUSTMENT=1 AGGRESSIVE_ATTENTION=1 python3 main.py -d criws -e 0.8 -m qwen3-30b -f \
    -i 3500 -o 1500 -q -b 3500 [-g N -p "N -1"] <C>
```

| 配置 | C | projection（tok/s） | 实测（tok/s） | vs. proj（复现） | vs. proj（表中） |
|---|---|---|---|---|---|
| BF16 TP1 | 54 | 700.5 | 1126.0 | 160.7% | 161.8% |
| BF16 TP2 | 64 | 1442.2 | 2048.7 | 142.1% | not yet |
| BF16 TP4 | 70 | 2507.7 | 3285.4 | 131.0% | 132.1% |
| MXFP8 TP1 | 74 | 1628.1 | 2295.9 | 141.0% | 140.6% |
| MXFP8 TP2 | 70 | 2593.1 | 3349.8 | 129.2% | 130.1% |
| MXFP8 TP4 | 82 | 4496.9 | 4843.9 | 107.7% | 108.6% |

复现结果和表中数值相差约 1 个百分点，估计是 LMProj 版本有小改动。

## 2. 实测 decode 激活专家数（2026-12-17 重新收集）

收集方式（`collect_activated/`）：
- server 参数与 `model_run.txt` 一致，但为了能打印激活专家数，改为 `--enforce-eager` 并去掉 XPU graph。这只影响速度，不影响路由。
- 并发数与 `proj_vs.md` 一致；random 3500/1500，`--ignore-eos`，不做 warmup，`num_prompts` 为 2×并发数。
- 统计用 `VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=<C>`：只统计 token 数正好等于 C 的 MoE 调用，也就是满并发的纯 decode step。
- 卡和显存比例：TP1 用卡 4；TP2 用卡 6、7；TP4 用卡 4–7，`--gpu-memory-util` 为 0.55，因为卡 5 有其他用户占用显存。降低显存比例只影响 KV cache 容量，不影响路由。
- 所有请求均成功，0 失败。

| 配置 | C | 平均激活专家数 | min–max | 样本数 | 旧数据（kernel_bench，并发不同） |
|---|---|---|---|---|---|
| BF16 TP1 | 54 | **58.39** | 33–99 | 139,440 | 57.7（m=52） |
| BF16 TP2 | 64 | **66.70** | 40–105 | 276,960 | 77.0（m=62） |
| BF16 TP4 | 70 | **72.43** | 46–110 | 552,000 | 72.1（m=68） |
| MXFP8 TP1 | 74 | **53.30** | 30–96 | 137,760 | 63.0（m=72） |
| MXFP8 TP2 | 70 | **56.89** | 30–102 | 276,000 | 59.5（m=74） |
| MXFP8 TP4 | 82 | **57.43** | 35–98 | 547,968 | 59.2（m=72） |

注：多卡时每个 rank 都会打印一次，所以样本数是 TP 倍，但平均值不受影响。

均匀路由下的期望激活专家数为 128·(1−(1−8/128)^C)：

| C | 54 | 64 | 70 | 74 | 82 |
|---|---|---|---|---|---|
| 期望激活专家数 | 124.1 | 125.9 | 126.6 | 126.9 | 127.5 |

## 3. 偏差拆解

方法：设置 `ROUTED_EXPERTS="<P>:512"`，把 decode step 可选的专家池限制为 P。
- P 按上表的实测平均激活数反推。
- 3500 token 的 prefill chunk 不受影响，仍按 128 个专家计算。

| 配置 | 默认 | 实测路由（P） | 路由贡献 | decode MoE（ms/step） | MHA | comm | 效率 |
|---|---|---|---|---|---|---|---|
| BF16 TP1 | 160.7% | **105.9%**（58） | −54.8 个百分点 | 41.2 → 19.4 | 16.7 | 0 | 0.8 |
| BF16 TP2 | 142.1% | **104.1%**（67） | −38.0 个百分点 | 21.2 → 11.3 | 9.9 | 1.0 | 0.8 |
| BF16 TP4 | 131.0% | **107.8%**（72） | −23.2 个百分点 | 10.7 → 6.2 | 5.4 | 1.3 | 0.74 → 0.7 |
| MXFP8 TP1 | 141.0% | **93.9%**（53） | −47.1 个百分点 | 22.1 → 9.3 | 11.4 | 0 | 0.8 |
| MXFP8 TP2 | 129.2% | **95.6%**（57） | −33.6 个百分点 | 11.0 → 5.1 | 5.4 | 0.9 | 0.73 → 0.7 |
| MXFP8 TP4 | 107.7% | **94.2%**（57） | −13.5 个百分点 | 5.7 → 2.6 | 3.2 | 1.2 | 0.7 → 0.6 |

注：MoE、MHA、comm 都是除以效率系数之前的数值；“效率”一列为默认 → 实测路由时的取值。

TP 越大，路由带来的偏差越小：MoE 时间被 TP 切分，而 attention 和 allreduce 的占比上升。另外 step 越短，低延迟模式下调效率越多（降到 0.7 / 0.6），也会抵消一部分路由偏差。这就是 MXFP8 TP4 没有超过 115% 的原因。

### AGGRESSIVE_ATTENTION 交叉验证

这个开关做什么（`proj_llama_v3.py:27-36`）：`AGGRESSIVE_ATTENTION=1` 会设 `kv_int8=1`（KV cache 按 1 字节/元素算）、`mha_compute_fp8=1`（attention 按 FP8 算力算）、`kv_access_rounding=0`（KV 访存不按 block 向上取整）。decode 阶段的 attention 主要受读 KV 的带宽限制，所以这个开关会让 MHA 时间差不多减半（BF16 TP1：16.7 → 8.3 ms/step），projection 变化 15–45%。它必须和实际的 KV 类型一致：

| 配置 | 实际 KV 类型 | 依据 | 应该设 | 表中 projection 用的 |
|---|---|---|---|---|
| BF16 | BF16 | 没有 `--kv-cache-dtype`；`reshape_and_cache` 的类型是 `Fp8KVCacheDataType 0`（auto） | `AGGR=0` | `AGGR=0` ✓ |
| MXFP8 | FP8 | `--kv-cache-dtype fp8`；`Fp8KVCacheDataType 1` | `AGGR=1` | `AGGR=1` ✓ |

反过来设的结果：

| 配置 | 反设 AGGR | 叠加实测路由 |
|---|---|---|
| BF16 TP1（`AGGR=1`） | 138.1% | 83.3% |
| BF16 TP2（`AGGR=1`） | 121.4% | 89.4% |
| BF16 TP4（`AGGR=1`） | 118.1% | 89.1% |
| MXFP8 TP1（`AGGR=0`） | 187.4% | 140.3% |
| MXFP8 TP2（`AGGR=0`） | 153.3% | 131.9% |
| MXFP8 TP4（`AGGR=0`） | 135.4% | 111.2% |

反设之后，结果都会明显偏离 100%，说明默认设置和实际 KV 类型是一致的。

### 剩余 −6% 到 +8% 的来源

- **BF16 偏高（104–108%）**：主要来自 `-e 0.8` 和 `LOW_LATENCY_ADJUSTMENT`。step 时间短时，效率会被自动下调到 0.7，让 projection 偏保守。
- **MXFP8 偏低（94–96%）**：实测有一些小 kernel 比 projection 慢，抵消了效率系数带来的保守。
  - 旧 profiling 显示：remap_hidden_states 约 0.5 ms 对 projection 0.04 ms，gate 和 moe_gemm quant 也偏慢；MXFP8 TP4 的 attn 3.77 ms 对 2.34 ms，allreduce 0.90 ms 对 0.66 ms。
  - MXFP8 的 MoE GEMM 很小，这些固定开销占比更高。

## 4. 建议

1. 30B 及类似小 MoE 模型做 Quick Projection 时，应加上 `ROUTED_EXPERTS`（或用 `-l` 读取真实激活文件）。否则 decode 小 batch 会系统性偏低 25–55 个百分点（TP4 约 13–23 个百分点）。
2. `AGGRESSIVE_ATTENTION` 要和实际的 `--kv-cache-dtype` 保持一致。目前的默认 bat 是正确的。
3. TP4 这类短 step 的点，需要单独评估 `LOW_LATENCY_ADJUSTMENT` 把效率压到 0.6–0.7 是否合理。另外 MXFP8 的 remap、gate、attention 和 allreduce kernel 还有优化空间。

## 附：复现

- projection：`qwen3_30b_proj_repro.py`，只调用 projection 脚本，已填入新的激活专家数。
- 激活专家数收集：`collect_activated/`
  - `run_collect.sh`：收集主脚本
  - `launch_tp2_tp4.sh`：容器内启动 TP2 和 TP4 的脚本
  - `summarize.sh`：计算平均值
  - `logs/`：各配置的 server、client 日志和 `*.avg_activated_experts.log`

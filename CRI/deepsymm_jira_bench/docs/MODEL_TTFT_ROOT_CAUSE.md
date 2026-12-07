# Qwen3-30B-A3B MXFP8：`--enable-eager-sp-fuse-gemm-comms` 的 TTFT 收益分析（实测模型）

- 日期：2026-12-04，容器 `qiming`，4× XPU（CRI，卡间 PCIe）
- 模型：`intel-ai/Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound`，48 层
- DeepSymm：当前仓库版本（push 环 + eager 优化 + inference tensor 修复），venv 中已安装同一版本
- 服务端命令和你的完全一致，只增加了 `--profiler-config`（不开 profile 时不影响结果）。客户端：input 3500、output 1500、并发 68、400 个请求，request-rate inf
- 脚本和原始数据：`/mnt/disk1/qiming/ds_opt/model_runs/`（`serve.sh`、`client.sh`、`profile_one.sh`、`breakdown.py`、`gaps.py`，以及各次运行的目录）
- 测试结束后，所有模型进程都已关闭，8231 端口已释放

## 0. 结论

1. **融合确实有收益，而且 TP2 和 TP4 都有，但收益不大。原因在于这个开关能影响的部分只占 prefill step 的约 1/4。** 按中位数 TTFT 计算，TP2 快 12%，TP4 快 6%。
2. **均值 TTFT 噪声很大，不适合用来比较。** 同一个配置重复跑 3 次，均值相差 ±3%：你测的 TP2 基线是 978ms，我测的是 859–891ms。均值主要由开头 68 个请求同时到达时的排队决定（P99 约 5.3s）。中位数很稳定（±1%），建议以中位数为准，或者每个配置至少跑 3 次。
3. **收益受限的根因有两个：**
   - **(a) 能省的部分本来就少。** TP4 下，每个 prefill step 中线性层的通信约 20ms，GEMM 约 4ms，而整个 step 约 100ms。这两类通信都受 PCIe 带宽限制，而且在这个硬件上 GEMM 和 copy 无法真正并行，所以融合实际能省的只有两项：AG 改传 fp8 后字节数减半，以及藏住一部分 GEMM 时间。RS 两边传的都是 BF16，字节数一样，没有收益。
   - **(b) eager 下的 prefill 已经部分受 host 限制。** 每个 step 有约 25ms 的 GPU 空闲，分散成上千个小于 1ms 的小空隙，说明 GPU 一直在等 host 发射下一个 kernel。而融合路径每个 op 的 host 开销约 205µs，vLLM 不融合路径只有 80–175µs。GPU 上省下的时间，有一大部分被多出来的 host 时间抵消了。TP4 每张卡上的 GPU 工作量更少，更容易受 host 限制，所以收益比 TP2 小。

## 1. 实测数据

### 1.1 压测（3500/1500，并发 68，400 个请求），每个配置跑 3 次

| | Mean TTFT（3 次） | 平均 | **Median TTFT（3 次）** | **平均** | Mean TPOT |
|---|---|---|---|---|---|
| TP2 不融合 | 859 / 891 / 872 | 874 | 431 / 435 / 433 | **433** | 19.6 |
| TP2 融合 | 781 / 816 / 790 | 796（−8.9%） | 380 / 381 / 380 | **380（−12.2%）** | 19.0（−3%） |
| TP4 不融合 | 825 / 846 / 799 | 823 | 390 / 391 / 386 | **389** | 14.2 |
| TP4 融合 | 807 / 782 / 762 | 784（−4.8%） | 380 / 360 / 360 | **367（−5.7%）** | 14.1（−0.6%） |

均值的波动在 ±3% 左右，中位数在 ±1% 以内。你之前看到的"TP4 只快 1.7%"，大部分是均值的噪声造成的。

### 1.2 单请求 prefill（3490 token，output 1，并发 1，30 次）：基本等于一个 prefill step 的耗时

| | 不融合 | 融合 | 差值 |
|---|---|---|---|
| TP2 | 101.4ms | 103.0ms | **+1.6ms（融合略慢）** |
| TP4 | 103.6ms | 98.6ms | −5.0ms（−4.8%） |

TP2 单独跑一个 prefill step 时，融合不但没变快，还略慢。这正是"host 受限"的直接证据，见第 3 节。

## 2. 一个 prefill step 的 GPU 时间构成（profile，rank 0，48 层合计）

| 类别 | TP4 不融合 | TP4 融合 | TP2 不融合 | TP2 融合 |
|---|---|---|---|---|
| 线性层通信：XCCL AG + RS | 9.9 + 10.4 = **20.3ms** | — | 6.4–6.9 + 7.6–7.8 ≈ **14.3ms** | — |
| 线性层通信：DeepSymm push copy | — | **21.3ms**（含 AG 和 RS） | — | **9.4ms** |
| 线性层 GEMM | 4.0ms | 4.0ms | 7.4ms | 7.4–7.9ms |
| MoE dispatch + combine | 约 22–26ms | 约 22ms | 约 17–22ms | 约 17–25ms |
| MoE grouped GEMM | 13.7ms | 13.7ms | 20.5ms | 20.3ms |
| attention | 3.2ms | 3.2ms | 6.2ms | 6.2ms |

注意：
- TP4 融合的 push copy 合计 21.3ms，和 XCCL 的 20.3ms 差不多。这是因为 TP4 下 RS 要推 3 份 BF16 partial，字节数和 XCCL 一样；AG 虽然字节数减半，但 copy 次数多。
- profiler 会拖慢 host，profile 里一个 step 跨度 160–190ms，而不开 profiler 时约 100ms。所以表里只比较各类 kernel 的耗时，不比较 step 总时长。

**这个开关能影响的只有"线性层通信 + 线性层 GEMM"两项：TP4 约 24ms，TP2 约 22ms，占一个 step 的 1/4 左右。** 再加上通信受带宽限制、GEMM 和 copy 无法并行，每个 step 实际只能省下 5–9ms，和单算子测试的预测一致。

## 3. host 开销：为什么 GPU 上省下的时间没有完全体现出来

### 3.1 prefill step 已经部分受 host 限制

- 一个 prefill step 的 GPU kernel 合计约 74–78ms，但单请求实测约 100ms。剩下约 25ms，GPU 在等 host。
- 从 profile 看，GPU 空闲时间几乎都是上千个小于 1ms 的小空隙（`gaps.py`）。这是 host 发射跟不上的典型表现，而不是某一处长时间卡住。

### 3.2 融合路径的 host 开销约是 vLLM 路径的 2 倍（单算子实测，每次调用）

| | vLLM：AG / RS | 融合：AG / RS | 每层多出的 host 时间 | ×48 层 = 每个 step 多出 | 每个 step 省下的 GPU 时间 |
|---|---|---|---|---|---|
| TP2 | 117 / 79µs | 209 / 217µs | +230µs | **+11ms** | 约 −9ms |
| TP4 | 174 / 99µs | 204 / 206µs | +137µs | **+6.6ms** | 约 −7ms |

据此可以解释观察到的现象：

| 场景 | 解释 |
|---|---|
| TP2 单请求 | 3490 token 的 step 里 GPU 工作量较少，host 是瓶颈。多出的 11ms host 时间超过了省下的 9ms GPU 时间，所以融合略慢（+1.6ms）。 |
| TP2 压测 | 每个 step 是 4096 token 的 prefill，加上约 60 个 decode 请求的 attention，GPU 工作量更大，变成 GPU 受限，GPU 上省下的时间能体现出来。中位数 TTFT 快 12%，TPOT 也快 3%（因为混合 step 变快了）。 |
| TP4 | 每张卡的 GPU 工作量只有 TP2 的一半，即使在压测下也比较容易受 host 限制。省下的 7ms GPU 时间被多出的 6.6ms host 时间抵消掉大半，最终中位数 TTFT 快约 6%，TPOT 基本不变。 |

### 3.3 融合路径的 host 开销花在哪里（每次调用约 205µs）

- `_scaled_mm_v2`：约 32µs（B scale 转置缓存后）。vLLM 的 `fp8_gemm` 只要约 17µs。
- symm-mem barrier：每次 host 约 17µs，每次调用 2 个。
- D2D copy：每次约 4µs。AG 每次调用 8 次（数据和 scale 分开拷），RS 3 次。
- stream/event 操作：约 6µs 一次。
- DeepSymm 的 Python dispatch：每次调用都要读 env、检查 fallback、cross-NIC、native op、cross-UPI、scale mode 等，合计数十 µs。
- 量化（vLLM 侧）：约 15–20µs。两条路径都有。

## 4. 建议

### 4.1 测试方法

- 用**中位数 TTFT**（或 P50/P90）比较；每个配置至少跑 3 次。均值受开头排队影响太大，±3% 以内的差别看不出来。
- 想单独看 prefill 本身的性能，用单请求 TTFT（input 3500、output 1、并发 1），噪声小于 1%。

### 4.2 进一步优化融合路径（只改 DeepSymm，目标是 host 开销不超过 vLLM 路径）

以下为估算，尚未实现：

| 方向 | 预计每次调用省下的 host 时间 |
|---|---|
| 给 dispatch 加快速路径：按 (shape, dtype, group, recipe) 缓存走哪条路径的判断，命中后直接调用 push 实现，跳过 env 读取和各种检查 | 30–50µs |
| 缓存 workspace 的 buffer 视图和 stream/event 对象，不再每次调用 `get_buffer`、`new_empty` | 约 10µs |
| 如果检测到 vLLM 注册了 `torch.ops._xpu_C.fp8_gemm`，MXFP8 的 GEMM 就改用它。B scale 的 `[K/32, N]` 布局可以直接用现有的转置缓存。它在小 M 下 GPU 时间也更短（M=1024 时快 2.6 倍） | 15–25µs |
| 减少 barrier：用双缓冲交替使用 workspace，让上一次调用的"到齐 barrier"兼任下一次调用的"开始 barrier"，每次调用只剩 1 个 | 约 17µs |
| AG 数据和 scale 合并成一次 copy：需要量化直接输出到一块连续 buffer，涉及 vLLM 侧配合 | 约 16µs |

做完前 4 项后，每次调用的 host 开销预计能从约 205µs 降到约 100–120µs，和 vLLM 路径相当。到那时 GPU 上省下的 7–9ms 就能完整体现出来，按比例估计 TP4 的中位数 TTFT 收益可以从约 6% 提高到约 8–10%。

### 4.3 收益更大的方向（不在这个开关的范围内）

- TP4 下，MoE 的 dispatch + combine 每个 step 约 22–26ms，比线性层通信还多。`../REPORT.md` 里已有的 WG 调参之外，这部分值得继续优化。
- 每个 step 约 25ms 的 host 受限空闲是全模型共有的问题，不只是线性层。eager-SP 因为 DeepSymm 用 host 侧 barrier 和 iteration tag，被排除在 graph 之外（见 `vllm/platforms/xpu.py: _keep_eager_sp_out_of_cudagraphs`）。如果 MoE 的同步也能改成纯 device 侧，SP 的 prefill step 就有可能放进 graph，从根本上消除 host 开销。

## 5. 复现

```bash
# 在容器内执行
cd /mnt/disk1/qiming/ds_opt/model_runs
bash serve.sh 4 1 <tag>                 # TP4，融合开启（第二个参数为 0 则关闭）
bash client.sh <tag> single 3500 1 1 30   # 单请求 prefill
bash profile_one.sh                       # 抓一个 prefill 的 profile，输出到 <tag>/profile
bash client.sh <tag> load 3500 1500 68 400
bash stop.sh <tag>                        # 关闭服务和所有 worker
python3 breakdown.py <tagA>/profile/*rank0.*.json <tagB>/profile/*rank0.*.json
python3 gaps.py <tag>/profile/*rank0.*.json
```

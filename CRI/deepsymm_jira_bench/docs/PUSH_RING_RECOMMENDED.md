# DeepSymm MXFP8 async-TP：push 环优化与推荐配置（按 eager 优化）

- 日期：2026-12-04，容器 `qiming`，4× XPU（CRI，卡间 PCIe），`uv_envs/qiming_2969`
- 改动：`/mnt/disk1/qiming/deepsymm/deep_symm/async_tp/__init__.py`（基于 `a6a4deb`，+284 行，未提交）。只改了 Python，vLLM 不用改，也不需要编译。
- 背景分析见 `../REPORT.md`；测试脚本和 trace 在 `/mnt/disk1/qiming/ds_opt/`。

> **修订说明**：上一版按 graph 模式（只看 device time）优化，但 vLLM 的 eager-SP 只在 eager 下运行：`cudagraph_mode=FULL_DECODE_ONLY`，并且 `_keep_eager_sp_out_of_cudagraphs` 会把 SP 步骤挡在 graph 外。上一版每次调用发射 4 次 `_scaled_mm_v2` 和多组 signal/event，host 开销过大，所以 TTFT 变慢。本版改为**按 eager 的实际耗时优化**，上一版已被替换。

## 1. 结果

Eager 连续调用，取各 rank 的最大值，µs。shape 为 M=4096，Qwen3-30B-A3B 的 qkv（AG）和 o_proj（RS）：

| TP | 操作 | vLLM 不融合 | DeepSymm 原版 | 上一版（graph 优化） | **本版** | 本版 vs vLLM |
|---|---|---|---|---|---|---|
| 2 | AG+GEMM | 290 | 285 | 286 | **196** | 快 32% |
| 2 | GEMM+RS | 269 | 312 | 485 | **241** | 快 10% |
| 4 | AG+GEMM | 315 | 419 | 464 | **203** | 快 35% |
| 4 | GEMM+RS | 317 | 424 | 524 | **309** | 快 3% |

- 参考：本版在 graph 模式下（纯 device time）分别为 147 / 236 / 184 / 303。eager 和 graph 很接近，说明 host 已经不是瓶颈。
- 设 `ASYNC_TP_PUSH_AG=0 ASYNC_TP_PUSH_RS=0` 会退回原来的流水线，eager 下为 244 / 308 / 369 / 387。这比原版快，是因为下面第 2 节第 4、5 条的通用优化对原流水线同样生效。
- 正确性：
  - DeepSymm 自带的 scaled AG/RS 测试在 TP2/TP4 下全部通过，覆盖 tensor/row/block/mxfp8/mxfp4、sharded/replicated、`return_A`，共 50 项。
  - AG/RS 交替调用、尺寸变化（检查 workspace 复用）的压力测试，TP2/TP4 各 200 轮：AG 每次都与 `_plain_*` 参考实现逐位一致，RS 的相对误差都小于 1%。
- **以上都是单个算子的结果。TTFT 还需要你用整个模型重新验证。**

## 2. 改了什么

只有当前提条件满足时才走新路径，否则沿用原实现：
- AG：`gather_dim=0`、A 和 scale 都是 2D、scale 按行切分（MXFP8 属于这种）、`return_A=False`。
- RS：A 是 2D、按第 0 维 scatter、reduce 是 sum/avg、不是 128x128 block scale。

设计依据（实测）：
- 在 eager 下，`_scaled_mm_v2` 每次调用的 host 时间约 32–40µs，比 M=1024 的 GEMM 本身的 GPU 时间（约 14µs）还长。所以 **GEMM 调用次数基本决定了总耗时**。
- PCIe 上推（写对端）比拉（读对端）快，所有 rank 同时拉会冲突。TP4 下 3×4MB：拉 383µs，推 238µs。
- **只要有 D2D copy 在跑，GEMM 就不会开始；但 GEMM 先开始的话，copy 可以和它并行。** 所以要让 GEMM 先发出去，copy 才能和它重叠；把 GEMM 切成小块逐块等数据，GPU 上省不了多少，host 开销却成倍增加。

具体改动：
1. **AG（push）**：每个 rank 把 scale 和数据推到所有对端 workspace 的对应位置。
   - `single` 模式（TP4 默认）：本地 shard 也拷进去，最后只做 1 次完整 GEMM。
   - `split` 模式（TP2 默认）：先发本地 GEMM，让 push 和它重叠，然后用一次 GEMM 算完所有远端行。
2. **RS（push）**：对端行的 partial 推到对端的 slot，本地行在收到后 `add_`，去掉了原来的 `stacked_partials` 和约 50µs 的 `torch.sum`。
   - `split` 模式（TP2 默认）：先算对端的行，开始推，再发本地 GEMM 与 push 重叠。
   - `single` 模式（TP4 默认）：1 次 GEMM 算完。
3. **同步方式**：开头一个 barrier，保证对端已用完 workspace；所有 push 排在后台 stream 上；计算 stream 等它完成后再做一个 barrier，表示数据全部到齐。不再使用每步的 signal 和 event，host 开销更低。
4. **通用优化：B scale 转置缓存**（对所有调用 `_scaled_mm` 的路径都生效，只针对 `BlockWise1x32`）。`_scaled_mm_v2` 每次调用都会在内部把 B 的 scale 转成 `[K/32, N]` 连续布局，一次 clone 加一个 kernel。现在按 tensor 缓存转好的布局，用 weakref 校验，source 释放时自动清掉条目。每次 GEMM 的 host 时间从 40.5µs 降到 31.9µs，结果逐位一致。
5. **通用优化：dispatch 日志**。原来的 `_log_async_tp_path` 在 INFO 关闭时也会格式化字符串，每次调用约 10µs，现在直接返回。

## 3. 新增 env

| env | 默认值 | 作用 |
|---|---|---|
| `ASYNC_TP_PUSH_AG` | `1` | 设为 `0` 时 AG 退回原来的 pull 流水线 |
| `ASYNC_TP_PUSH_RS` | `1` | 设为 `0` 时 RS 退回原实现 |
| `ASYNC_TP_PUSH_AG_GEMM` | `auto`（TP2 用 `split`，其他用 `single`） | 实测 eager：TP2 split 197 / single 202；TP4 split 279 / single 207 |
| `ASYNC_TP_PUSH_RS_GEMM` | `auto`（TP2 用 `split`，其他用 `single`） | 实测 eager：TP2 split 241 / single 271；TP4 split 307 / single 308 |

默认值就是实测最优，一般不用设。

## 4. 推荐配置

### 线性层（`--enable-eager-sp-fuse-gemm-comms`）

| 场景 | 推荐 | env |
|---|---|---|
| MXFP8 TP2/TP4 | **开启融合** | 用默认值，不需要设置 |
| BF16 TP2 | 开启 | `ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push`（出自 REPORT.md，本次没有改 BF16） |
| BF16 TP4 | 开启 | `ASYNC_TP_CROSS_UPI_AG=1 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push`（同上） |

**跑 MXFP8 时不要设 `ASYNC_TP_CROSS_UPI_*`**：设了之后会先走 cross-UPI 分支，绕过新的 push 路径。

### MoE（本次没有改，出自 REPORT.md）

| 场景 | dispatch | combine |
|---|---|---|
| MXFP8 TP2/TP4 | 默认 pull（**不要**设 staged 或 push），TP2 可加 `RING_ALLGATHER_PERMUTE_PULL_MAX_WG=96` | `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96`（TP2 也可以用 128） |
| BF16 TP2/TP4 | `FUSION_RING_DISPATCH=0` | `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96` |

### 示例命令（MXFP8；和你现在用的命令相同，env 不需要变）

```bash
# TP4
RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96 VLLM_PLUGINS="" VLLM_XPU_SUPPORT_FP8_QUERY=1 VLLM_XPU_ENABLE_XPU_GRAPH=1 \
VLLM_USE_BREAKABLE_CUDAGRAPH=1 VLLM_XPU_USE_CUSTOM_MODEL=1 VLLM_USE_V2_MODEL_RUNNER=1 VLLM_ALLOW_LONG_MAX_MODEL_LEN=1 \
python3 -m vllm.entrypoints.openai.api_server --model $model ... -tp 4 --enable-eager-sp --eager-sp-threshold 512 \
  --enable-eager-sp-fuse-gemm-comms --compilation-config '{"mode":0, "cudagraph_mode": "FULL_DECODE_ONLY"}'

# TP2
RING_ALLGATHER_PERMUTE_PULL_MAX_WG=96 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=128 ... -tp 2 ...（其余同上）
```

## 5. 生效方式和复现

- vLLM 加载的是 venv 里安装好的副本 `uv_envs/qiming_2969/lib/python3.12/site-packages/deep_symm`。**需要重新安装 deepsymm**，或者只把 `deep_symm/async_tp/__init__.py` 拷进那个副本（只改了这一个文件，不需要编译）。确认方法：`grep -c ASYNC_TP_PUSH_AG_GEMM <site-packages>/deep_symm/async_tp/__init__.py`，结果应该是 1。
- 性能对比：`bash /mnt/disk1/qiming/ds_opt/run.sh <2|4> <tag> --paths vllm,ds_fused_eager,ds_fused`（`PYTHONPATH` 指向 `/mnt/disk1/qiming/ds_opt` 里的拷贝，和仓库里的版本逐字节一致）
- 单元测试：`bash /mnt/disk1/qiming/ds_opt/run_unit_tests.sh`
- 压力测试：`mpirun -n <2|4> python /mnt/disk1/qiming/ds_opt/stress.py`
- 如果 TTFT 仍然不如预期，可以单独关掉某一路来定位：`ASYNC_TP_PUSH_AG=0` 或 `ASYNC_TP_PUSH_RS=0`。

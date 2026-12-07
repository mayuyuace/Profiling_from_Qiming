# DeepSymm SP 优化工作记录（截至 2026-12-04）

本文汇总到目前为止的环境、方法、数据、结论和待办，下次直接从这里继续。文档索引见上级目录的 `README.md`，相关文档：
- `../REPORT.md`：最初的三方对比，问题的起点
- `PUSH_RING_RECOMMENDED.md`：DeepSymm push 环的改动说明和推荐配置
- `MODEL_TTFT_ROOT_CAUSE.md`：在模型上实测的 TTFT 根因分析
- `SP_DEVICE_VS_E2E.md`：device time 与 b2b / e2e 对比
- `DEVICE_TIME_PLAN.md`：device time 下一步计划与方向 A（o_proj all-to-all）的验证和实现

---

## 1. 环境

| 项 | 值 |
|---|---|
| 机器 | 4× Intel XPU（CRI，device 0x674f），卡间 PCIe，链路实测约 50 GB/s；所有 GPU 都挂在 NUMA node0 |
| 容器 | `docker exec -it qiming bash -l`。必须用 login shell（`bash -lc`），否则找不到 `libccl.so.2` |
| Python 环境 | `source /mnt/disk1/qiming/Profiling_from_Qiming/CRI/deepsymm_jira_bench/env.sh`（会激活 `uv_envs/qiming_2969` 并设置代理和 `OMPI_ALLOW_RUN_AS_ROOT`） |
| torch / vLLM | torch `2.16.0a0+gite670ef4`，vllm-xpu `/mnt/disk1/qiming/vllm-xpu`（`651b9c45ed`） |
| DeepSymm 仓库 | `/mnt/disk1/qiming/deepsymm`，基于 `a6a4deb`。**`deep_symm/async_tp/__init__.py` 有未提交的修改**（见第 3 节） |
| DeepSymm 安装副本 | `uv_envs/qiming_2969/lib/python3.12/site-packages/deep_symm`，vLLM 实际加载的是它。**当前与仓库版本一致**（包含 push 环和 inference tensor 修复） |
| 实验目录 | `/mnt/disk1/qiming/ds_opt/`：DeepSymm 的测试拷贝（`deep_symm/`，和仓库版本逐字节一致）、单算子测试、微测试、模型测试脚本 |
| 模型 | `intel-ai/Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound`（在 HF cache 里）。48 层，hidden 2048，qkv 输出 5120，o_proj 输入 4096 |
| 注意 | 仓库里的 `deep_symm/async_tp/__init__.py` 对普通用户只读，要通过容器内的 root 去改（`docker exec qiming cp ...`） |

### 服务端命令（用户基准）

```bash
# TP4（TP2：-tp 2，env 改为 RING_ALLGATHER_PERMUTE_PULL_MAX_WG=96 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=128）
RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96 VLLM_PLUGINS="" VLLM_XPU_SUPPORT_FP8_QUERY=1 VLLM_XPU_ENABLE_XPU_GRAPH=1 \
VLLM_USE_BREAKABLE_CUDAGRAPH=1 VLLM_XPU_USE_CUSTOM_MODEL=1 VLLM_USE_V2_MODEL_RUNNER=1 VLLM_ALLOW_LONG_MAX_MODEL_LEN=1 \
python3 -m vllm.entrypoints.openai.api_server --model $model --port 8231 --host 0.0.0.0 --trust-remote-code \
  --gpu-memory-util=0.9 --no-enable-prefix-caching --max-num-batched-tokens=4096 --max-model-len=8192 --block-size 64 \
  --max-num-seqs 128 --kv-cache-dtype fp8 --attention-backend XPU_ATTN -tp 4 \
  --enable-eager-sp --eager-sp-threshold 512 [--enable-eager-sp-fuse-gemm-comms] \
  --compilation-config '{"mode":0, "cudagraph_mode": "FULL_DECODE_ONLY"}'
# 客户端：bench serve，random 数据集，input 3500，output 1500，max_concurrency 68，num_prompts 400，request-rate inf
```

**关键事实：eager-SP 的 prefill 不进 graph。** `cudagraph_mode` 是 `FULL_DECODE_ONLY`，而且 `vllm/platforms/xpu.py: _keep_eager_sp_out_of_cudagraphs` 会把 SP 步骤挡在 graph 外。原因是 moe_tp 用 host 侧 barrier 和 iteration tag 做同步。所以 SP 路径上的一切都以 eager 方式运行，host 开销是一等公民。

---

## 2. 工具和脚本（`/mnt/disk1/qiming/ds_opt/`）

| 文件 | 用途 |
|---|---|
| `bench_dev.py` + `run.sh <np> <tag> [args]` | 线性层单算子对比：`vllm`（XCCL + `fp8_gemm`）、`ds_fused`（graph 回放，纯 GPU 时间）、`ds_fused_eager`（eager 连续调用）。参数：`--m` 指定多个 M；`--skew-mode all/one --skew-us` 注入 rank 间延迟；`--profile`；`HOSTLOG=1` 输出每个 rank 的 host 时间。结果追加到 `results.jsonl` |
| `run_unit_tests.sh` | DeepSymm 自带的 scaled AG/RS 测试，TP2/TP4，共 50 项，日志在 `unit_tests.log` |
| `stress.py` | AG/RS 交替调用、尺寸变化的压力测试，每次和 `_plain_*` 参考实现对比。`INFER=1` 时在 inference_mode 下运行 |
| `p2p_micro.py` | P2P 带宽：串行或并发的 pull/push、kernel 读远端内存、本地 add/sum |
| `overlap_micro.py` | GEMM 和 copy 能否并行（graph 下测），并对比 aten 和 vLLM 的 GEMM |
| `host_micro.py`、`barrier_micro.py`、`host_prof.py` | 各个 op 的 host 发射成本、barrier/signal 的 host 成本、融合 op 的 cProfile |
| `csrc/p2p_copy.sycl` + `csrc/ds_opt_ext.py` | 实验用的少 workgroup P2P copy kernel，可选 GRF 128/256，JIT 编译。**最终没有采用** |
| `model_runs/serve.sh <tp> <fuse:0/1> <tag>` | 用用户的参数启动服务（附带 XPU-only 的 profiler 配置），等待就绪 |
| `model_runs/client.sh <tag> <name> <in> <out> <conc> <n>` | 运行 bench serve，打印 TTFT/TPOT |
| `model_runs/profile_one.sh` | 对单个 3490-token 的 prefill 抓 profile |
| `model_runs/stop.sh <tag>` | 关闭服务和所有 worker。**每次跑完都要执行** |
| `model_runs/breakdown.py`、`gaps.py` | 按类别拆分 prefill step 的 GPU 时间；统计 GPU 空闲小空隙 |
| `model_runs/<tp>_<fuse|nofuse>[_rep]/` | 各次模型运行的日志、bench 结果 json、profile |

---

## 3. DeepSymm 的修改（仓库中未提交，`deep_symm/async_tp/__init__.py`，约 +290 行）

只对满足条件的 MXFP8 类调用生效，其他情况沿用原路径：
- AG：`gather_dim=0`，A 和 scale 都是 2D，scale 按行切分，`return_A=False`
- RS：A 是 2D，按第 0 维 scatter，reduce 是 sum/avg，不是 128x128 block scale

1. **push 环 AG**（`_push_all_gather_scaled_matmul`）：每个 rank 把 scale 和数据推到所有对端 workspace 的对应位置（数据区和 scale 区各自按 rank 连续排列），然后做一次 barrier 确认全部到齐。
   - `single` 模式：本地 shard 也拷进 workspace，最后只做 1 次完整 GEMM。
   - `split` 模式：先发本地 GEMM，让 push 和它重叠，然后用 1–2 次 GEMM 算完远端行。
2. **push 环 RS**（`_push_scaled_matmul_reduce_scatter`）：对端行的 partial 推到对端 slot，本地行在收到后 `add_`；去掉了原来的 `stacked_partials` 和 `torch.sum`。
   - `split` 模式：先算对端行，再算本地行，让本地 GEMM 和 push 重叠。
3. **`_PushRing`**：开头一个 barrier（保证对端已经用完 workspace），所有 copy 排在 backend stream 上，`landed()` 让计算 stream 等它们完成后再做一次 barrier。每个 step 不再用 signal 和 event，结尾也不再单独 barrier。
4. **`_scale_b_kn_major`**（对所有走 `_scaled_mm` + `BlockWise1x32` 的路径都生效）：B scale 的转置布局按 tensor 缓存，用 weakref 校验，source 释放时自动清掉条目；对 inference tensor 不检查版本号（`_tensor_version`）。省掉 aten 每次调用都做的 clone 和一个额外 kernel，结果逐位一致。
5. **`_log_async_tp_path`**：INFO 关闭时直接返回，每次调用省约 10µs。

新增的 env：
- `ASYNC_TP_PUSH_AG` / `ASYNC_TP_PUSH_RS`：默认 1，设为 0 时退回原实现。
- `ASYNC_TP_PUSH_AG_GEMM` / `ASYNC_TP_PUSH_RS_GEMM`：`auto` / `single` / `split`。`auto` 时 TP2 用 split，其他用 single。

验证：
- 50 项单元测试全部通过。
- 压力测试 TP2/TP4 各 200 轮，在 inference_mode 下也跑过：AG 和参考实现逐位一致，RS 相对误差小于 1%。

---

## 4. 数据

### 4.1 线性层单算子（M=4096，µs）

| TP | op | vLLM（eager） | DeepSymm 原版 eager | **现版 eager** | 现版 graph（纯 GPU 时间） |
|---|---|---|---|---|---|
| 2 | AG | 290 | 285 | **196** | 147 |
| 2 | RS | 269 | 312 | **241** | 236 |
| 4 | AG | 315 | 419 | **203** | 184 |
| 4 | RS | 317 | 424 | **309** | 303 |

### 4.2 不同 M（eager，µs）：融合路径有约 200µs 的固定 host 下限

| TP | op | M | vLLM | 融合 eager | 融合 graph |
|---|---|---|---|---|---|
| 2 | AG | 1024 / 2048 / 3072 / 4096 | 122 / 140 / 220 / 286 | 193 / 196 / 199 / 205 | 50 / 81 / 113 / 147 |
| 2 | RS | 1024 / 2048 / 3072 / 4096 | 81 / 151 / 199 / 268 | 209 / 208 / 206 / 241 | 67 / 118 / 172 / 236 |
| 4 | AG | 2048 / 2560 / 3072 / 4096 | 183 / 206 / 240 / 317 | 201 / 201 / 209 / 212 | 106 / 129 / 146 / 184 |
| 4 | RS | 2048 / 2560 / 3072 / 4096 | 184 / 200 / 236 / 314 | 197 / 202 / 234 / 308 | 159 / 193 / 227 / 302 |

eager 下的盈亏点：TP2 约 M≈3000，TP4 约 M≈2600。graph 下融合在所有 M 都更快。

### 4.3 每次调用的 host 开销（µs）

| | vLLM：AG / RS | 融合：AG / RS |
|---|---|---|
| TP2 | 117 / 79 | 209 / 217 |
| TP4 | 174 / 99 | 204 / 206 |

单个 op 的 host 成本：`_scaled_mm_v2` 约 32–40；vLLM `fp8_gemm` 约 17；symm barrier 约 17；put+wait signal 约 12；D2D copy 约 4；`wait_stream` 约 6；event 约 3。

### 4.4 硬件特性（微测试）

- **PCIe P2P**：单链路约 50 GB/s。TP4 下所有 rank 同时拉会冲突：3×4MB 串行拉 383µs，环形串行推 238µs；并发 push 也会变慢。用 kernel 直接读远端内存和 copy 一样慢。
- **D2D copy 在不同 stream 之间也是串行执行的。**
- **只要有 D2D copy 在跑，GEMM 就不会开始；但 GEMM 先开始的话，copy 可以和它并行。** 这对 L0 blit 和自定义的少 workgroup kernel（GRF 128/256）都一样，`_scaled_mm_v2` 和 grouped GEMM 都受影响。vLLM 的 `fp8_gemm` 可以和 copy 并行，但它自己会慢 1.5–2.5 倍，总时间几乎不变。
- Level Zero 的 copy engine 相关 env（`UR_L0_USE_COPY_ENGINE_FOR_D2D_COPY` 等）在 graph 下没有效果。
- rank 不同步测试：随机一个 rank 延迟 10–100µs，并没有比所有 rank 一起延迟更慢，多出来的 barrier 不会放大不同步。
- 有一个**未定位的间歇性慢模式**：TP4 AG 的 eager 耗时偶尔翻倍到约 480µs，约 30 次运行里出现 3 次，之后 16 次专门复现都没有出现。

### 4.5 模型实测（TP2/TP4，融合关 vs 开）

压测（3500/1500，并发 68，400 个请求，每个配置 3 次）：

| | Mean TTFT | Median TTFT | TPOT |
|---|---|---|---|
| TP2 不融合 | 859 / 891 / 872，平均 874 | 431 / 435 / 433，平均 433 | 19.6 |
| TP2 融合 | 781 / 816 / 790，平均 796（−8.9%） | 380 / 381 / 380，平均 **380（−12.2%）** | 19.0 |
| TP4 不融合 | 825 / 846 / 799，平均 823 | 390 / 391 / 386，平均 389 | 14.2 |
| TP4 融合 | 807 / 782 / 762，平均 784（−4.8%） | 380 / 360 / 360，平均 **367（−5.7%）** | 14.1 |

单请求 prefill（3490 token）：TP2 101.4 → 103.0ms（融合略慢），TP4 103.6 → 98.6ms。

一个 prefill step 的 GPU 时间（TP4，rank 0，48 层合计）：
- 线性层通信：XCCL 20.3ms，融合后的 push copy 21.3ms
- 线性层 GEMM：4.0ms
- MoE dispatch + combine：约 22–26ms
- MoE grouped GEMM：13.7ms
- attention：3.2ms
- step 的 GPU kernel 合计约 74–78ms，而 step 实际约 100ms：**约 25ms 的 GPU 空闲，由上千个小于 1ms 的空隙组成，属于 host 受限。**

---

## 5. 结论

1. 融合线性层（`--enable-eager-sp-fuse-gemm-comms`）在模型里**确实有收益**：中位数 TTFT 在 TP2 下快 12%，TP4 下快 6%。均值 TTFT 噪声在 ±3% 左右，同一配置的基线在 859 到 978ms 之间。**以后都用中位数 TTFT，每个配置至少跑 3 次。**
2. 收益受限的根因：
   - (a) 这个开关只能影响线性层的通信和 GEMM，约占 step 的 1/4。通信受 PCIe 带宽限制，GEMM 又无法和 copy 并行，实际只能省下 AG fp8 字节减半带来的部分，加上一点 GEMM 时间。
   - (b) eager prefill 本身已经部分受 host 限制，而融合路径的 host 开销约是 vLLM 路径的 2 倍，抵消了 GPU 上的一部分收益。TP4 每张卡的 GPU 工作量更少，受影响更大。
3. 第一版 push 环是按 graph（只看 GPU 时间）优化的，在 eager 下反而让 TTFT 变慢。后来改为按 eager 优化：减少 GEMM 次数、合并同步，才变成正收益。**以后优化 SP 路径时，必须同时看 eager 的总耗时和 host 开销。**

---

## 6. 待办（按建议顺序）

| # | 项 | 预计收益（TP4，每个 step 约 100ms） | 改动位置 | 说明 |
|---|---|---|---|---|
| 1 | 调参：`--max-num-batched-tokens`（如 8192）、`--eager-sp-threshold`（如 768/1024） | 几个百分点 | 不改代码 | 用中位数 TTFT 和 TPOT 权衡，各跑 3 次；可以直接用 `model_runs/` 的脚本 |
| 2 | moe_tp dispatch/combine 改为环形 push，或调整拉取顺序 | 5–9ms | DeepSymm（`csrc/modules/moe_tp`） | 现在用的是 pull kernel，TP4 下可能有拉取冲突；combine 每层约 300µs（下限约 240），dispatch 每层约 175–250µs（下限约 120） |
| 3 | 降低融合线性层的 host 开销 | 3–5ms | DeepSymm | 缓存 dispatch 路径判断和 workspace 视图；检测到 vLLM `fp8_gemm` 就改用它；双缓冲让 barrier 从 2 个减到 1 个。目标是每次调用约 110µs |
| 4 | 让 SP 的 prefill 进 graph | **15–25ms（最大）** | DeepSymm moe_tp + vLLM | moe_tp 的同步改为纯 device 侧；vLLM 侧按 token 数分桶 capture。线性层 push 路径已经能在 graph 下正确运行 |
| 5 | 让 GEMM 能和 copy 并行 | 约 10ms（潜在） | 驱动或 oneDNN 团队 | 提 Jira，附复现脚本 `overlap_micro.py` |
| 6 | 追查间歇性慢模式 | 稳定性 | DeepSymm 或驱动 | 不开 profiler，用 GPU 时间戳打点批量复现 |
| — | 不建议：RS 或 combine 改用 fp8 传输（精度风险）；token-parallel attention（attention 只占约 3ms） | | | |

---

## 7. 常用命令

```bash
# 进入容器并加载环境
docker exec -it qiming bash -l
source /mnt/disk1/qiming/Profiling_from_Qiming/CRI/deepsymm_jira_bench/env.sh

# 线性层单算子测试（使用 ds_opt 中的 DeepSymm 拷贝）
cd /mnt/disk1/qiming/ds_opt
bash run.sh 4 <tag> --m 2048,3072,4096 --paths vllm,ds_fused_eager,ds_fused
bash run_unit_tests.sh
mpirun --allow-run-as-root -n 4 -x INFER=1 python stress.py

# 模型测试（跑完一定要 stop.sh）
cd /mnt/disk1/qiming/ds_opt/model_runs
bash serve.sh 4 1 <tag>                       # 第二个参数 1/0 = 融合开/关
bash client.sh <tag> single 3500 1 1 30       # 单请求 prefill
bash client.sh <tag> load 3500 1500 68 400    # 压测
bash profile_one.sh                           # 抓 prefill profile，输出到 <tag>/profile
bash stop.sh <tag>
python3 breakdown.py <A>/profile/*rank0.*.json <B>/profile/*rank0.*.json

# 修改 DeepSymm 后同步到仓库和 venv（文件对普通用户只读，需要通过容器 root 拷贝）
docker exec qiming bash -c 'cp /mnt/disk1/qiming/ds_opt/deep_symm/async_tp/__init__.py /mnt/disk1/qiming/deepsymm/deep_symm/async_tp/__init__.py'
docker exec qiming bash -c 'cp /mnt/disk1/qiming/ds_opt/deep_symm/async_tp/__init__.py /mnt/disk1/qiming/uv_envs/qiming_2969/lib/python3.12/site-packages/deep_symm/async_tp/__init__.py'
```

---

## 8. 2026-12-04 续：待办 #3 降低融合线性层 host 开销

改动在 `ds_opt/deep_symm/async_tp/__init__.py`，**已装进 venv**（原 venv 文件备份在 `ds_opt/venv_async_tp_backup_20261204.py`），**仓库 `deepsymm/` 还没同步**。
1. workspace 的 rendezvous 句柄缓存（每次约省 15µs）。
2. push 路径的 workspace 视图按布局缓存（`_push_views`，上限 512 项），省掉每次十几个 get_buffer/slice。
3. 双缓冲：相邻 push 调用交替使用 workspace 的两半，省掉开头的 barrier；其他路径用过 workspace、workspace 重新分配或处于 graph capture 时会退回加 barrier 的方式。env `ASYNC_TP_PUSH_DOUBLE_BUFFER=0` 可关闭。
4. single 模式（不重叠）的 copy 直接放在当前 stream 上，不再做 wait_stream。
5. `_scaled_mm` 在没有 `out` 且 MXFP8 的情况下，改用 vLLM 已加载的 `torch.ops._xpu_C.fp8_gemm`：结果和 aten 逐位一致，GPU 时间相同或更短，host 开销约减半。（后来改为注册式：DeepSymm 提供 `register_mxfp8_gemm(fn)`，由 vLLM 的 `DeepSymmMXFP8FusedCommKernel` 注册 `fp8_gemm`，DeepSymm 不再查找 vLLM 的算子；env `ASYNC_TP_XPU_C_GEMM` 已删除。实测每对 AG+RS 省 host 约 45–50µs，M ≤ 2048 时 b2b 快 15–19%，M = 4096 时无差别。）

验证：50 项单元测试全部通过；`stress.py` TP2/TP4 通过；新增 `stress_burst.py`（连续调用，并随机让某个 rank 的 device 延迟），TP2/TP4 都通过。把它改坏（去掉 barrier、不交替使用两半）后能测出错误。
新工具：`host_time.py` + `ht.sh <np> <tag> [ENV=..]`，输出 host 开销和 eager 实际耗时。

host 开销（µs，M=4096，AG+RS 一对）：TP4 351 → **200**；TP2（split）336 → 321。TP2 改用 single 时 host 开销为 150，但 GPU 时间更长（M=4096 时 eager 耗时 409 vs 338），哪个更好还没定。
模型 TP4 融合（3 次压测）：中位数 TTFT **352/354/352，平均 352.5**（之前融合 367，不融合 389）；均值 TTFT 731；TPOT 13.9；单请求 prefill 95.2ms（之前 98.6）。
**约定：以后只用 bench 测，跑模型前必须先经过用户同意。**

后续：C 的 RS 部分已经完成（TP2 的 RS split 也改用 `fp8_gemm`，RS 单独测时 host 开销从 175 降到 123µs，device 时间不变）。B 只做了评估，没有改代码。
device time 和 b2b 的全面对比、最优配置见 `SP_DEVICE_VS_E2E.md`。**对比不同版本时必须在 `ds_opt/ver/run/` 下运行（`rv.sh`），否则会加载 ds_opt 目录下的 deep_symm。**

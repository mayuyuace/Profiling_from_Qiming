# SP 融合线性层：下一步 device time 优化计划（2026-12-07）

前提：在已提交的 push 环版本（`deepsymm` `cf4fbd6`）基础上，device time 要比当前最优路径更低，且 host 开销不增加。host 侧的待办另行处理。

## 1. 当前 device time 构成（TP4，M=4096，Qwen3-30B-A3B MXFP8）

| op | 每卡发出的字节 | 传输估算（整卡 ~50GB/s） | GEMM | 实测 device |
|---|---|---|---|---|
| AG（qkv） | 3 × 1024×2048 fp8 ≈ 6MB | ~120µs | ~40µs | 183µs |
| RS（o_proj） | 3 × 1024×2048 bf16 ≈ 12MB | ~240µs | ~40µs | 302µs |

- 每张卡的 PCIe 口是瓶颈（3×4MB push 实测 238µs），push 环已经是 reduce-scatter 的最少字节数。
- "有 D2D copy 在跑时 GEMM 不会开始"，所以 GEMM 和传输基本串行。
- 结论：device time ≈ 字节数 / 50GB/s + GEMM。RS 占一对的约 60%，要明显降低必须减少字节数。

## 2. 方向（按收益排序）

### A. o_proj 改为 all-to-all(fp8 输入) + 本地 GEMM（Ulysses 式），替换 GEMM + RS(bf16)

- 每个 rank 把对端负责的 M/G 行、自己的 K/G 列（fp8 数据 + e8m0 scale）推给对端；收齐后得到 [M/G, K]，用完整 o_proj 权重做一次 GEMM，结果即为 RS 输出。
- 字节数：3 × 1024×1024 fp8 ≈ 3MB（原 12MB，降到 1/4）。
- 预估 RS 302µs → ~100–120µs，每对 485 → ~300µs，48 层每个 step 约 −9ms。
- 精度：GEMM 输入与原来同一份 fp8，省掉 bf16 部分和的累加，误差只会更小。
- 代价：每卡保存完整 o_proj 权重（48 × 8MB ≈ 400MB，TP4 每卡多 ~300MB）；需要改 vLLM 的 o_proj 权重加载和 SP 前向，DeepSymm 新增 `fused_all_to_all_scaled_matmul`。
- host：1 次 GEMM + G−1 次 copy（数据、scale 各一次）+ 1 个 barrier，与 RS single 相当。
- qkv 的 AG 保持不变（改成 GEMM 后 all-to-all 要传 bf16 5120 列，约 7.5MB，更多）。

### B. 不改模型的小项（每对合计约 30–45µs）

| 项 | 预估 device 收益 |
|---|---|
| RS 的 G−1 次 `add_` 合成一个 kernel | 10–15µs / RS |
| AG 数据和 scale 放进一块连续 buffer，每个对端只推一次（需 vLLM 量化配合） | 10–15µs / AG |
| AG single 模式让量化直接写进本卡 slot，省掉本地 copy | ~5µs |
| split 的 host 降下来后 TP4 改用 split/split | ~9µs / 对 |

### C. 验证 GEMM 与 copy 能否真正并行

- 拷贝引擎相关 env 只在 graph 下验证过无效，eager 下未测。能并行的话，RS 可按目的 rank 分段 GEMM + 推送，上限约每 op 40µs；不能则提 Jira。

### 不做

多切片流水线（host 成倍增加）、RS 用 fp8 传输（精度风险，A 已经减少字节数）、调 barrier（device 上只有几 µs）。

## 3. 执行顺序

1. 用微测试验证 A：`bench_a2a.py`，对比 push RS、vLLM（fp8_gemm + XCCL RS）、A 的两种实现，看 device 时间、eager 连续调用耗时和误差。
2. 同时测 C。
3. B 中的合并 `add_` 只改 DeepSymm，风险低，可先做。

## 4. 验证 A 的结果（2026-12-07）

- 脚本：`bench_a2a.py`；原始数据：`results/a2a.jsonl`；日志：`logs/a2a_tp{2,4}[--graph].log`
- 环境：容器 `qiming`，`uv_envs/qiming_2969`，DeepSymm 为已提交版本（venv 与仓库 `async_tp/__init__.py` 一致）
- shape：o_proj，N=2048，K=4096（每卡 K/G），MXFP8，输入已量化（不计量化时间），每个配置 3 轮取中位数，各 rank 取最大值
- 指标：`device` = XPU graph 回放（每次调用都有开头 barrier、不用双缓冲）；`b2b` = eager 连续调用；单位 µs
- 运行命令：

```bash
docker exec -it qiming bash -l
cd /mnt/disk1/qiming/Profiling_from_Qiming/CRI/deepsymm_jira_bench
source /mnt/disk1/qiming/uv_envs/qiming_2969/bin/activate
mpirun --allow-run-as-root -n 4 python -u bench_a2a.py --m 2048,3072,4096 [--graph] --out results/a2a.jsonl
```

### 4.1 端到端 o_proj（GEMM + 通信）

| TP | M | vLLM b2b | push RS（当前最优）device / b2b | **A（slots）device / b2b** | A vs 当前最优（b2b） |
|---|---|---|---|---|---|
| 4 | 2048 | 177 | 156 / 154 | **74 / 97**（strided b2b 88） | −43% |
| 4 | 3072 | 227 | 220 / 218 | **99 / 97** | −56% |
| 4 | 4096 | 300 | 288 / 286 | **123 / 120** | **−58%** |
| 2 | 2048 | 139 | 112 / 119 | **95 / 89** | −25% |
| 2 | 3072 | 181 | 157 / 153 | **134 / 128** | −17% |
| 2 | 4096 | 239 | 206 / 202 | **173 / 168** | −17% |

### 4.2 拆分

| TP | M | GEMM（RS 用，M×K/G） | GEMM（A 用，M/G×K） | A 的通信 device |
|---|---|---|---|---|
| 4 | 4096 | 38 | 35 | 88 |
| 2 | 4096 | 66 | 65 | 102 |

### 4.3 结论

1. **A 在所有 M、TP 下都比当前最优路径更快。** TP4 M=4096 每个 o_proj 省约 165µs（b2b），48 层每个 prefill step 约 **−8ms**；TP2 省约 34µs，每个 step 约 −1.6ms。
2. TP2 收益较小：TP2 下 RS 只发 1 份 bf16（8MB），A 发 4MB，字节只减半；TP4 是减到 1/4。
3. 两种 GEMM 计算量相同，耗时也几乎一样，确认收益全部来自通信。
4. 精度：A 与 XCCL 参考的相对误差 0.0035（TP4）/ 0.0029（TP2），push RS 为 0.0036 / 0；slots 和 strided 两种实现逐位一致。A 的误差来自单次 GEMM 与 bf16 部分和求和的舍入差别，不比 RS 差。
5. host：A 每次 1 次 GEMM + 2(G−1) 次 copy + 1 个 barrier，b2b 和 device 基本相等，host 不是瓶颈。
6. 两种实现：slots（连续 slot + 本地 `cat`）device 略好；strided（直接写对端 [M/G, K] 的列块）少一个 `cat`，per-iter 延迟更低、b2b 小 M 时略好。差别都在 10µs 以内，可先用 slots，后续再按实测选。

### 4.4 A 的剩余优化空间

- 通信效率偏低：TP4 3MB 用了 ~88µs（约 34GB/s），RS 的 12MB 约 48GB/s。小 copy（每对端 1MB 数据 + 32KB scale）的固定开销占比高。数据和 scale 放进一块连续 buffer（量化直接输出）每对端只推一次，预计还能省 10–20µs。
- GEMM 和通信仍串行。

### 4.5 下一步

1. ✅ DeepSymm：已实现，见第 5 节。
2. ✅ vLLM：已实现（opt-in），见第 5 节。
3. 模型验证：中位数 TTFT，每个配置 3 次。

## 5. 实现（2026-12-07，未编译未运行，待用户测试）

### DeepSymm（`deepsymm/deep_symm/async_tp/__init__.py`，纯 Python）

- 新增公开 API `fused_all_to_all_scaled_matmul_v2(A, B, A_scale, B_scale, recipe_a, recipe_b, group_name, bias=None, result_scale=None, out_dtype=None, use_fast_accum=False)`
  - A：[M, K/G]（本卡的 K 切片，全部 M 行），B：完整 [K, N]，A_scale：[M, K/(32G)]，B_scale：[N, K/32]；返回本卡 [M/G, N]。
  - 只支持 `BlockWise1x32`；bias 每个 rank 都加。
- `_push_all_to_all_scaled_matmul`：slots 实现；复用 `_push_workspace`（双缓冲）、`_push_views`、`_PushRing(overlap=False)`；本地切片直接从输入读，不拷贝。
- `_plain_all_to_all_scaled_matmul`：`all_to_all_single` 参考实现；`ASYNC_TP_PUSH_A2A=0` 时使用。
- 新测试 `tests/test_all_to_all_scaled_matmul.py`：随机 M、与 push AG/RS 混合连续调用、随机 rank 延迟；结果与 plain 逐位比较，与 RS 参考的相对误差 < 1%。

### vLLM（`vllm-xpu`）

- `vllm/envs.py`：新增 `VLLM_XPU_SP_A2A_RS_LAYERS`（逗号分隔的层名后缀，默认空 = 关闭）。Qwen3-30B 用 `VLLM_XPU_SP_A2A_RS_LAYERS=o_proj`。
- `fused_comm/deep_symm.py`，`DeepSymmMXFP8FusedCommKernel`：
  - 层名匹配、tp>1、DeepSymm 有新 API 时，`fused_gemm_rs` 改走 `fused_all_to_all_scaled_matmul_v2`。
  - 完整权重在第一次调用时用 TP 组 all_gather（按 uint8）从各卡的 K 切片拼出来并缓存，保持分片的权重布局（ab/ba）。第一次调用发生在 profile run 里，所以额外显存会计入。
  - bias：每个 rank 都加完整 bias（RS 路径只有 rank 0 加）。
  - M 不能被 tp 整除时退回原来的 RS。
- 不要用于 dense 模型的 `down_proj`：权重很大，复制代价高。

## 6. 模型验证（用户实测，2026-12-07）

TP4，Qwen3-30B-A3B MXFP8，压测（3500/1500，并发 68，400 个请求），融合开：

| | TTFT |
|---|---|
| 当前 push 环（RS） | 766ms |
| + `VLLM_XPU_SP_A2A_RS_LAYERS=o_proj` | **674ms（−12%）** |

- TP2 看不出提升，符合预期：单算子只省 34µs/层，每个 step 约 1.6ms（~1.6%），在压测噪声以内。
- 待补：中位数 TTFT 和 3 次重复；TP2 用单请求 prefill 确认；显存（KV cache block 数）变化。

## 7. 整体整理与后续方向（2026-12-07）

### 7.1 已完成

| 项 | 内容 | 结果（TP4 TTFT） |
|---|---|---|
| push 环 AG/RS + host 优化 | `deepsymm` `cf4fbd6`（已提交） | 中位数 389 → 352ms（vs 不融合） |
| A：o_proj all-to-all(fp8) + GEMM | DeepSymm `fused_all_to_all_scaled_matmul_v2` + vLLM `VLLM_XPU_SP_A2A_RS_LAYERS`（未提交） | 766 → 674ms（−12%） |

A 的收尾：3 次中位数、显存核对、单元/压力测试、精度检查，然后提 PR（两个仓库）。

### 7.2 后续方向（按每个 prefill step 的预估收益排序，TP4，step ≈ 90–100ms）

| # | 方向 | 预估收益/step | 代价/风险 |
|---|---|---|---|
| 1 | SP prefill 进 graph（moe_tp 同步改为纯 device 侧；vLLM 按 token 数分桶 capture） | 15–25ms | 大：DeepSymm moe_tp + vLLM；线性层 push 路径已能在 graph 下运行 |
| 2 | 降低 host 开销（dispatch 快速路径；变长 M 下视图缓存命中；双缓冲被 capture 关掉要告警；workspace 预分配） | 3–6ms（step 里约 25ms GPU 空闲） | 小，纯 Python |
| 3 | MoE dispatch/combine：TP4 dispatch 先测 staged 的 device 时间；再写直接 push 的 all-to-all kernel | 1–5ms | 中到大（SYCL kernel） |
| 4 | qkv 改 Ulysses：本地 token 先算 qkv（+norm/RoPE）再量化 fp8，all-to-all 按 head 发出 | ~2ms（6MB → 3.75MB/层） | qkv 权重复制（TP4 每卡 ~360MB）；需要 attention 接收 fp8 q/k/v |
| 5 | 数据和 scale 合并成一块 buffer（量化直接输出），AG 和 A 每个对端只推一次 | 1–2ms | 小到中，需 vLLM 量化配合 |
| 6 | GEMM 与 copy 并行（eager 下测拷贝引擎；不行就提 Jira） | 最多 ~3ms | 依赖驱动 |
| 7 | 调参：`--max-num-batched-tokens`、`--eager-sp-threshold` | 几个百分点 TTFT | 不改代码 |

不建议：RS / MoE combine 用 fp8 传输（精度）；多切片流水线（host 成倍）；MoE 改 EP（字节数与 moe_tp 相当，还有负载不均）。

### 测试命令（第 5 节）

> 2026-12-07 补充：DeepSymm `7efac49` 把 `fp8_gemm` 改成注册式（`register_mxfp8_gemm`），vLLM 侧由 `d95119552c`（分支 `qiming/_register_mxfp8_gemm`）注册。A 的分支（DeepSymm `qiming/optimize_mxfp8_2`、vLLM `qiming/optimze_deepsymm_path`）还没包含这两个提交：
> - DeepSymm：`git merge-tree` 显示和 `qiming/optimize_mxfp8` 合并无冲突，建议 rebase 上去。
> - vLLM：和 `qiming/_register_mxfp8_gemm` 在 `DeepSymmMXFP8FusedCommKernel.__init__` 同一处有冲突，两边的新增都保留即可。
> - `tests/test_all_to_all_scaled_matmul.py --vllm_ops` 和 `bench_a2a.py` 已改为：有 `register_mxfp8_gemm` 时先注册 `fp8_gemm`，否则保持原行为。下表结果是改之前、在没有注册钩子的版本上跑的。

测试结果（2026-12-07，容器 `qiming`）：

| 测试 | 配置 | 结果 |
|---|---|---|
| `test_all_to_all_scaled_matmul.py` | TP4/TP2 × {inference_mode + fp8_gemm, 非 inference_mode + aten}，TP4 + fp8_gemm | 全部 PASS（14 项/配置，含 graph；与 RS 相对误差 ≤ 3.5e-3） |
| `test_async_tp_push_stress.py`（回归） | TP4 / TP2，inference_mode + fp8_gemm | PASS（480 次调用/rank，无不一致） |
| `tests/kernels/test_xpu_deep_symm_a2a_rs.py`（vLLM） | `pytest --noconftest`（容器里缺 `tblib`，conftest 无法加载） | 14 passed |

```bash
# DeepSymm
mpirun --allow-run-as-root -n 4 python -u tests/test_all_to_all_scaled_matmul.py --inference_mode --vllm_ops
mpirun --allow-run-as-root -n 2 python -u tests/test_all_to_all_scaled_matmul.py --inference_mode --vllm_ops
mpirun --allow-run-as-root -n 4 python -u tests/test_all_to_all_scaled_matmul.py   # aten 路径、非 inference_mode
mpirun --allow-run-as-root -n 4 python -u tests/test_async_tp_push_stress.py --inference_mode --vllm_ops   # 回归

# vLLM（单进程、CPU 即可）
pytest -q tests/kernels/test_xpu_deep_symm_a2a_rs.py

# 模型：在原命令前加
VLLM_XPU_SP_A2A_RS_LAYERS=o_proj
```

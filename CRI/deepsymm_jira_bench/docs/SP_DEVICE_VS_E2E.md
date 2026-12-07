# SP 融合线性层：device time 与 b2b / e2e 收益分析（2026-12-04）

## 0. 名词和测量方法

| 名词 | 含义 | 怎么测 |
|---|---|---|
| **device time** | 纯 GPU 时间，不受 host 影响 | `bench_dev.py` 的 `ds_fused_graph`：XPU graph 回放 |
| **b2b** | eager 模式下连续调用，每次的实际耗时（包含 host 和 device 中较慢的一方） | `bench_dev.py` 的 `ds_fused_eager`。vLLM 基线（XCCL + `fp8_gemm`）也是 eager b2b |
| **host** | 每次调用的 host 发射开销 | `host_time.py`（先让 GPU 排满任务，只计 host 时间） |
| e2e | 模型压测的中位数 TTFT | `model_runs/`（**跑之前需要用户同意**） |

版本：
- **v0**：DeepSymm 原版（`git HEAD a6a4deb`）
- **v1**：push 环版（上一轮的成果，就是现在仓库里未提交的版本，也是 `venv_async_tp_backup_20261204.py`）
- **v2**：当前 `ds_opt` 版本（本轮做了 host 优化，并且 RS split 模式也改用 `fp8_gemm`；**已装进 venv，仓库还没同步**）

形状为 Qwen3-30B（AG：K=2048、N=5120/tp；RS：K=4096/tp、N=2048），MXFP8，结果都是中位数。
所有版本都放在 `ds_opt/ver/run/` 下运行（`rv.sh`），数据记在 `results.jsonl` 里，tag 以 `R_` 开头。

> ⚠️ 踩过的坑：如果在 `ds_opt/` 目录下运行脚本，**脚本所在目录排在 PYTHONPATH 前面**，会加载 `ds_opt/deep_symm`，导致指定其他版本无效。对比不同版本时，必须在 `ds_opt/ver/run/` 下运行。

---

## 1. 线性层 AG+RS 一对（每层各一次）的总耗时，单位 µs

### TP4

| M | 指标 | vLLM | v0 原版 | v1 push 环 | **v2 当前** | v2 + split/split |
|---|---|---|---|---|---|---|
| 2048 | device | — | 317.7 | 265.8 | **262.3** | 257.3 |
| 2048 | b2b | 364.3 | 813.9 | 390.7 | **277.3** | 421.0 |
| 3072 | device | — | 457.1 | 373.2 | **370.4** | 360.5 |
| 3072 | b2b | 480.1 | 812.2 | 435.3 | **375.2** | 447.0 |
| 4096 | device | — | 581.3 | 485.9 | **485.0** | 476.4 |
| 4096 | b2b | 635.2 | 821.0 | 509.2 | **486.4** | 522.8 |

### TP2（v2 默认使用 split/split）

| M | 指标 | vLLM | v0 原版 | v1 push 环 | **v2 当前（split）** | v2 + single/single |
|---|---|---|---|---|---|---|
| 2048 | device | — | 258.3 | 200.0 | **200.3** | 234.8 |
| 2048 | b2b | 291.1 | 538.7 | 383.4 | 299.0 | **233.1** |
| 3072 | device | — | 352.3 | 285.8 | **288.5** | 340.3 |
| 3072 | b2b | 417.4 | 544.2 | 399.1 | 342.7 | **336.4** |
| 4096 | device | — | 473.4 | 382.7 | **379.0** | 458.1 |
| 4096 | b2b | 561.8 | 596.4 | 428.3 | **407.7** | 457.6 |

vLLM 没有 graph 版本，所以没有 device 数据。它的 host 开销（TP4 一对约 273µs）比 device 时间短，所以 b2b 可以近似看作它的 device 时间。

### 每一对的 host 开销（M=4096，`host_time.py`）

| | v1 | v2 |
|---|---|---|
| TP4 | 351 | **~200（−43%）** |
| TP2（split） | 336 | ~320（RS 单独测：175 → 123，但成对调用时几乎看不到改善） |
| TP2（single） | — | ~150 |

（v0 的 host 没有单独测。它在 TP4 下的 b2b 约 410µs/op，基本不随 M 变化，说明完全受 host 限制，host 开销 ≥ 400µs/op。）

---

## 2. device time 收益（从 v0 到现在）

M=4096，每对 AG+RS：

| | v0 → v1 | v1 → v2 | **v0 → v2 合计** | 按 48 层折算成每个 step |
|---|---|---|---|---|
| TP4 | −95.4 | −0.9 | **−96.3µs（−16.6%）** | **约 −4.6ms** |
| TP2 | −90.7 | −3.7 | **−94.4µs（−19.9%）** | **约 −4.5ms** |

- device 上的收益**几乎全部来自 v1（push 环）**。本轮 v2 改的都是 host 侧，device 时间基本不变：多出来的约 1–4µs 来自少一个 barrier 和不再切片的 GEMM。
- 按算子拆：TP4 的 RS 从 380 降到 302（−20%），AG 从 202 降到 183（−9%）。TP2 的 RS 从 301 降到 232（−23%），AG 从 172 降到 147（−15%）。
- 和 vLLM 的 eager 结果相比，v2 的 device 时间在 TP4 下少 150µs/对（−24%），在 TP2 下少 183µs/对（−33%）。

## 3. b2b 收益（包含 host）

M=4096，每对 AG+RS：

| | vLLM | v0 | v1 | v2 | v2 比 v0 | v2 比 vLLM |
|---|---|---|---|---|---|---|
| TP4 | 635 | 821 | 509 | **486** | **−335µs（−41%）** | **−149µs（−23%）** |
| TP2 | 562 | 596 | 428 | **408** | **−189µs（−32%）** | **−154µs（−27%）** |

小 M 下的变化更明显，因为原版受 host 限制：TP4 在 M=2048 时 b2b 从 814 降到 277（−66%），比 vLLM 的 364 还低 24%。
v1 在 TP4、M=2048 时还比 vLLM 慢（391 vs 364），v2 降低 host 开销后，在所有 M 下都比 vLLM 快。

**按 48 层折算（TP4，M=4096）：b2b 每个 step 比 v0 少约 16ms，比 vLLM 少约 7.2ms。**

模型实测（TP4、融合开，3 次压测的中位数 TTFT）：不融合 389ms → v1 367ms → **v2 352.5ms**；单请求 prefill：103.6 → 98.6 → **95.2ms**。

---

## 4. 为了 e2e，放弃了多少 device time

调优过程中，**只看 device time 时**能做到的最好结果有两类：
1. 历史上专门为 graph 优化过的版本（多切片流水线，每一步用 signal/event 同步）：TP4 的 AG 最好 169.5µs（`push_v1`/`push_v2`/`barrier`），RS 最好 285.4µs（`waitcur`）；TP2 的 AG 约 146.5µs，RS 约 227.6µs。**但这些版本的 eager b2b 非常差**：TP4 的 AG 为 464–1052µs，RS 为 524µs，比原版还慢。
2. 当前代码切换模式：TP4 用 split/split，TP2 用 split/split（TP2 的默认就是这个）。

M=4096，每对 AG+RS：

| | device 最优（历史 graph 版） | device 最优（当前代码 split） | **当前默认** | 放弃的 device 时间 | 按 48 层折算 |
|---|---|---|---|---|---|
| TP4 | **454.9** | 476.4 | 485.0 | 比历史最优多 **30µs（6.6%）**；比 split 多 8.6µs（1.8%） | 约 1.4ms / 约 0.4ms |
| TP2 | ~374 | 379.0（就是默认） | 379.0 | ~5µs（1.3%） | 约 0.2ms |

换来的 b2b 收益：
- TP4 当前默认的 b2b 是 486，用 split 时是 523，历史 graph 版约 988。**用 30µs 的 device 时间换来了约 500µs 的 b2b。**
- 在 eager 下多切片流水线不划算：每多一片，就要多 1–2 次 GEMM（每次 host 25–60µs）和多次同步。另外 D2D copy 在跑的时候 GEMM 不会开始，所以切片在 device 上本来也省不了多少。

结论：**为了 e2e，TP4 放弃了约 6.6% 的线性层 device 时间（每个 step 约 1.4ms），TP2 几乎没有放弃。**

---

## 5. device 最优和 b2b 最优是否一致？

**不一致**，而且分歧取决于 TP 和 M：

| | device 最优 | b2b 最优 | 是否一致 |
|---|---|---|---|
| TP4，所有 M | AG split + RS split（比 single 少 5–10µs） | AG single + RS single（AG split 的 b2b 约 220，single 为 117–185） | ❌ |
| TP2，M=4096 | split/split | split/split（408 vs 458） | ✅ |
| TP2，M=3072 | split/split（289 vs 340） | 两者接近，single 略好（336 vs 343） | ≈ |
| TP2，M=2048 | split/split（200 vs 235） | **single/single（233 vs 299）** | ❌ |

原因：split 模式要多发 1–2 次 GEMM，而且每次都是 aten 加 `out=`（host 约 60µs），所以小 M 时 host 成了瓶颈。single 模式会把所有 copy 串行完再做 GEMM，device 时间多一些，但发射次数最少。
graph 下 host 开销不算，所以总是 split 更好；eager 下 M 越小越偏向 single。

---

## 6. 当前的最优配置

**场景：eager SP prefill（`cudagraph_mode=FULL_DECODE_ONLY`，SP 不进 graph）**

| 项 | TP4 | TP2 |
|---|---|---|
| 融合开关 | `--enable-eager-sp-fuse-gemm-comms` 开 | 开 |
| `ASYNC_TP_PUSH_AG` / `_RS` | 1（默认） | 1（默认） |
| `ASYNC_TP_PUSH_AG_GEMM` / `_RS_GEMM` | `auto`，即 single/single | `auto`，即 split/split（prefill 大多在 M≈4096，所以是对的）。**如果 M ≤ 3072 的 step 很多，single 更好**，见下面的待办 |
| `ASYNC_TP_PUSH_DOUBLE_BUFFER` | 1（默认，v2 新增） | 1 |
| MXFP8 GEMM | vLLM 的 `DeepSymmMXFP8FusedCommKernel` 通过 `register_mxfp8_gemm` 注册 `fp8_gemm`（结果和 aten 逐位一致）；原来的 env `ASYNC_TP_XPU_C_GEMM` 已删除 | 同左 |
| moe_tp dispatch | 默认 pull（WG 96）。`FUSION_RING_DISPATCH=0`（staged）的 b2b 是 220，比 pull 的 245–253 低，但它的 device 时间没有单独测，**还不能推荐** | 默认 pull 最好（188 vs staged 215） |
| moe_tp combine | 默认 pull，`RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96`（WG 为 64 时持平，48 时明显变差，128 以上变差） | 默认 pull，WG 128 |
| moe_tp push 模式 | ❌ 不用：dispatch 356 vs 245，combine 346 vs 335 | — |

**如果以后 SP prefill 能进 graph（只看 device）**：TP4 改用 split/split（每对约快 9µs）。历史上的多切片 graph 版本还能再快约 21µs，但它的 eager 表现很差，只能在 graph 下使用。

---

## 7. 待办 B（moe_tp 改 push）的结论

用 `moe_bench.py` + `mb.sh` 测（TP4，M=4096，b2b，单位 µs）：

| dispatch / combine | dispatch | combine | 一对 |
|---|---|---|---|
| pull / pull（默认） | 245–253 | 334–337 | 591–600 |
| push / push（现成的环形 push kernel） | 356 | 346 | 697 |
| staged / staged | 220 | 343 | 576 |
| staged / pull | 220 | 335 | 572 |

- **现成的 push kernel 在 4 卡 PCIe 上比 pull 更慢**，不能直接切换。
- 链路下限（每张卡入口约 50GB/s）：dispatch 收 6.3MB，约 126µs；combine 收 12.6MB，约 252µs。现在 combine 达到下限的约 75%，dispatch 约 50–60%（b2b 里还包含 notify、barrier 和 host 开销）。
- 要再往下压，就得写新的 SYCL kernel（比如每张卡直接推给所有对端的 all-to-all push，且计算和推送解耦）。**理论上每层省约 100µs device 时间（每个 step 约 4.8ms），实际估计 2–3ms**，工作量以天计，风险较高。
- 低成本的选项：TP4 dispatch 改用 staged，b2b 约少 25µs/层（每个 step 约 1.2ms），但要先确认它的 device 时间不会变差。

---

## 8. 下一步（都对 device 和 host 有利或至少不损害，只用 bench 验证）

1. **TP2 按 M 自动选模式**：M ≤ ~3000 用 single，更大用 split。M=2048 时 b2b 约少 66µs/对，M=4096 时不变。改动很小。
2. **TP4 让 AG split 也降低 host 开销**：如果 split 的 b2b 能接近 single，就能把 TP4 那 9µs 的 device 收益拿回来。难点在于 split 的 GEMM 需要写到输出的指定位置，而 `fp8_gemm` 不支持 `out=`。
3. moe_tp：测清楚 staged dispatch 的 device 时间。如果不比 pull 差，就把 TP4 的默认值改成 staged。
4. 仓库同步：v2 已经通过 50 项单元测试、`stress.py` 和 `stress_burst.py`（TP2/TP4），等你确认后再同步到 `deepsymm/`。

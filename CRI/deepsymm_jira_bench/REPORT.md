# DeepSymm vs vLLM：Qwen3-30B-A3B eager-SP 通信融合三方性能对比（M=4096）

- 日期：2026-12-04，容器 `qiming`，4× XPU（CRI，卡间 PCIe），`uv_envs/qiming_2969`
- torch `2.16.0a0+gite670ef4`，deep_symm `0.0.1+a6a4deb`（与 `/mnt/disk1/qiming/deepsymm` HEAD 一致），vllm-xpu `651b9c45ed`
- 没有修改 deepsymm 和 vllm，也没有编译。所有脚本、日志和 trace 都在本目录。
- 汇总表（自动生成）：`results/summary.md`；原始数据：`results/*.jsonl`、`logs/`、`traces/`

## 0. 结论

1. **MXFP8 线性层在 TP2 和 TP4 下，DeepSymm 融合都比 vLLM 现有的不融合路径慢**（TP2 慢 3–16%，TP4 慢 31–34%）。之前的报告结论相反，原因是对比对象选错了：DeepSymm 测试拿自己的 ref（collective + `aten._scaled_mm_v2`）做基准，而这个 ref 比 vLLM 的实际路径（XCCL + `_xpu_C.fp8_gemm`）慢 32–50%。
2. 根因在 DeepSymm 内部：
   - 它用 `aten._scaled_mm_v2`。在按卡切出来的小 M 下，这个 kernel 比 vLLM 的 `fp8_gemm` 慢很多：M=1024 时 GPU 时间慢 2.6 倍，而且每次调用的 host 开销约 0.2 ms，`fp8_gemm` 约 0.1 ms。
   - Python 流水线把通信做成了 D2D `copy_`。TP4 MXFP8 AG 每次调用有 8 次 copy，GPU 时间约 128 µs，没有和 GEMM 有效重叠。
3. BF16 线性层：默认 env 下，AG+GEMM 有收益；但 **GEMM+RS 在 TP2 慢 8%，TP4 慢 28%**。设 `ASYNC_TP_CROSS_UPI_RS=1`（push）后变成快 17% / 9%。
4. MoE combine：CRI 平台默认 `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=48`，在这个 shape 下比 ref 慢 25–45%。把 WG 调到 64–128，或改用 staged / push，就能转为快 11–21%。
5. MoE dispatch：BF16 用 staged（`FUSION_RING_DISPATCH=0`）最快，比 ref 快 29–33%。MXFP8 只能用默认 pull；TP4 下融合与 ref 基本持平（0.245 vs 0.250），也等于纯 collective all_gather 的耗时，permute 被藏住了，但通信本身没有变快。MXFP8 TP4 用 staged 会慢 85%。
6. **MoE 三方对比（整个 routed-MoE 层，见 3.3 节）**：
   - 默认 env 下，DeepSymm 融合比 vLLM 普通 TP 的 MoE **慢 5–14%**。
   - 调到最优 env 后，比 vLLM TP 快 4–12%。
   - MXFP8 下，只用 vLLM 现有 kernel 拼出的 "SP 不融合" 路径（先量化，再 XCCL all_gather，然后 XpuFusedMoe，最后 XCCL reduce_scatter）已经能做到 1.055–1.070 ms。DeepSymm 最优只比它快 2%（TP4），TP2 下还慢 4%。

## 1. 测试方法

### 1.1 线性层：`bench_linear.py`（三方对比）

Shape（全局 4096 token，hidden 2048）：

| op | TP2 | TP4 |
|---|---|---|
| qkv_proj AG+GEMM | x[2048,2048] → N=2560 | x[1024,2048] → N=1280 |
| o_proj GEMM+RS | x[4096,2048] → N=2048 | x[4096,1024] → N=2048 |

三条路径的输入都是 vLLM 调用点上的同一个 BF16 激活：

| 路径 | 内容 | 对应代码 |
|---|---|---|
| `vllm` | eager SP、不开 `--enable-eager-sp-fuse-gemm-comms`：XCCL `all_gather_into_tensor`(BF16) → MXFP8 量化 → `_xpu_C.fp8_gemm`；RS 为 GEMM → XCCL `reduce_scatter_tensor`。BF16 GEMM 用 `F.linear` | `sp_column_in/sp_row_out`、`XPUMxFp8LinearKernel.apply_weights`、`XpuCommunicator` |
| `ds_ref` | DeepSymm 测试里的 ref：先量化，再 `_plain_all_gather_scaled_matmul` / `_plain_scaled_matmul_reduce_scatter`（collective + `aten._scaled_mm_v2`） | `deep_symm/async_tp/__init__.py` |
| `ds_fused` | 与 vLLM `DeepSymmMXFP8FusedCommKernel` / `DeepSymmBF16FusedCommKernel` 完全相同的调用 | `vllm/.../fused_comm/deep_symm.py` |

另外补测了几项，用来拆分耗时：
- `*_kernel`：输入已经量化好，等同 DeepSymm 自己测试的口径。
- `vllm_rm`：vLLM GEMM 改用 row-major A scale。
- `quant_only`：只测量化。
- GEMM-only：单卡上分别跑 `fp8_gemm` 和 `_scaled_mm_v2`，M 取 4096 和 4096/TP。

计时方式：
- **b2b（主要指标）**：连续调用 50 次，取平均单次 GPU 时间，再取各 rank 的最大值。这和模型里算子连续发射的情况接近。
- **sync**：每次调用前 barrier 对齐各 rank，单次延迟包含 host 发射开销；取每次迭代各 rank 的最大值，再取中位数。
- warmup 20 次，3 轮交错测量。最终推荐的配置又单独启动进程重复测了 3 次（`run_validate.sh`），波动不到 2%。

### 1.2 MoE：`run_moe.sh`（直接跑 deepsymm 原测试，不改动）

- MXFP8：`tests/test_symm_buffer_with_scale.py --scheme mxfp8`（MXFP8+E8M0 dispatch，BF16 combine）
- BF16：`tests/test_symm_buffer_fusion_perf.py`，设 `SYMM_DTYPE=bfloat16`
- 参数：`SYMM_TOKENS_PER_RANK=4096/TP`、hidden=2048、topk=8、experts=128，loop 60 / warmup 20。结果取每次迭代各 rank 的最大值，再取中位数。
- vLLM 里 eager-SP MoE 没有不融合的实现：`EagerSPMoE._forward_unfused` 直接 raise。所以 3.1 / 3.2 节只有两方（ref 和融合）。vLLM 一方见 3.3 节（`bench_moe3.py`），对比的是 vLLM 普通 TP 的 MoE，以及用 vLLM 自己的 kernel 拼出来的 SP 不融合路径。

## 2. 线性层结果（b2b，ms；百分比为正表示融合更快）

### 2.1 三方对比（默认 env，以及最优 env）

| TP | dtype | op | vllm | ds_ref | ds_fused 默认 | 融合 vs vllm | 融合 vs ref | ds_fused 最优 env | 最优 vs vllm |
|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | AG+GEMM | 0.324 | 0.328 | 0.251 | **+22.5%** | +23.5% | 0.251（默认） | +22.5% |
| 2 | bf16 | GEMM+RS | 0.308 | 0.313 | 0.332 | **−7.8%** | −6.1% | 0.255（CROSS_UPI_RS push） | **+17.2%** |
| 2 | mxfp8 | AG+GEMM | 0.279 | 0.416 | 0.286 | **−2.5%** | +31% | 0.281（AG_SLICE_MB=4） | −0.7% |
| 2 | mxfp8 | GEMM+RS | 0.268 | 0.395 | 0.310 | **−15.7%** | +22% | 0.306（CROSS_UPI_RS push） | −14.2% |
| 4 | bf16 | AG+GEMM | 0.329 | 0.333 | 0.314 | +4.6% | +5.7% | 0.292（CROSS_UPI_AG push） | **+11.2%** |
| 4 | bf16 | GEMM+RS | 0.327 | 0.333 | 0.419 | **−28.1%** | −25.8% | 0.299（CROSS_UPI_RS push） | **+8.6%** |
| 4 | mxfp8 | AG+GEMM | 0.312 | 0.468 | 0.417 | **−33.7%** | +10.9% | 0.412（无明显改善） | −32.1% |
| 4 | mxfp8 | GEMM+RS | 0.314 | 0.416 | 0.412 | **−31.2%** | +1.0% | 0.405（无明显改善） | −29.0% |

要点：
- **问题 3 得到证实**：MXFP8 下 `ds_ref` 比 `vllm` 慢 0.10–0.16 ms。所以 "融合比 ref 快 11–31%" 放到 vLLM 里，实际变成了 "比 vLLM 慢 1–34%"。BF16 下 ref 和 vLLM 几乎一样（两边都用 oneDNN），这就是为什么 BF16 的 benchmark 结论在模型里大体成立，MXFP8 不成立。
- **问题 1**：MXFP8 的收益不如 BF16，是因为 vLLM 的 MXFP8 基线本身已经很快（`fp8_gemm` 快，且 all_gather 走的是 XCCL），而 DeepSymm 换成了更慢的 GEMM。
- **问题 2**：TP4 MXFP8 慢 31–34%，所有 env 组合都救不回来，问题出在 kernel 本身（见 2.3）。
- 我之前推测 `mxfp8_block_major_a_scale` 被覆盖会让 vLLM 路径变慢，**测试结果否定了这个推测**：在 M=4096 的这些 shape 上，`fp8_gemm` 本来就不接受 block-major scale（`vllm_block_major_a_scale=false`），block-major 反而更慢。`vllm` 和 `vllm_rm` 的耗时一样。

### 2.2 MXFP8 耗时拆分（b2b，ms）

| TP | op | vllm | ds_ref_kernel（预量化） | ds_fused_kernel（预量化） | 本卡量化 |
|---|---|---|---|---|---|
| 2 | AG | 0.279 | 0.349 | 0.243 | 0.017 |
| 2 | RS | 0.268 | 0.320 | 0.266 | 0.019 |
| 4 | AG | 0.312 | 0.410 | 0.369 | 0.016 |
| 4 | RS | 0.314 | 0.335 | 0.372 | 0.016 |

- 即使不算量化，TP4 的 DeepSymm 融合 kernel 本身也比 vLLM 的整条路径慢 18%。
- 端到端 `ds_fused` 比 `ds_fused_kernel` 多出约 0.04 ms，比单独量化的 0.017 ms 还多。多出来的部分来自 `_get_quantized_inputs` 等 Python 侧 glue，以及 scale 的 `contiguous` / clone。

### 2.3 只测 GEMM（单卡，b2b ms）

| shape（M×N×K） | `_xpu_C.fp8_gemm`（vLLM） | `aten._scaled_mm_v2`（DeepSymm） | 比值 |
|---|---|---|---|
| 4096×2560×2048（TP2 qkv 全量） | 0.081 | 0.085 | 1.04× |
| 2048×2560×2048（TP2 qkv 单块） | 0.042 | 0.046 | 1.09× |
| 2048×2048×2048（TP2 o_proj 单块） | 0.034 | 0.044 | 1.28× |
| 4096×1280×2048（TP4 qkv 全量） | 0.043 | 0.046 | 1.08× |
| **1024×1280×2048（TP4 qkv 单块）** | **0.017** | **0.043** | **2.6×** |
| **1024×2048×1024（TP4 o_proj 单块）** | **0.016** | **0.043** | **2.6×** |

- `_scaled_mm_v2` 在 M=1024 时 GPU 时间约 43 µs，和 M=4096 时差不多。小 M 下有一个大约 40 µs 的固定开销。DeepSymm TP4 要调 4 次，合计约 170 µs；vLLM 只跑一次 M=4096 的 `fp8_gemm`，约 43 µs。
- host 侧开销（sync 中位数）：`_scaled_mm_v2` 每次约 0.20 ms，`fp8_gemm` 约 0.10 ms，BF16 `torch.mm` 约 0.12 ms。
- BF16 的 `torch.mm` 和 `F.linear` 基本一样。唯一例外是 TP4 qkv 单块（1024×1280）：`torch.mm` 0.039 vs `F.linear` 0.024。

### 2.4 Profile（`traces/profile_mxfp8_tp4_ag_*`，5 次调用，rank0）

| 路径 | 每次调用的 GPU 时间构成 |
|---|---|
| vllm | XCCL all_gather 约 250 µs（`allgatherv_large_su_ring_chunking`）+ `fp8_gemm` 41.7 µs + 量化 17.9 µs |
| ds_fused | D2D `copy_` 8 次约 128 µs + `_scaled_mm_v2` 4 次 × 14.4 µs = 57.5 µs + symm barrier 3 次约 13 µs + elementwise 4 次约 7 µs + 量化 5.4 µs |

在 trace 里看，copy 和 GEMM 只在两个 stream 之间交替，重叠很少。数据和 scale 分两次 copy，每一步都多一次小 copy 的开销。

### 2.5 DeepSymm 线性层 env 扫描（ds_fused b2b，ms）

| TP | dtype | op | 默认 | SLICE=1MB | SLICE=2MB | SLICE=4MB | SLICE=16MB | CROSS_UPI pull | CROSS_UPI push |
|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | AG | **0.252** | 0.442 | 0.293 | **0.252** | 0.281 | 0.275 | 0.273 |
| 2 | bf16 | RS | 0.332 | 0.743 | 0.434 | 0.282 | 0.333 | 0.336 | **0.252** |
| 2 | mxfp8 | AG | 0.286 | 0.285 | 0.290 | **0.272** | 0.285 | 0.308 | 0.320 |
| 2 | mxfp8 | RS | 0.312 | 0.315 | 0.310 | 0.313 | 0.311 | 0.324 | **0.292** |
| 4 | bf16 | AG | 0.312 | 0.312 | 0.314 | 0.314 | 0.314 | 0.314 | **0.291** |
| 4 | bf16 | RS | 0.412 | 0.434 | 0.412 | 0.430 | 0.416 | 0.348 | **0.298** |
| 4 | mxfp8 | AG | 0.419 | 0.418 | **0.412** | 0.416 | 0.416 | 0.484 | 0.494 |
| 4 | mxfp8 | RS | 0.408 | 0.421 | 0.411 | 0.420 | **0.406** | 0.522 | 0.495 |

（SLICE 指同时设 `ASYNC_TP_AG_SLICE_MB` 和 `ASYNC_TP_RS_SLICE_MB`，只对 2 卡有效；CROSS_UPI 指同时设 `ASYNC_TP_CROSS_UPI_AG/RS=1` 和 `ASYNC_TP_CROSS_UPI_RING_MODE`。）

- `ASYNC_TP_IMPL=native` 直接报错：`symm_mem::fused_all_gather_matmul() takes 4 positional argument(s) but 5 were given`。Python 封装把 `return_A` 按位置参数传了，而 C++ 声明里它是 keyword-only。这是一个 DeepSymm 的 bug，所以 native 路径无法测试。
- TP4 MXFP8 用 CROSS_UPI 会更慢（+17–28%）。

## 3. MoE 结果（ms；百分比相对 ref，为正表示融合更快）

### 3.1 dispatch（AG+permute）

| TP | dtype | ref | 纯 AG | 默认（pull, WG=56） | push | staged（=0） | pull WG=96 | pull WG=128 | pull WG=16 |
|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | 0.354 | 0.160 | 0.300 (+15%) | 0.257 (+28%) | **0.238 (+33%)** | 0.311 | 0.338 | 0.427 |
| 2 | mxfp8 | 0.205 | 0.156 | 0.187 (+9%) | 0.240 (−17%) | 0.208 (−2%) | **0.184 (+10%)** | **0.184 (+10%)** | 0.401 |
| 4 | bf16 | 0.444 | 0.246 | 0.369 (+17%) | 0.381 (+14%) | **0.315 (+29%)** | 0.401 | 0.438 | 0.487 |
| 4 | mxfp8 | 0.250 | 0.245 | **0.245 (+2%)** | 0.349 (−40%) | 0.463 (**−85%**) | 0.268 | 0.298 | 0.447 |

### 3.2 combine（unpermute+RS，BF16；MXFP8 与 BF16 的 combine 都是 BF16，结果一致）

| TP | ref | 纯 RS | 默认（pull, WG=48） | pull WG=64 | pull WG=96 | pull WG=128 | push | staged（=0） | pull WG=16 |
|---|---|---|---|---|---|---|---|---|---|
| 2 | 0.331 | 0.175 | 0.480 (**−45%**) | 0.293 (+12%) | 0.292 (+12%) | 0.273 (+18%) | 0.371 (−12%) | **0.272 (+18%)** | 0.921 |
| 4 | 0.421 | 0.264 | 0.525 (**−25%**) | 0.331 (+21%) | **0.331 (+21%)** | 0.353 (+16%) | 0.333 (+21%) | 0.341 (+19%) | 1.006 |

（配置表里成对出现的 `d_pullwgX__c_pullwgY` 在 MoE 中分别设 `RING_ALLGATHER_PERMUTE_PULL_MAX_WG=X` 和 `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=Y`。dispatch 和 combine 是两个独立的 kernel，所以分别读结果。`MOE_TP_PUSH_STORE=st`、`RING_REDUCE_SCATTER_UNPERMUTE_PUSH_NUM_WG=32` 与默认 push 没有可测出的差别。）

- 默认的 `ring_reduce_scatter_unpermute` pull 用 CRI 平台配置 WG=48（`csrc/modules/moe_tp/ring_config.hpp`，注释写着 "tune on CRI"）。这个值在本 shape 下明显不对：WG=32 和 48 的结果几乎一样（0.48 ms），WG=64 就降到 0.29 ms，**看起来存在一个性能断崖**。
- 即使用最优配置，融合 combine（0.27–0.33 ms）也仍然比纯 RS（0.18–0.26 ms）慢 0.07–0.1 ms。

### 3.3 MoE 三方对比：整个 routed-MoE 层（`bench_moe3.py`，b2b ms）

上面 3.1 / 3.2 是 DeepSymm 原测试的两方结果（ref vs 融合）。这一节补上 vLLM 一方，并且测整层：dispatch、expert GEMM、combine 全算在内。所有路径用同一份全局路由、同一份 TP 切分后的 expert 权重，各项结果之间互相对比过误差（见下方说明）。

| 路径 | 内容 |
|---|---|
| `vllm_tp` | vLLM 普通 TP 步（关 eager SP，或低于阈值时走的路径）：每卡都有全部 4096 token → 量化 → `XpuFusedMoe`（`remap_hidden_states` + grouped GEMM + `moe_gather`）→ all_reduce。16 MB 超过 DeepSymm custom AR 的上限，所以走的是 XCCL |
| `vllm_sp_q8ag` / `vllm_sp_bf16ag` | 用 vLLM 自己的 kernel 拼出的 SP 不融合路径（vLLM 里实际没有这条）：先量化，再 XCCL AG 数据+scale（另一种是 AG BF16 后再量化）→ `XpuFusedMoe` → XCCL RS |
| `ds_ref` | DeepSymm 测试里的 ref：XCCL AG + `local_permute_copy_` → `XPUGroupedGemmExperts` → `local_unpermute_copy_` + XCCL RS |
| `ds_fused` | vLLM eager-SP MoE 实际运行的代码：SymmBuffer 融合 dispatch → `XPUGroupedGemmExperts` → 融合 combine |

**整层耗时**（ds_fused 的最优 env：TP2 为 `FUSION_RING_COMBINE=0`，TP4 为 `FUSION_RING_COMBINE=push`；BF16 另加 `FUSION_RING_DISPATCH=0`）：

| TP | dtype | vllm_tp | vllm_sp_q8ag | ds_ref | ds_fused 默认 | ds_fused 最优 | 默认 vs vllm_tp | 最优 vs vllm_tp | 最优 vs vllm_sp_q8ag |
|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | 1.510 | 1.523 | 1.564 | 1.677 | 1.408 | **−11.1%** | +6.8% | +7.6% |
| 2 | mxfp8 | 1.158 | **1.070** | 1.173 | 1.314 | 1.110 | **−13.5%** | +4.1% | **−3.7%** |
| 4 | bf16 | 1.424 | 1.453 | 1.465 | 1.510 | 1.272 | **−6.0%** | +10.7% | +12.5% |
| 4 | mxfp8 | 1.172 | **1.055** | 1.123 | 1.226 | 1.034 | **−4.6%** | +11.8% | +2.0% |

**分阶段耗时**（默认 env；ds_fused 列括号里是最优 env）：

| TP | dtype | 阶段 | vllm_tp | vllm_sp_q8ag | ds_ref | ds_fused |
|---|---|---|---|---|---|---|
| 2 | mxfp8 | dispatch（量化 + 通信 + permute） | 0.132（无通信） | 0.253 | 0.233 | 0.201 |
| 2 | mxfp8 | experts | 0.760（含 remap/gather 0.24） | 同左 | 0.613 | 0.613 |
| 2 | mxfp8 | combine（unpermute + 通信） | 0.498（gather+AR） | 0.327（gather+RS） | 0.324 | 0.476（0.269） |
| 4 | mxfp8 | dispatch | 0.132 | 0.291 | 0.260 | 0.247 |
| 4 | mxfp8 | experts | 0.619 | 同左 | 0.425 | 0.425 |
| 4 | mxfp8 | combine | 0.663 | 0.417 | 0.417 | 0.521（0.323） |
| 2 | bf16 | dispatch | 0.176 | 0.386 | 0.354 | 0.300（0.239） |
| 2 | bf16 | combine | 0.498 | 0.328 | 0.326 | 0.476（0.269） |
| 4 | bf16 | dispatch | 0.177 | 0.477 | 0.445 | 0.364（0.320） |
| 4 | bf16 | combine | 0.664 | 0.416 | 0.416 | 0.522（0.327） |

单项通信耗时：AR [4096,2048] BF16 在 TP2 / TP4 下为 0.35 / 0.51；RS 为 0.17 / 0.26；BF16 AG 为 0.16 / 0.25。

要点：
- **只改 SP 布局本身没有通信收益**：AG + RS 的耗时约等于 AR。SP 是否划算，完全取决于融合能把多少通信藏起来。
- **默认 env 下，DeepSymm 融合在 4 个组合里都比 vLLM TP 慢（5–14%）**。主要原因是默认 combine（pull，WG=48）比非融合的 "gather + RS" 慢 0.1–0.15 ms。
- **调到最优 env 后，DeepSymm 比 vLLM TP 快 4–12%**，收益来自 combine 和 dispatch 两部分。
- **MXFP8 下，不融合的 `vllm_sp_q8ag` 几乎和 DeepSymm 最优一样快**：TP2 1.070 vs 1.110，TP4 1.055 vs 1.034。DeepSymm MoE 融合在 MXFP8 下几乎没有额外价值，这和问题 1 的现象一致。
- **误差**：`vllm_sp_*` 与 `vllm_tp` 的结果完全一致（误差 0）；`ds_*` 与 `vllm_tp` 的相对误差，BF16 约 0.6%，MXFP8 约 1.5%。这个差别来自 expert kernel 不同（`XPUGroupedGemmExperts` vs `XpuFusedMoe`，两者的 gate-up 融合与量化路径不一样），和通信无关。
- 注意：expert GEMM 一行里，`XpuFusedMoe` 包含了 remap 和 gather（约 0.24–0.31 ms），而 grouped_gemm 不含，所以两行不能直接比较。在整层耗时里，两边各自都已经包含了 permute 和 gather。

## 4. 当前推荐配置

| 场景 | 线性层 fuse-gemm-comms | 线性层 env | MoE dispatch | MoE combine |
|---|---|---|---|---|
| BF16 TP2 | 开 | `ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push`（AG 保持默认） | `FUSION_RING_DISPATCH=0` | `FUSION_RING_COMBINE=0` 或 `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=128` |
| BF16 TP4 | 开 | `ASYNC_TP_CROSS_UPI_AG=1 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push` | `FUSION_RING_DISPATCH=0` | `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96`（或 `FUSION_RING_COMBINE=push`） |
| MXFP8 TP2 | **关**（AG 持平，RS 慢 14%） | — | 默认 pull（可加 `RING_ALLGATHER_PERMUTE_PULL_MAX_WG=96`） | `FUSION_RING_COMBINE=0` 或 `..._PULL_MAX_WG=128` |
| MXFP8 TP4 | **关**（慢 30%+，env 无法挽回） | — | 默认 pull（**不要**设 staged 或 push） | `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96` |

如果希望 TP2 和 TP4 用同一套设置：MoE combine 统一设 `RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96`（TP2 +12%，TP4 +21%）。dispatch 的设置必须按 dtype 区分（BF16 用 staged，MXFP8 用 pull）。

注意事项：
- 这些 env 只有在设置于 vLLM 进程上时才生效，C++ 侧会在第一次读取后缓存。
- 本表全部是单算子结果。最终还需要用模型整步 wall time 验证：用当前 vLLM 主线（`SPMode.SP`）做 SP 开/关、fuse 开/关的对比。

## 5. Jira 草稿

**标题**：`[XPU][DeepSymm] Qwen3-30B-A3B (M=4096) async-TP MXFP8 AG+GEMM / GEMM+RS 比 vLLM 不融合路径慢 15–34%；BF16 GEMM+RS 默认路径慢 8–28%；moe_tp combine 默认 pull WG=48 慢 25–45%`

**背景**：在 vLLM eager SP 中，DeepSymm 的 fused op 替换的是 vLLM 的 "XCCL collective + `_xpu_C.fp8_gemm`/oneDNN" 路径。但 DeepSymm 测试里的基准是它自己的 `_plain_*`（collective + `aten._scaled_mm_v2`），MXFP8 下这个基准比 vLLM 实际路径慢 32–50%，导致 "融合比 ref 快" 的结论在 vLLM 里不成立。复现方法见本目录 `bench_linear.py`（只依赖已安装的 deep_symm 和 vllm，不需要改代码）。

**问题列表**（数据见第 2、3 节）：
1. **MXFP8 线性层**：TP4 下 `fused_all_gather_scaled_matmul_v2` 和 `fused_scaled_matmul_v2_reduce_scatter` 分别比 vLLM 慢 34% 和 31%，TP2 下 RS 慢 16%。
   - a. `aten._scaled_mm_v2`（BlockWise1x32）在 M=1024 时 GPU 时间 43 µs，`_xpu_C.fp8_gemm` 为 16.5 µs（2.6×）。host 开销约 0.2 ms/次，`fp8_gemm` 约 0.1 ms/次。请解释原因，或改用 / 允许注入 vLLM 的 `fp8_gemm`（部分内部路径已经有 `scaled_mm=` 参数）。
   - b. Python 流水线里 TP4 每次调用有 8 次 D2D copy（约 128 µs），与 GEMM 重叠不足。数据和 scale 分两次 copy。
   - c. 每个 rank 切块后的 GEMM 太小，无法藏住通信。请考虑不切块的做法：先 overlap 通信，最后跑一次完整 GEMM；或者对小 M 自动回退。
2. **BF16 GEMM+RS 默认路径**：TP2 和 TP4 分别比 vLLM（GEMM + XCCL reduce_scatter）慢 8% 和 28%。`ASYNC_TP_CROSS_UPI_RS=1` 加 push 后变为快 17% 和 9%。请在 ≤4 卡 PCIe 拓扑上评估是否改变默认选择。
3. **`ASYNC_TP_IMPL=native` 无法使用**：`fused_all_gather_matmul` 的 Python 封装把 `return_A` 按位置传入，而 C++ 声明中它是 keyword-only，调用直接报错。
4. **moe_tp combine**：CRI 默认 `ring_reduce_scatter_unpermute_pull_max_wg=48`，在 hidden=2048、topk=8、tokens/rank 为 2048/1024 时比 ref 慢 45% / 25%。WG≥64 时快 12–21%，WG=32 与 48 相同，WG=16 慢 2–3 倍。请解释 48→64 之间的断崖，并重新调优默认值。
5. **moe_tp dispatch**：MXFP8 + E8M0 scale 在 TP4 下，staged 慢 85%，push 慢 40%，pull 默认只与 ref 持平（等于纯 AG 耗时）。而 BF16 用 staged 最快。请解释 MXFP8 staged/push 为什么这么慢，以及 pull 为什么没有通信收益。
6. **稳定性**：一次 TP4 MXFP8 测试运行中出现过 `UR_RESULT_ERROR_DEVICE_LOST`（`logs/linear_mxfp8_tp4_default.log`，发生在 rs 阶段的 b2b 循环里）。重跑没有复现，这里仅作记录。
7. **整层 MoE**（3.3 节）：默认 env 下，DeepSymm SP MoE 比 vLLM 普通 TP 的 MoE 慢 5–14%。MXFP8 下，DeepSymm 最优配置也只比 "XCCL AG/RS + vLLM XpuFusedMoe" 的不融合 SP 快 2%（TP4），TP2 下还慢 4%。请以整层为目标优化 combine 默认值和 MXFP8 dispatch。

**验收建议**：在 M=4096、TP2/TP4、BF16/MXFP8 下，fused op 不慢于 `bench_linear.py` 中的 `vllm` 路径（最好快 10% 以上）；moe_tp 的默认配置不慢于 ref。

## 6. 文件说明

| 文件 | 说明 |
|---|---|
| `bench_linear.py` | 线性层三方 benchmark，另有 `--gemm-only`、`--profile` 选项 |
| `run_linear.sh` / `run_validate.sh` / `run_moe.sh` | env 扫描 / 最优配置重复验证加 profile / MoE 扫描 |
| `bench_moe3.py` / `run_moe3.sh` → `results/moe3.jsonl` | MoE 整层三方对比（vllm_tp / vllm_sp / ds_ref / ds_fused） |
| `summarize.py` → `results/summary.md` | 汇总全部表格 |
| `results/linear.jsonl`、`results/linear_validate.jsonl` | 线性层原始结果（含 p10/p90/mean） |
| `logs/` | 每次运行的完整日志；MoE 日志里有每个 rank 每次迭代的延迟 |
| `traces/profile_*` | kineto trace（`.json`）和 kernel 汇总（`.txt`） |

复现（在容器内执行）：
```bash
source /mnt/disk1/qiming/deepsymm_jira_bench/env.sh && cd $BENCH_DIR
mpirun --allow-run-as-root -n 4 python -u bench_linear.py --dtype mxfp8 --gemm-only
bash run_moe.sh && python3 summarize.py
```

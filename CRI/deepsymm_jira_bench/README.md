# DeepSymm SP / async-TP 优化（CRI，4× XPU over PCIe）

Qwen3-30B-A3B MXFP8 在 vLLM eager SP（`--enable-eager-sp --enable-eager-sp-fuse-gemm-comms`）下的线性层通信 + GEMM 优化：分析、benchmark、PR 草稿。

## 当前状态（2026-12-07）

| 项 | 代码 | 状态 | 结果（TP4） |
|---|---|---|---|
| push 环 AG/RS + host 优化 | DeepSymm `cf4fbd6`（分支 `qiming/optimize_mxfp8`） | 已提交 | 中位数 TTFT 389 → 352ms（vs 不融合） |
| `fp8_gemm` 注册式 | DeepSymm `7efac49`（同上分支）+ vLLM `d95119552c`（`qiming/_register_mxfp8_gemm`） | 已提交 | DeepSymm 不再自己找 vLLM 算子；由 vLLM 调 `register_mxfp8_gemm` |
| A：o_proj 改 all-to-all(fp8) + GEMM | DeepSymm `qiming/optimize_mxfp8_2`，vLLM `qiming/optimze_deepsymm_path` | 已提交、UT 全部通过；需要 rebase 到注册式提交上（见 `docs/DEVICE_TIME_PLAN.md` 第 5 节） | TTFT 766 → 674ms（−12%），开关 `VLLM_XPU_SP_A2A_RS_LAYERS=o_proj` |

后续方向见 `docs/DEVICE_TIME_PLAN.md` 第 7 节。

## 目录

| 路径 | 内容 |
|---|---|
| `REPORT.md` | 最初的 Jira 报告：vLLM / DeepSymm ref / DeepSymm fused 三方对比，问题的起点 |
| `docs/SP_WORKLOG.md` | 工作记录：环境、方法、数据、常用命令（截至 12-04） |
| `docs/PUSH_RING_RECOMMENDED.md` | push 环改动说明和推荐配置（线性层 + MoE env） |
| `docs/MODEL_TTFT_ROOT_CAUSE.md` | 模型实测：融合收益为什么有限（step 构成、host 瓶颈） |
| `docs/SP_DEVICE_VS_E2E.md` | device time 与 eager b2b / e2e 的对比，最优配置 |
| `docs/DEVICE_TIME_PLAN.md` | **最新**：device time 优化计划，方向 A 的验证、实现、测试和后续方向 |
| `pr/PR_push_ring.md` | push 环 PR 描述（DeepSymm） |
| `pr/PR_a2a.md` | 方向 A 的两个 PR 描述（DeepSymm + vLLM） |
| `env.sh` | 环境（venv、代理、`OMPI_ALLOW_RUN_AS_ROOT`） |
| `bench_linear.py`, `run_linear.sh`, `run_validate.sh` | 线性层 AG/RS：vLLM vs DeepSymm 对比（`REPORT.md`） |
| `bench_moe3.py`, `run_moe.sh`, `run_moe3.sh` | MoE dispatch/combine 对比 |
| `summarize.py` | 汇总 `results/linear.jsonl`、`logs/moe_*.log` → `results/summary.md` |
| `bench_a2a.py` | 方向 A 的单算子 benchmark（o_proj：vLLM / push RS / all-to-all） |
| `repro_scaled_mm_host_time.py` | 独立复现（只依赖 torch + `vllm_xpu_kernels`）：MXFP8 GEMM 的 host 时间，`aten._scaled_mm_v2` 约为 `_xpu_C.fp8_gemm` 的 2–2.4 倍；可直接跑或用 pytest |
| `results/` | 原始数据（jsonl）和汇总；`a2a.jsonl` 为方向 A |
| `logs/` | 各次运行的日志；`run_*.txt` 为批量运行的汇总输出 |
| `traces/` | profiler trace |

文档中的相对路径（`bench_a2a.py`、`results/...`、`logs/...`）均相对本目录。

## 运行

```bash
docker exec -it qiming bash -l          # 必须用登录 shell，否则找不到 oneAPI/oneCCL
cd /mnt/disk1/qiming/Profiling_from_Qiming/CRI/deepsymm_jira_bench
source env.sh

mpirun --allow-run-as-root -n 4 python -u bench_a2a.py --m 2048,3072,4096 [--graph] --out results/a2a.jsonl
bash run_linear.sh
```

## 注意

- 旧文档里提到的 `/mnt/disk1/qiming/ds_opt/`（`bench_dev.py`、`host_time.py`、`model_runs/` 等）已经不存在，相关数字只作为记录保留。
- `ASYNC_TP_XPU_C_GEMM` 已删除（`7efac49`）。现在 DeepSymm 只有在调用方 `register_mxfp8_gemm(torch.ops._xpu_C.fp8_gemm)` 之后才用 `fp8_gemm`，否则走 aten。单独跑 DeepSymm 测试或 benchmark 时要自己注册（`--vllm_ops`、`bench_a2a.py` 已处理）。
- vLLM 用的是源码目录 `/mnt/disk1/qiming/vllm-xpu`；DeepSymm 用的是 venv 里安装的副本，改完 DeepSymm 要重新安装。
- 压测 TTFT 用中位数，每个配置至少 3 次（均值有 ±3% 的波动）。

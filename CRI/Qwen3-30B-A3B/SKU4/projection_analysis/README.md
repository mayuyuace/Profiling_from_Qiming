# Qwen3-30B-A3B SKU4：实测 vs. Quick Projection 分析

从 `/mnt/disk1/qiming/proj_analysis/` 整理过来（2026-12-18），另外加上了 MXFP8 vs BF16 的分析。kernel 层面的效率数据见上一级的 `../README.md` 和 `../eff_tables.md`。

## 结论速览

1. **>115% 的根因：** projection 按均匀分布建模 MoE 路由，decode 激活约 124–127/128 个专家，实测只有 53–72 个。按实测路由修正后，vs. projection 为 94%–108%。
2. **`AGGRESSIVE_ATTENTION`：** 影响很大（15–45%），但默认设置和实际 KV 类型一致，不是原因。
3. **FP8 prefill attention 的 MFU 只有 65–70%：** 修正后对端到端只有约 0.2 个百分点的影响。
4. **MXFP8 比 BF16 低约 10 个点：** 约 2/3 在 decode kernel（FP8 attention、remap、时间不随 FP8 缩短的小 kernel 占比变大），约 1/3 在 kernel 之外（prefill 插入）。详见 `mxfp8_vs_bf16_analysis.md`。

## 文件

| 文件 | 内容 |
|---|---|
| `summary.md` / `summary_zh.md` | 给其他人的回复（英文 / 中文） |
| `qwen3_30b_proj_analysis.md` / `_en.md` | 完整分析：复现 projection、实测激活专家数、偏差拆解、AGGRESSIVE_ATTENTION |
| `mxfp8_vs_bf16_analysis.md` | MXFP8 为什么比 BF16 低、差在哪、能救回多少 |
| `qwen3_30b_proj_repro.py` | 复现 projection（默认、实测路由、AGGR 反设），只调用 `LMProj/reference/projection/llama3/main.py` |
| `qwen3_30b_fp8_attn_fix.py` | 把 FP8 prefill attention 换成实测 MFU 后重算 MXFP8 projection |
| `collect_activated/` | 全程收集 decode 激活专家数的脚本和日志（`logs/*.avg_activated_experts.log`） |
| `proj_vs.md` | 实测 vs. projection 表（输入） |
| `model_run.txt` | 实测用的 server/client 命令（输入） |
| `proj.md` / `mail.txt` | 235B 的参考分析和 Quick Projection 用法（输入） |

## 说明

- 这里是存档。脚本里的绝对路径（LMProj、uv 环境）保持原样；`collect_activated/launch_tp2_tp4.sh` 已改成相对本目录。
- 原目录 `/mnt/disk1/qiming/proj_analysis/` 没有改动。
- 不包含 decode fusion（`vllm-xpu-qwen3moe-fusion`）的内容。

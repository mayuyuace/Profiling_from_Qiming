#!/usr/bin/env python3
"""Per-op efficiency (LMProj cri4 roofline / measured) for decode and prefill.

Reads data/<quant>/tp<N>/kernel_vs_projection.xlsx and prints Markdown tables:
  decode  = sheet len_<C>   (pure-decode steps with C tokens)
  prefill = sheet len_4096  (full 4096-token chunked-prefill steps)
plus the prefill FMHA MFU from sheet len_3500 (first request, 3500 tokens, ctx 0).

    python eff_summary.py > eff_tables.md
"""
import os

import openpyxl

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIGS = [("BF16 TP1", "bf16", 1, 54, 0.8), ("BF16 TP2", "bf16", 2, 64, 0.8),
           ("BF16 TP4", "bf16", 4, 70, 0.7), ("MXFP8 TP1", "mxfp8", 1, 74, 0.8),
           ("MXFP8 TP2", "mxfp8", 2, 70, 0.7), ("MXFP8 TP4", "mxfp8", 4, 82, 0.6)]
# SKU4 (cri4 / CRIWS-128G) attention peak: BF16 300 TFLOPS, FP8 600 TFLOPS
ATTN_PEAK = {"bf16": 300e12, "mxfp8": 600e12}
Q_HEADS, HEAD_DIM, LAYERS = 32, 128, 48
NOTE = {
    "attn": "attention (FMHA + split-KV + KV write)",
    "moe_gemm_1_cutlass_grouped_gemm_interface": "MoE gate+up GEMM",
    "moe_gemm_2_cutlass_grouped_gemm_interface": "MoE down GEMM",
    "comm_attn_all_reduce": "allreduce after attention",
    "comm_moe_final_all_reduce": "allreduce after MoE",
    "comm_lm_head_all_gather": "LM head all-gather",
    "qkv_proj": "QKV GEMM", "o_proj": "O GEMM", "compute_logits": "LM head GEMM",
    "remap_hidden_states": "MoE permute", "moe_gather": "MoE unpermute + reduce",
    "moe_act_func": "SiLU*mul", "moe_gemm_2_quant_act_xpu": "SiLU*mul + MXFP8 quant",
    "qk_norm_rope": "q/k norm + RoPE", "gate": "router GEMM", "topk_softmax": "router top-k",
    "input_layernorm": "RMSNorm (+res)", "post layernorm": "RMSNorm (+res)",
    "sample": "sampling (not modeled)", "prepare_inputs": "input prep (not modeled)",
}


def load(quant, tp, sheet):
    wb = openpyxl.load_workbook(
        os.path.join(HERE, "data", quant, f"tp{tp}", "kernel_vs_projection.xlsx"),
        data_only=True)
    rows = list(wb[sheet].iter_rows(values_only=True))
    head = rows[0]
    ops, steps, act, fmha = {}, None, None, 0.0
    for r in rows[1:]:
        x = dict(zip(head, r))
        m, p = ops.setdefault(x["op"], [0.0, 0.0])
        ops[x["op"]] = [m + (x["measured_us_per_step"] or 0),
                        p + (x["projected_us_per_step"] or 0)]
        steps = x["op_steps"] or steps
        act = x["measured_activated_experts"] or act
        if x["op"] == "attn" and "FMHAFwdKernel" in str(x["kernel"]):
            fmha = x["measured_us_per_step"] or 0
    return ops, steps, act, fmha


def table(title, ops, min_share=0.01):
    tot_m = sum(v[0] for v in ops.values())
    tot_p = sum(v[1] for v in ops.values())
    out = [title, "", "| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |",
           "|---|---|---|---|---|---|"]
    om = op_ = 0.0
    for k, (m, p) in sorted(ops.items(), key=lambda kv: -kv[1][0]):
        if m / tot_m < min_share:
            om, op_ = om + m, op_ + p
            continue
        eff = f"{100 * p / m:.0f}%" if p else "n/a"
        out.append(f"| `{k}` | {NOTE.get(k, '')} | {m / 1e3:.2f} | {100 * m / tot_m:.1f}% "
                   f"| {p / 1e3:.2f} | {eff} |")
    if om:
        out.append(f"| others | | {om / 1e3:.2f} | {100 * om / tot_m:.1f}% | {op_ / 1e3:.2f} "
                   f"| {100 * op_ / om:.0f}% |")
    out.append(f"| **total** | | **{tot_m / 1e3:.2f}** | 100% | **{tot_p / 1e3:.2f}** "
               f"| **{100 * tot_p / tot_m:.0f}%** |")
    return out, tot_m, tot_p


def eff(ops, names):
    m = sum(ops[n][0] for n in names if n in ops)
    p = sum(ops[n][1] for n in names if n in ops)
    return f"{100 * p / m:.0f}%" if m else "-"


def main():
    comm = ["comm_attn_all_reduce", "comm_moe_final_all_reduce"]
    moe = ["moe_gemm_1_cutlass_grouped_gemm_interface",
           "moe_gemm_2_cutlass_grouped_gemm_interface"]
    dsum = ["## Decode summary (sheet `len_<C>`)", "",
            "| Config | C | Steps | Active experts | Measured (ms/step) | Roofline (ms/step) "
            "| Overall eff | Proj. eff factor | attn | MoE GEMM | allreduce |",
            "|---|---|---|---|---|---|---|---|---|---|---|"]
    psum = ["## Prefill summary (sheet `len_4096`)", "",
            "| Config | Steps | Measured (ms/step) | Roofline (ms/step) | Overall eff "
            "| Overall eff w/o allreduce | attn | MoE GEMM | QKV+O | allreduce | FMHA MFU (3500 tok, ctx 0) |",
            "|---|---|---|---|---|---|---|---|---|---|---|"]
    detail = []
    for name, q, tp, c, pe in CONFIGS:
        ops, steps, act, _ = load(q, tp, f"len_{c}")
        t, m, p = table(f"#### {name} decode (C={c})", ops)
        dsum.append(f"| {name} | {c} | {steps} | {act:.1f} | {m / 1e3:.2f} | {p / 1e3:.2f} "
                    f"| {100 * p / m:.0f}% | {pe} | {eff(ops, ['attn'])} | {eff(ops, moe)} "
                    f"| {eff(ops, comm)} |")
        detail += [f"### {name}", ""] + t + [""]

        ops, steps, _, _ = load(q, tp, "len_4096")
        _, _, _, fmha = load(q, tp, "len_3500")
        flops = 3500 * 3501 / 2 * HEAD_DIM * 4 * Q_HEADS / tp * LAYERS
        mfu = flops / (fmha * 1e-6) / ATTN_PEAK[q] if fmha else 0
        t, m, p = table(f"#### {name} prefill (4096-token steps)", ops)
        nc = {k: v for k, v in ops.items() if k not in comm}
        mn, pn = sum(v[0] for v in nc.values()), sum(v[1] for v in nc.values())
        psum.append(f"| {name} | {steps} | {m / 1e3:.2f} | {p / 1e3:.2f} | {100 * p / m:.0f}% "
                    f"| {100 * pn / mn:.0f}% | {eff(ops, ['attn'])} | {eff(ops, moe)} "
                    f"| {eff(ops, ['qkv_proj', 'o_proj'])} | {eff(ops, comm)} | {100 * mfu:.0f}% |")
        detail += t + [""]
    print("\n".join(dsum + [""] + psum + ["", "## Per-config detail", ""] + detail))


if __name__ == "__main__":
    main()

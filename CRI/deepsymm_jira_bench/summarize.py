"""Summarize results/linear.jsonl and logs/moe_*.log into results/summary.md."""

import collections
import glob
import json
import os
import re
import statistics

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)
out = []


def pct(new, base):
    return f"{(base - new) / base * 100:+.1f}%"


# ----------------------------------------------------------------- linear
recs = [json.loads(l) for l in open("results/linear.jsonl") if l.strip()]
ops = {"ag": "AG+GEMM (qkv_proj)", "rs": "GEMM+RS (o_proj)"}

# vllm / ds_ref do not read DeepSymm env vars: pool every run as repeat samples.
pool = collections.defaultdict(list)
fused = {}
for r in recs:
    if r["op"] not in ops:
        continue
    key = (r["tp"], r["dtype"], r["op"])
    if r["path"] in ("vllm", "vllm_rm", "ds_ref", "ds_ref_kernel", "quant_only"):
        pool[key + (r["path"],)].append(r)
    else:
        fused[key + (r["path"], r["tag"])] = r


def med(rs, f):
    return statistics.median(x[f] for x in rs)


out.append("## Linear: three-way (M=4096 global tokens)\n")
out.append("b2b = back-to-back GPU time per call (model-like, launch overhead hidden); "
           "sync = per-call latency with ranks aligned before each call (includes host launch). "
           "Max over ranks. Positive % = faster than the baseline.\n")
out.append("| TP | dtype | op | vllm b2b | ds_ref b2b | ds_fused b2b (default) | best ds_fused b2b (cfg) | fused vs vllm | fused vs ref | best vs vllm | vllm sync | ds_ref sync | ds_fused sync |")
out.append("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
best_cfg = {}
for tp in (2, 4):
    for dt in ("bf16", "mxfp8"):
        for op in ops:
            k = (tp, dt, op)
            if not pool.get(k + ("vllm",)):
                continue
            v = med(pool[k + ("vllm",)], "b2b")
            rf = med(pool[k + ("ds_ref",)], "b2b")
            fd = fused.get(k + ("ds_fused", "default"))
            cands = {t: r for (a, b, c, p, t), r in fused.items() if (a, b, c) == k and p == "ds_fused"}
            bt, br = min(cands.items(), key=lambda kv: kv[1]["b2b"])
            best_cfg[k] = (bt, br["b2b"])
            out.append(
                f"| {tp} | {dt} | {ops[op]} | {v:.3f} | {rf:.3f} | {fd['b2b']:.3f} | {br['b2b']:.3f} ({bt}) | "
                f"{pct(fd['b2b'], v)} | {pct(fd['b2b'], rf)} | {pct(br['b2b'], v)} | "
                f"{med(pool[k + ('vllm',)], 'median'):.3f} | {med(pool[k + ('ds_ref',)], 'median'):.3f} | {fd['median']:.3f} |")

out.append("\n### MXFP8 breakdown (b2b ms): vLLM non-fused with block-major vs row-major A scale, kernel-only DeepSymm (pre-quantized input), quant cost\n")
out.append("| TP | op | vllm | vllm_rm | ds_ref_kernel | ds_fused_kernel (default) | quant_only |")
out.append("|---|---|---|---|---|---|---|")
for tp in (2, 4):
    for op in ops:
        k = (tp, "mxfp8", op)
        if not pool.get(k + ("vllm",)):
            continue
        fk = fused.get(k + ("ds_fused_kernel", "default"))
        out.append(f"| {tp} | {op} | {med(pool[k + ('vllm',)], 'b2b'):.3f} | {med(pool[k + ('vllm_rm',)], 'b2b'):.3f} | "
                   f"{med(pool[k + ('ds_ref_kernel',)], 'b2b'):.3f} | {fk['b2b']:.3f} | {med(pool[k + ('quant_only',)], 'b2b'):.3f} |")

out.append("\n### DeepSymm fused env sweep (ds_fused b2b ms)\n")
tags = sorted({t for (*_, t) in fused}, key=lambda t: (t != "default", t))
out.append("| TP | dtype | op | " + " | ".join(tags) + " |")
out.append("|---|---|---|" + "---|" * len(tags))
for tp in (2, 4):
    for dt in ("bf16", "mxfp8"):
        for op in ops:
            row = []
            for t in tags:
                r = fused.get((tp, dt, op, "ds_fused", t))
                row.append("-" if r is None else f"{r['b2b']:.3f}")
            if any(c != "-" for c in row):
                out.append(f"| {tp} | {dt} | {op} | " + " | ".join(row) + " |")

out.append("\n### GEMM only (single device, b2b / sync ms)\n")
out.append("| TP | dtype | op | M | N | K | kernel | b2b | sync median |")
out.append("|---|---|---|---|---|---|---|---|---|")
for r in recs:
    if r["op"].startswith("gemm_"):
        out.append(f"| {r['tp']} | {r['dtype']} | {r['op']} | {r['gemm_M']} | {r['N']} | {r['K']} | {r['path']} | {r['b2b']:.4f} | {r['median']:.4f} |")

# ----------------------------------------------------------------- MoE
pat = re.compile(r"^\[(.+?) latency rank (\d+)\] \[(.*)\] ms")


def parse(log):
    per = collections.defaultdict(dict)
    seen = collections.Counter()
    for line in open(log, errors="ignore"):
        m = pat.match(line.strip())
        if not m:
            continue
        label, rank = m.group(1), int(m.group(2))
        vals = [float(v.strip(" '")) for v in m.group(3).split(",") if v.strip()]
        if rank in per[label]:  # same label again in a later section
            seen[label] += 1
            label = f"{label}#{seen[label]}"
        per[label][rank] = vals
    res = {}
    for label, ranks in per.items():
        n = min(len(v) for v in ranks.values())
        res[label] = statistics.median(max(v[i] for v in ranks.values()) for i in range(n))
    return res


LBL = {
    "mxfp8": dict(d_f="allgather_permute_with_scale", d_r="fallback_allgather_permute_with_scale",
                  d_c="collective_allgather_hidden_scale", c_f="unpermute_reducescatter",
                  c_r="fallback_unpermute_reducescatter", c_c="collective_reduce_scatter"),
    "bf16": dict(d_f="SymmBuffer.allgather_permute", d_r="fallback_allgather_permute",
                 d_c="collective_allgather", c_f="SymmBuffer.unpermute_rs",
                 c_r="fallback_unpermute_rs", c_c="collective_reduce_scatter"),
}
moe = {}
for log in sorted(glob.glob("logs/moe_*.log")):
    m = re.match(r"logs/moe_(\w+?)_tp(\d)_(.+)\.log", log)
    dt, tp, cfg = m.group(1), int(m.group(2)), m.group(3)
    moe[(tp, dt, cfg)] = parse(log)

if moe:
    out.append("\n## MoE (DeepSymm tests, unmodified; per-iteration max over ranks, median, ms)\n")
    out.append("ref = XCCL all_gather / reduce_scatter + local (un)permute, which is also the only "
               "non-DeepSymm way vLLM could do this step (vLLM has no non-fused eager-SP MoE path).\n")
    for part, (f, r, c) in (("dispatch (AG+permute)", ("d_f", "d_r", "d_c")),
                            ("combine (unpermute+RS, BF16)", ("c_f", "c_r", "c_c"))):
        cfgs = sorted({k[2] for k in moe}, key=lambda t: (t != "default", t))
        out.append(f"\n### {part}: fused per config (ref / collective-only in first columns)\n")
        out.append("| TP | dtype | ref | collective only | " + " | ".join(cfgs) + " | best |")
        out.append("|---|---|---|---|" + "---|" * (len(cfgs) + 1))
        for tp in (2, 4):
            for dt in ("bf16", "mxfp8"):
                rs = [moe[(tp, dt, c_)] for c_ in cfgs if (tp, dt, c_) in moe]
                if not rs:
                    continue
                L = LBL[dt]
                refs = [x[L[r]] for x in rs if L[r] in x]
                cols = [x[L[c]] for x in rs if L[c] in x]
                vals = {}
                for c_ in cfgs:
                    x = moe.get((tp, dt, c_), {})
                    if L[f] in x:
                        vals[c_] = x[L[f]]
                ref = statistics.median(refs) if refs else float("nan")
                best = min(vals.items(), key=lambda kv: kv[1]) if vals else ("-", float("nan"))
                cells = [f"{vals[c_]:.3f} ({pct(vals[c_], ref)})" if c_ in vals else "FAIL" for c_ in cfgs]
                out.append(f"| {tp} | {dt} | {ref:.3f} | {statistics.median(cols) if cols else float('nan'):.3f} | "
                           + " | ".join(cells) + f" | {best[0]} {best[1]:.3f} |")

# ----------------------------------------------------------------- MoE three-way (bench_moe3.py)
if os.path.exists("results/moe3.jsonl"):
    R3 = [json.loads(l) for l in open("results/moe3.jsonl") if l.strip()]
    d3 = {(r["tp"], r["dtype"], r["tag"], r["path"]): r["b2b"] for r in R3}
    tags3 = ["default", "c_staged", "c_pullwg96", "c_push"]
    paths3 = list(dict.fromkeys(r["path"] for r in R3))
    out.append("\n## MoE three-way, whole routed-MoE layer and stages (bench_moe3.py, b2b ms)\n")
    out.append("Env columns only affect DeepSymm (bf16 configs also set FUSION_RING_DISPATCH=0 "
               "except `default`).\n")
    for tp in (2, 4):
        for dt in ("bf16", "mxfp8"):
            out.append(f"\n### TP{tp} {dt}\n")
            out.append("| path | " + " | ".join(tags3) + " |")
            out.append("|---|" + "---|" * len(tags3))
            for p_ in paths3:
                out.append(f"| {p_} | " + " | ".join(
                    f"{d3[(tp, dt, t, p_)]:.3f}" if (tp, dt, t, p_) in d3 else "-" for t in tags3) + " |")

open("results/summary.md", "w").write("\n".join(out) + "\n")
print("\n".join(out))

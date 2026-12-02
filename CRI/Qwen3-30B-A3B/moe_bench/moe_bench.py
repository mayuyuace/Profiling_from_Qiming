#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: Copyright contributors to the vLLM project
"""Single-rank MoE grouped-GEMM bench for Qwen3-30B-A3B on XPU (no model).

Runs the routed-experts part of one MoE layer on ONE rank through
vllm_xpu_kernels' XpuFusedMoe.apply, the same entry vLLM uses, so the kernel
sequence and arguments match the served model:

  remap_hidden_states -> grouped GEMM 1 (w13, gate_up) -> act (+ mx quant)
  -> grouped GEMM 2 (w2, down) -> moe_gather

Expert routing (rows per expert) is the first-class input:
  * --dist-file: real per-layer rows_per_expert captures, one comma-separated
    line of 128 counts per MoE call (token_distribution/*.txt). Used as is;
    its row total sets m.
  * otherwise (decode): synthetic skewed routing. Experts get Zipf popularity
    (rank^-alpha, shuffled per layer) and each token picks top-8 distinct
    experts from it; alpha is fitted so the mean active-expert count matches
    --active-experts (the measured avg_activated_experts of the run).

Weights are random in the loaded vLLM layout (bf16, or fp8 + e8m0 block
scales for mxfp8) and rotated over enough per-layer copies to be read cold.
Device time comes from torch.profiler, split by launch order into remap /
gemm1 / act / gemm2 / gather. --lmproj-csv-dir compares with LMProj's fused_moe
nodes for the same m; --compare-xlsx shows the in-model kernels for reference.

Example (inside the qiming container, one XPU):
  python moe_bench.py --quant mxfp8 --tp 4 --m 72 --active-experts 60.61 \\
      --lmproj-csv-dir mxfp8/tp4/lmproj_csv
  python moe_bench.py --quant mxfp8 --tp 4 \\
      --dist-file .../token_distribution/mxfp8_tp4_rows_per_expert.txt \\
      --lmproj-csv-dir mxfp8/tp4/lmproj_csv
"""

from __future__ import annotations

import argparse
import csv
import math
import os
import statistics

import numpy as np
import torch

HIDDEN = 2048
MOE_INTER = 768
NUM_EXPERTS = 128
TOP_K = 8
NUM_LAYERS = 48
PARTS = ("remap", "gemm1", "act", "gemm2", "gather")


# --------------------------------------------------------------------------
# Routing
# --------------------------------------------------------------------------
def load_dists(path: str, n: int) -> list[np.ndarray]:
    rows = [np.array([int(x) for x in line.split(",")]) for line in open(path) if line.strip()]
    return rows[:n] if n else rows


def zipf_dists(alpha: float, m: int, n: int, seed: int = 0) -> list[np.ndarray]:
    rng = np.random.default_rng(seed)
    w = np.arange(1, NUM_EXPERTS + 1, dtype=float) ** -alpha
    out = []
    for _ in range(n):
        p = w[rng.permutation(NUM_EXPERTS)]
        g = np.log(p)[None, :] + rng.gumbel(size=(m, NUM_EXPERTS))
        top = np.argpartition(-g, TOP_K, axis=1)[:, :TOP_K]
        out.append(np.bincount(top.ravel(), minlength=NUM_EXPERTS))
    return out


def fit_alpha(m: int, target_active: float, n: int) -> float:
    lo, hi = 0.0, 6.0
    for _ in range(30):
        mid = (lo + hi) / 2
        active = statistics.fmean(int((d > 0).sum()) for d in zipf_dists(mid, m, n))
        lo, hi = (mid, hi) if active > target_active else (lo, mid)
    return (lo + hi) / 2


def gini(c: np.ndarray) -> float:
    c = np.sort(c)
    n = len(c)
    return float((2 * np.arange(1, n + 1) - n - 1).dot(c) / (n * c.sum()))


def topk_from_rows(rows: np.ndarray, dev) -> tuple[torch.Tensor, int]:
    """topk_ids [m, 8] whose per-expert counts equal `rows`: lay the experts'
    slots out back to back and give slot i to token i % m, so every token gets
    8 slots and an expert (rows <= m) never lands twice on one token."""
    m = int(rows.sum()) // TOP_K
    assert int(rows.sum()) == m * TOP_K and rows.max() <= m
    slots = np.repeat(np.arange(NUM_EXPERTS), rows)
    ids = np.empty((m, TOP_K), dtype=np.int32)
    ids[np.arange(len(slots)) % m, np.arange(len(slots)) // m] = slots
    return torch.from_numpy(ids).to(dev), m


# --------------------------------------------------------------------------
# Operands
# --------------------------------------------------------------------------
def random_fp8(shape, dev, gen) -> torch.Tensor:
    # Moderate magnitudes with random sign; values do not matter for speed,
    # but avoid NaN/inf encodings.
    mag = torch.randint(0x20, 0x60, shape, dtype=torch.uint8, device=dev, generator=gen)
    sign = torch.randint(0, 2, shape, dtype=torch.uint8, device=dev, generator=gen) << 7
    return (mag | sign).view(torch.float8_e4m3fn)


def e8m0_ones(shape, dev) -> torch.Tensor:
    return torch.full(shape, 127, dtype=torch.uint8, device=dev).view(torch.float8_e8m0fnu)


def build_layer(quant: str, inter: int, dev, gen):
    from vllm_xpu_kernels.fused_moe_interface import XpuFusedMoe

    w13_shape = (NUM_EXPERTS, 2 * inter, HIDDEN)
    w2_shape = (NUM_EXPERTS, HIDDEN, inter)
    if quant == "mxfp8":
        w13, w2 = random_fp8(w13_shape, dev, gen), random_fp8(w2_shape, dev, gen)
        s13 = e8m0_ones((NUM_EXPERTS, 2 * inter, HIDDEN // 32), dev)
        s2 = e8m0_ones((NUM_EXPERTS, HIDDEN, inter // 32), dev)
    else:
        w13 = torch.randn(w13_shape, dtype=torch.bfloat16, device=dev, generator=gen) * 0.02
        w2 = torch.randn(w2_shape, dtype=torch.bfloat16, device=dev, generator=gen) * 0.02
        s13 = s2 = None
    w13, w2 = torch.nn.Parameter(w13, requires_grad=False), torch.nn.Parameter(w2, requires_grad=False)
    if s13 is not None:
        s13 = torch.nn.Parameter(s13, requires_grad=False)
        s2 = torch.nn.Parameter(s2, requires_grad=False)
    moe = XpuFusedMoe(w13, s13, None, w2, s2, None, TOP_K, "silu", NUM_EXPERTS)
    nbytes = (w13.numel() + w2.numel()) * (1 if quant == "mxfp8" else 2)
    return moe, (w13, w2, s13, s2), nbytes


# --------------------------------------------------------------------------
# Timing
# --------------------------------------------------------------------------
def classify(name: str, last_gemm: int) -> str:
    """Non-GEMM kernel -> part, by name first, else by position (last_gemm:
    0 = before gemm1, 1 = after gemm1, 2 = after gemm2)."""
    if any(t in name for t in ("Remap", "RowsPerExpert", "ExpertCumsum", "FinalizeRowMapping",
                               "ScaleRemap", "Memset")):
        return "remap"
    if "Gather" in name or "gather" in name:
        return "gather"
    if any(t in name for t in ("silu", "act", "quant")):
        return "act"
    return ("remap", "act", "gather")[last_gemm]


def profile_parts(fn, warmup: int, iters: int) -> dict[str, float]:
    """Run fn (one MoE layer per call) and split its device kernels into
    remap / gemm1 / act / gemm2 / gather. Grouped GEMMs alternate gemm1, gemm2
    in launch order. Returns mean us per call."""
    for _ in range(warmup):
        fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            fn()
        torch.xpu.synchronize()
    kernels = sorted(
        (e for e in prof.events()
         if e.device_type == torch.autograd.DeviceType.XPU and e.time_range.elapsed_us() > 0),
        key=lambda e: e.time_range.start,
    )
    per = dict.fromkeys(PARTS, 0.0)
    gemms = 0
    for e in kernels:
        if "grouped_gemm" in e.name or "GreedyKernel" in e.name:
            part = "gemm1" if gemms % 2 == 0 else "gemm2"
            gemms += 1
        else:
            last = 1 if gemms % 2 == 1 else (2 if gemms else 0)
            part = classify(e.name, last)
        per[part] += e.time_range.elapsed_us()
    return {k: v / iters for k, v in per.items()}


# --------------------------------------------------------------------------
# References
# --------------------------------------------------------------------------
def lmproj_moe(csv_dir: str, m: int, phase: str) -> dict[str, float] | None:
    path = os.path.join(csv_dir, f"len{m}.csv.{phase}.csv")
    if not os.path.exists(path):
        return None
    child = {}
    parent = None
    with open(path, newline="") as f:
        for row in csv.DictReader(f):
            node = row["node"]
            if not node.startswith("  -> "):
                parent = node
                continue
            if parent and parent.startswith("fused_moe"):
                child[node[5:]] = float(row["avg_latency_ms"]) * 1000.0
    act = child.get("silu+mul", 0.0) + sum(v for k, v in child.items() if k.startswith("quantize"))
    return {
        "remap": child.get("permute"),
        "gemm1": child.get("grouped_gemm(up)"),
        "act": act,
        "gemm2": child.get("grouped_gemm(down)"),
        "gather": child.get("reduce"),
    }


MODEL_OPS = {
    "remap": ("remap_hidden_states",),
    "gemm1": ("moe_gemm_1_cutlass_grouped_gemm_interface", "moe_gemm_1_fused_gate_up",
              "moe_gemm_1_fused_gate_up_quant"),
    "act": ("moe_act_func", "moe_gemm_2_quant_act_xpu", "moe_gemm_2_quant_xpu"),
    "gemm2": ("moe_gemm_2_cutlass_grouped_gemm_interface",),
    "gather": ("moe_gather",),
}


def model_moe(xlsx: str, m: int) -> dict[str, float] | None:
    import pandas as pd

    s = pd.read_excel(xlsx, sheet_name="summary")
    sub = s[s.input_ids_len == m]
    if sub.empty:
        return None
    steps = sub["op_steps"] if "op_steps" in sub else sub["steps"]
    out = {}
    for part, ops in MODEL_OPS.items():
        rows = sub[sub.op.isin(ops)]
        out[part] = float((rows.total_time_us / steps[rows.index]).sum() / NUM_LAYERS)
    return out


# --------------------------------------------------------------------------
def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--quant", choices=("bf16", "mxfp8"), required=True)
    p.add_argument("--tp", type=int, default=1)
    p.add_argument("--dist-file", default=None, help="real rows_per_expert captures (prefill)")
    p.add_argument("--m", type=int, default=0, help="tokens per step (decode, synthetic routing)")
    p.add_argument("--active-experts", type=float, default=0.0,
                   help="mean active experts to fit the synthetic routing to")
    p.add_argument("--alpha", type=float, default=0.0, help="use this Zipf alpha instead of fitting")
    p.add_argument("--num-dists", type=int, default=NUM_LAYERS,
                   help="routing samples (layers) to run; default one step of 48 layers")
    p.add_argument("--lmproj-csv-dir", default=None, help="kernel_bench lmproj_csv dir")
    p.add_argument("--compare-xlsx", default=None, help="kernel_vs_projection.xlsx (in-model, reference)")
    p.add_argument("--lmproj-routing", action="store_true",
                   help="also project gemm1/gemm2 with LMProj for each sample's own rows per "
                   "expert (lmproj_moe_split.py); the csv uses LMProj's own routing")
    p.add_argument("--lmproj-src", default="/mnt/cached_oses/qiming/LMProj",
                   help="LMProj source tree for --lmproj-routing")
    p.add_argument("--gate-up", action="store_true",
                   help="allow the fused gate/up kernel (kernel_bench runs set it off)")
    p.add_argument("--min-weight-gib", type=float, default=2.0,
                   help="rotate per-layer weight copies totalling at least this much (cold reads)")
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=10)
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--per-dist", action="store_true", help="print every routing sample")
    args = p.parse_args()

    # Read when XpuFusedMoe is built; kernel_bench servers run with it off.
    os.environ.setdefault("VLLM_XPU_FUSED_MOE_USE_GATE_UP", "1" if args.gate_up else "0")

    if args.dist_file:
        dists = load_dists(args.dist_file, args.num_dists)
        m = int(dists[0].sum()) // TOP_K
        source = f"real captures {os.path.basename(args.dist_file)}"
    else:
        if not (args.m and (args.active_experts or args.alpha)):
            p.error("decode needs --m and --active-experts (or --alpha)")
        m = args.m
        alpha = args.alpha or fit_alpha(m, args.active_experts, args.num_dists)
        dists = zipf_dists(alpha, m, args.num_dists)
        source = f"synthetic Zipf alpha={alpha:.2f}"
    phase = "decode" if m <= 128 else "prefill"

    inter = MOE_INTER // args.tp
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)

    layers = []
    total = 0
    while True:
        layers.append(build_layer(args.quant, inter, dev, gen))
        total += layers[-1][2]
        if total >= args.min_weight_gib * 2**30 or len(layers) >= NUM_LAYERS:
            break
    act_count = statistics.fmean(int((d > 0).sum()) for d in dists)
    print(f"quant={args.quant} tp={args.tp} inter/rank={inter} m={m} ({phase}) routing={source} "
          f"samples={len(dists)} active={act_count:.1f} gini={statistics.fmean(gini(d) for d in dists):.2f} "
          f"weight_copies={len(layers)} ({total / 2**30:.1f} GiB)")

    if args.quant == "mxfp8":
        hidden = random_fp8((m, HIDDEN), dev, gen)
        a1q_scale = e8m0_ones((m, HIDDEN // 32), dev)
    else:
        hidden = torch.randn((m, HIDDEN), dtype=torch.bfloat16, device=dev, generator=gen)
        a1q_scale = None
    output = torch.empty((m, HIDDEN), dtype=torch.bfloat16, device=dev)
    topk_w = torch.full((m, TOP_K), 1.0 / TOP_K, dtype=torch.float32, device=dev)

    results = {k: [] for k in PARTS}
    for i, d in enumerate(dists):
        topk_ids, _ = topk_from_rows(d, dev)
        counter = [i]

        def call():
            moe = layers[counter[0] % len(layers)][0]
            counter[0] += 1
            moe.apply(output, hidden, topk_w, topk_ids, None, a1q_scale, None)

        per = profile_parts(call, args.warmup, args.iters)
        for k in PARTS:
            results[k].append(per[k])
        if args.per_dist:
            print(f"  sample{i:3d} active={int((d > 0).sum()):3d} max_rows={int(d.max()):5d} "
                  + " ".join(f"{k}={per[k]:7.2f}" for k in PARTS), flush=True)

    bench = {k: statistics.fmean(v) for k, v in results.items()}
    lm = lmproj_moe(args.lmproj_csv_dir, m, phase) if args.lmproj_csv_dir else None
    ref = model_moe(args.compare_xlsx, m) if args.compare_xlsx else None
    head = f"\n{'part':8} {'bench us':>10}"
    if lm:
        head += f" {'LMProj us':>10} {'LMProj/bench':>13}"
    if ref:
        head += f" {'model us':>10} {'bench/model':>12}"
    print(head)
    for k in PARTS + ("total",):
        b = sum(bench.values()) if k == "total" else bench[k]
        line = f"{k:8} {b:10.2f}"
        if lm:
            v = sum(x or 0.0 for x in lm.values()) if k == "total" else lm.get(k)
            line += f" {v:10.2f} {100 * v / b:12.1f}%" if v else f" {'-':>10} {'-':>13}"
        if ref:
            r = sum(ref.values()) if k == "total" else ref.get(k, 0.0)
            line += f" {r:10.2f} {100 * b / r:11.1f}%" if r else f" {'-':>10} {'-':>12}"
        print(line)

    if args.lmproj_routing:
        from lmproj_moe_split import LMProjMoE

        lmr = LMProjMoE(args.quant, args.tp, m, src=args.lmproj_src)
        proj = [lmr.project(d) for d in dists]
        print(f"\nvs LMProj with the bench's routing ({len(dists)} samples, rows per expert "
              f"passed to LMProj's grouped GEMM model):")
        print(f"{'part':8} {'bench us':>10} {'LMProj us':>10} {'LMProj/bench':>13}")
        for k in ("gemm1", "gemm2"):
            v = statistics.fmean(x[k] for x in proj)
            print(f"{k:8} {bench[k]:10.2f} {v:10.2f} {100 * v / bench[k]:12.1f}%")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Extract in-model per-call kernel times from a kernel_bench run_kernels.log.

run_kernels.log (VLLM_XPU_KERNEL_PROFILE=1, ~360 MB) holds one torch.profiler
table per profiled op call ("[Profile: <op>]"), interleaved with the step
markers ("m = <m>, step = <s>, ts"). This writes one row per (step, layer, op,
kernel) for the ops of interest, so a bench can compare call by call, e.g. a
MoE kernel against the same layer's routing in rows_per_expert.csv.

  python extract_model_kernels.py run_kernels.log --m 4096 -o model_kernels_m4096.csv

Output columns: step, layer, op, kernel, us   (device time of that one call)
"""

import argparse
import csv
import re
from collections import defaultdict

DEFAULT_OPS = ("remap_hidden_states", "moe_gemm_2_quant_act_xpu", "moe_gather", "attn",
               "qkv_proj", "o_proj", "w13 quant_act_xpu", "moe_gemm_1_cutlass_grouped_gemm_interface",
               "moe_gemm_2_cutlass_grouped_gemm_interface")

SHORT = (
    ("RemapHiddenStates", "RemapHiddenStates"), ("ScaleRemap", "ScaleRemap"),
    ("FinalizeRowMapping", "FinalizeRowMapping"), ("RowsPerExpertCount", "RowsPerExpertCount"),
    ("ExpertCumsum", "ExpertCumsum"), ("Memset", "Memset"), ("FillFunctor", "Fill"),
    ("silu_and_mul_mxfp8_quant", "silu_and_mul_mxfp8_quant"), ("MoeGather", "MoeGather"),
    ("scaled_fp8_quant", "scaled_fp8_quant"), ("reshape_and_cache", "reshape_and_cache_flash"),
    ("ReduceSplitK", "ReduceSplitK"), ("SplitKV", "fmha_decode"), ("FMHAFwdKernel", "fmha_prefill"),
    ("per_token_group_quant_mxfp8", "per_token_group_quant_mxfp8"), ("gemm_kernel", "gemm_kernel"),
    ("GreedyKernel", "grouped_gemm"),
)


def short(name: str) -> str:
    for key, s in SHORT:
        if key in name:
            return s
    return name.strip()[:60]


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("log")
    p.add_argument("--m", type=int, default=4096)
    p.add_argument("--ops", default=",".join(DEFAULT_OPS), help="comma separated profile labels")
    p.add_argument("-o", "--out", required=True)
    args = p.parse_args()
    ops = set(args.ops.split(","))

    step_rx = re.compile(r"m = (\d+), step = (\d+), ts")
    step = m = None
    label = None
    layer = defaultdict(int)  # (step, op) -> calls seen
    rows = []
    for line in open(args.log, errors="ignore"):
        mm = step_rx.search(line)
        if mm:
            m, step = int(mm.group(1)), int(mm.group(2))
            continue
        if line.startswith("[Profile:"):
            label = line[len("[Profile:"):].strip().rstrip("]").strip()
            if label in ops and m == args.m:
                layer[(step, label)] += 1
            continue
        if label not in ops or m != args.m:
            continue
        f = line.split()
        # columns: name ... | Self XPU | Self XPU % | XPU total | XPU time avg | # of Calls
        if len(f) < 11 or not f[-5].endswith("us"):
            continue
        us = float(f[-5][:-2])
        if us > 0:
            rows.append((step, layer[(step, label)] - 1, label, short(line), us))

    with open(args.out, "w", newline="") as fo:
        w = csv.writer(fo)
        w.writerow(["step", "layer", "op", "kernel", "us"])
        w.writerows(rows)
    print(f"{len(rows)} kernel calls, {len({r[0] for r in rows})} steps -> {args.out}")


if __name__ == "__main__":
    main()

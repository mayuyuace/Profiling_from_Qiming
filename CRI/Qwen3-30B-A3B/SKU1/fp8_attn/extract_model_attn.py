#!/usr/bin/env python3
"""Extract the in-model per-step attention kernel times from a kernel_bench
run_kernels.log (per-op torch.profiler tables, ~360 MB) into a small csv.

  python extract_model_attn.py <run_kernels.log> --m 4096 -o data/model_attn_per_step.csv

Output: one row per step of this m, us per layer (mean over the step's layer calls):
  step, layers, fmha_decode, reduce_splitk, fmha_prefill, kv_write, q_fp8_quant
Only needed to regenerate data/model_attn_per_step.csv; the bench reads the csv.
"""

import argparse
import csv
import re
from collections import defaultdict

COMPONENTS = ("fmha_decode", "reduce_splitk", "fmha_prefill", "kv_write", "q_fp8_quant")


def classify(kernel: str) -> str | None:
    if "reshape_and_cache" in kernel:
        return "kv_write"
    if "scaled_fp8_quant" in kernel:
        return "q_fp8_quant"
    if "ReduceSplitK" in kernel:
        return "reduce_splitk"
    if "DecodeProblemShape" in kernel or "SplitKV" in kernel:
        return "fmha_decode"
    if "FMHAFwdKernel" in kernel or "FMHAProblemShape" in kernel:
        return "fmha_prefill"
    return None


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("log")
    p.add_argument("--m", type=int, default=4096)
    p.add_argument("-o", "--out", required=True)
    args = p.parse_args()

    step_rx = re.compile(r"m = (\d+), step = (\d+), ts")
    step = m = None
    in_attn = False
    tot = defaultdict(lambda: defaultdict(float))
    layers = defaultdict(int)
    for line in open(args.log, errors="ignore"):
        mm = step_rx.search(line)
        if mm:
            m, step = int(mm.group(1)), int(mm.group(2))
            continue
        if line.startswith("[Profile:"):
            in_attn = line.startswith("[Profile: attn]")
            if in_attn and m == args.m:
                layers[step] += 1
            continue
        if not in_attn or m != args.m:
            continue
        f = line.split()
        # columns: name ... Self XPU | Self XPU % | XPU total | XPU time avg | # of Calls
        if len(f) < 11 or not f[-5].endswith("us"):
            continue
        c = classify(line)
        if c:
            tot[step][c] += float(f[-5][:-2])

    with open(args.out, "w", newline="") as fo:
        w = csv.writer(fo)
        w.writerow(["step", "layers", *COMPONENTS])
        for s in sorted(tot):
            n = layers[s] or 1
            w.writerow([s, n, *(f"{tot[s][c] / n:.3f}" for c in COMPONENTS)])
    print(f"{len(tot)} steps -> {args.out}")


if __name__ == "__main__":
    main()

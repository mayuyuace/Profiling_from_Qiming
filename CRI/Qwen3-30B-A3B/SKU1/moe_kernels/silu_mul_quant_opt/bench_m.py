#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""silu_and_mul_mxfp8_quant (MoE scale layout) across m: pre-PR kernel
(old/libsilu_old.so, git HEAD copy) vs the installed op (this PR).

m with captured routing (128, 1066, 3500, 4096) replay real layers; other m use
uniform random top-8 routing. Every call is checked bit-exact first.

  python bench_m.py --device 0
"""
from __future__ import annotations

import argparse
import statistics
import sys
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from moe_kernels_bench import DATA, FLUSH_BYTES, INTER, NUM_EXPERTS, TOP_K, Call, load_routing  # noqa: E402

REAL_M = (128, 1066, 3500, 4096)


def random_counts(m, rng):
    ids = np.argsort(rng.random((m, NUM_EXPERTS)), axis=1)[:, :TOP_K]
    return np.bincount(ids.ravel(), minlength=NUM_EXPERTS)


def time_us(fn, pre, warmup, iters, key):
    for _ in range(warmup):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    return sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
               if key in e.key) / iters


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--ms", default="1,4,16,64,128,256,512,1023,1066,2048,3500,4096")
    p.add_argument("--calls", type=int, default=4, help="layers / seeds per m")
    p.add_argument("--cache", default="clean,warm")
    p.add_argument("--warmup", type=int, default=5)
    p.add_argument("--iters", type=int, default=30)
    p.add_argument("--new-standalone", action="store_true",
                   help="'new' = repo source built into libsilu_opt.so (variant 0), not the installed op")
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import fused_act_quant_xpu, mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "old" / "libsilu_old.so"))
    if args.new_standalone:
        torch.ops.load_library(str(HERE / "libsilu_opt.so"))

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    rng = np.random.default_rng(0)
    flush = torch.randn(FLUSH_BYTES // 4, device=dev, generator=gen)
    sink = torch.empty((), device=dev)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}")
    print(f"{'m':>5} {'rows':>6} {'routing':7} {'cache':5} {'old us':>8} {'new us':>8} {'new/old':>7}  exact")

    for m in [int(x) for x in args.ms.split(",")]:
        if m in REAL_M:
            countss = [c for _, _, c in load_routing(DATA / "rows_per_expert.csv", m, set(), 0)][:args.calls]
            kind = "real"
        else:
            countss = [random_counts(m, rng) for _ in range(args.calls)]
            kind = "random"
        res = {c: ([], []) for c in args.cache.split(",")}
        exact = True
        for i, counts in enumerate(countss):
            c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
            def new():
                if not args.new_standalone:
                    return fused_act_quant_xpu("silu", c.gemm1_out, "mxfp8", c.desc, c.padded)
                q = torch.empty((c.rows, INTER), dtype=torch.float8_e4m3fn, device=dev)
                s = torch.empty((c.padded, INTER // 32), dtype=torch.float8_e8m0fnu, device=dev)
                torch.ops.silu_opt.run(q, c.gemm1_out, s, c.desc, 0, 0, None)
                return q, s
            q_old = torch.empty((c.rows, INTER), dtype=torch.float8_e4m3fn, device=dev)
            s_old = torch.empty((c.padded, INTER // 32), dtype=torch.float8_e8m0fnu, device=dev)
            def old():
                torch.ops.silu_old.run(q_old, c.gemm1_out, s_old, c.desc)
            old()
            q_new, s_new = new()
            used = int(c.desc[1, -1].item()) * (INTER // 32)
            exact &= torch.equal(q_new.view(torch.uint8), q_old.view(torch.uint8)) and torch.equal(
                s_new.view(torch.uint8).flatten()[:used], s_old.view(torch.uint8).flatten()[:used])
            for cache, (o, n) in res.items():
                pre = (lambda: torch.sum(flush, dim=0, out=sink)) if cache == "clean" else (lambda: None)
                o.append(time_us(old, pre, args.warmup, args.iters, "silu_and_mul_mxfp8_quant"))
                n.append(time_us(new, pre, args.warmup, args.iters, "silu_and_mul_mxfp8_quant"))
            del c
        for cache, (o, n) in res.items():
            uo, un = statistics.fmean(o), statistics.fmean(n)
            print(f"{m:5d} {m * TOP_K:6d} {kind:7} {cache:5} {uo:8.2f} {un:8.2f} {un / uo:7.2f}  "
                  f"{'yes' if exact else 'NO'}", flush=True)
        torch.xpu.empty_cache()


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qwen3-30B-A3B dense mxfp8 GEMMs (qkv_proj, o_proj) at m=4096 on CRI SKU1.

Same call as the served model (vllm/model_executor/kernels/linear/mxfp8/xpu.py,
XPUMxFp8LinearKernel.apply_weights):

  torch.ops._xpu_C.fp8_gemm(x_fp8 [M, K], weight.t() [K, N] (stored [N, K]: "ba"),
                            bf16, x_scale [M, K/32] e8m0, weight_scale.t() [K/32, N] e8m0, None)

For both shapes vllm-xpu-kernels routes this to oneDNN (ONEDNN_VERBOSE: matmul
jit:gemm:any, src f8_e4m3 ab, wei f8_e4m3 ba, dst bf16, scales src0:e8m0:1x32 +
wei:e8m0:32x1; gemm_accepts_strided_a_scale() is False, so A scales are
row-major). The same problem in benchdnn is in run_benchdnn.sh.

  qkv_proj  M=4096 K=2048 N=5120   85.9 GFLOP
  o_proj    M=4096 K=4096 N=2048   68.7 GFLOP

--cache  warm: back to back;  clean: read a 128 MB buffer before every call
--m      extra M values to sweep (same N, K)

  python gemm_bench.py --device 3
"""

from __future__ import annotations

import argparse
import csv
import statistics
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"
SHAPES = {"qkv_proj": (2048, 5120), "o_proj": (4096, 2048)}  # (K, N)
FLUSH_BYTES = 128 << 20


def rand_fp8(shape, dev, gen):
    mag = torch.randint(0x20, 0x60, shape, dtype=torch.uint8, device=dev, generator=gen)
    sign = torch.randint(0, 2, shape, dtype=torch.uint8, device=dev, generator=gen) << 7
    return (mag | sign).view(torch.float8_e4m3fn)


def e8m0(shape, dev):
    return torch.full(shape, 127, dtype=torch.uint8, device=dev).view(torch.float8_e8m0fnu)


def profile(fn, pre, warmup, iters):
    for _ in range(warmup):
        pre()
        fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre()
            fn()
        torch.xpu.synchronize()
    us = []
    for ev in prof.events():
        if ev.device_type == torch.autograd.DeviceType.XPU and "gemm" in ev.name:
            us.append(ev.time_range.elapsed_us())
    return statistics.fmean(us), min(us)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--layers", default="qkv_proj,o_proj")
    p.add_argument("--m", default="4096", help="comma list of M")
    p.add_argument("--cache", default="warm,clean")
    p.add_argument("--model-csv", default=str(DATA / "model_kernels_m4096.csv"))
    p.add_argument("--peak-tflops", type=float, default=1310.0, help="fp8 peak, SKU1 @ 2500 MHz")
    p.add_argument("--warmup", type=int, default=10)
    p.add_argument("--iters", type=int, default=100)
    p.add_argument("--device", type=int, default=0)
    args = p.parse_args()

    import vllm_xpu_kernels._xpu_C  # noqa: F401  (registers torch.ops._xpu_C)

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    flush = torch.empty(FLUSH_BYTES // 4, dtype=torch.float32, device=dev)
    sink = torch.empty((), dtype=torch.float32, device=dev)

    model = {}
    with open(args.model_csv, newline="") as f:
        for r in csv.DictReader(f):
            if r["kernel"] == "gemm_kernel" and r["step"] != "0":
                model.setdefault(r["op"], []).append(float(r["us"]))
    print(f"device={args.device} ({torch.xpu.get_device_name(args.device)}) "
          f"peak={args.peak_tflops:.0f} TFLOPS fp8")
    print(f"\n{'layer':9} {'M':>6} {'K':>5} {'N':>5} {'cache':6} {'avg us':>8} {'min us':>8} "
          f"{'TFLOPS':>7} {'MFU':>6} {'model us':>9}")
    for name in args.layers.split(","):
        k, n = SHAPES[name]
        w = rand_fp8((n, k), dev, gen)                      # checkpoint [N, K]
        ws = e8m0((k // 32, n), dev)                         # contiguous [K/32, N]
        for m in (int(x) for x in args.m.split(",")):
            a = rand_fp8((m, k), dev, gen)
            a_s = e8m0((m, k // 32), dev)                    # row-major A scales
            for cache in args.cache.split(","):
                pre = (lambda: torch.sum(flush, dim=0, out=sink)) if cache == "clean" else (lambda: None)
                avg, mn = profile(lambda: torch.ops._xpu_C.fp8_gemm(a, w.t(), torch.bfloat16, a_s, ws, None),
                                  pre, args.warmup, args.iters)
                tf = 2 * m * n * k / avg / 1e6
                mo = statistics.fmean(model[name]) if m == 4096 and name in model else float("nan")
                print(f"{name:9} {m:6d} {k:5d} {n:5d} {cache:6} {avg:8.1f} {mn:8.1f} {tf:7.0f} "
                      f"{100 * tf / args.peak_tflops:5.1f}% {mo:9.1f}", flush=True)


if __name__ == "__main__":
    main()

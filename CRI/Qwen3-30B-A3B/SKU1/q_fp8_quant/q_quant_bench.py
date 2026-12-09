#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qwen3-30B-A3B attention query fp8 quant at m=4096 on CRI SKU1.

The attention layer (VLLM_XPU_SUPPORT_FP8_QUERY=1, fp8 KV cache) quantizes the
query before the KV write and the FMHA kernels:

  qkv   = qkv_proj(x)                       [4096, 5120] bf16 (q 4096 | k 512 | v 512)
  fused_qk_norm_rope(qkv, ...)              q/k per-head RMSNorm + RoPE, in place
  q_fp8 = scaled_fp8_quant(qkv[:, :4096], q_scale, group_shape=(-1, -1))
          -> scaled_fp8_quant_kernel_strided_group_shape_vec<bf16, e4m3, false, 8, 4>

i.e. a static per-tensor quant of a strided [4096, 4096] view (row stride 5120).
Minimal traffic: read 33.6 MB bf16 + write 16.8 MB fp8 = 50.3 MB.

--layout  strided: the qkv view, like the model;  contiguous: a dense [4096, 4096] copy
--cache   warm:  back to back
          clean: read a 128 MB buffer before every call (clean L2)
          chain: fused_qk_norm_rope on qkv before every call, like the model
                 (it rewrites q and k in place and leaves them dirty in L2)
Compared with the in-model per-call times (../data/model_kernels_m4096.csv,
op attn / kernel scaled_fp8_quant).

  python q_quant_bench.py --device 3
"""

from __future__ import annotations

import argparse
import csv
import itertools
import statistics
from collections import defaultdict
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"
M, NQ, NKV, HD = 4096, 32, 4, 128
FLUSH_BYTES = 128 << 20


def profile(fn, pre, warmup, iters, key):
    for _ in range(warmup):
        pre()
        fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre()
            fn()
        torch.xpu.synchronize()
    us = 0.0
    for ev in prof.key_averages():
        if key in ev.key:
            us += (getattr(ev, "self_device_time_total", None) or ev.self_xpu_time_total) / iters
    return us


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--layout", default="strided,contiguous")
    p.add_argument("--cache", default="warm,clean,chain")
    p.add_argument("--model-csv", default=str(DATA / "model_kernels_m4096.csv"))
    p.add_argument("--peak-gbs", type=float, default=1536.0)
    p.add_argument("--warmup", type=int, default=5)
    p.add_argument("--iters", type=int, default=50)
    p.add_argument("--device", type=int, default=0)
    args = p.parse_args()

    from vllm import _custom_ops as ops

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    bf16 = torch.bfloat16
    qkv = torch.randn((M, (NQ + 2 * NKV) * HD), dtype=bf16, device=dev, generator=gen)
    q_dense = torch.randn((M, NQ * HD), dtype=bf16, device=dev, generator=gen)
    scale = torch.ones(1, dtype=torch.float32, device=dev)
    q_w = torch.ones(HD, dtype=bf16, device=dev)
    k_w = torch.ones(HD, dtype=bf16, device=dev)
    cos_sin = torch.randn((8192, HD), dtype=bf16, device=dev, generator=gen)
    positions = torch.arange(M, dtype=torch.int64, device=dev)
    flush = torch.empty(FLUSH_BYTES // 4, dtype=torch.float32, device=dev)
    sink = torch.empty((), dtype=torch.float32, device=dev)

    def pre(mode):
        if mode == "clean":
            torch.sum(flush, dim=0, out=sink)
        elif mode == "chain":
            ops.fused_qk_norm_rope(qkv, NQ, NKV, NKV, HD, 1e-6, q_w, k_w, cos_sin, True, positions)

    model = []
    with open(args.model_csv, newline="") as f:
        model = [float(r["us"]) for r in csv.DictReader(f)
                 if r["op"] == "attn" and r["kernel"] == "scaled_fp8_quant" and r["step"] != "0"]
    m_us = statistics.fmean(model)
    nbytes = M * NQ * HD * (2 + 1)
    print(f"device={args.device} ({torch.xpu.get_device_name(args.device)}) q [{M}, {NQ * HD}] bf16 -> fp8, "
          f"{nbytes / 1e6:.1f} MB minimal traffic")
    print(f"\n{'layout':11} {'cache':6} {'us':>8} {'GB/s':>7} {'MBU':>6} {'bench/model':>12}")
    print(f"{'model':11} {'':6} {m_us:8.2f} {nbytes / m_us / 1e3:7.0f} "
          f"{100 * nbytes / m_us / 1e3 / args.peak_gbs:5.1f}%   ({len(model)} calls)")
    for layout, cache in itertools.product(args.layout.split(","), args.cache.split(",")):
        x = qkv[:, : NQ * HD] if layout == "strided" else q_dense
        us = profile(lambda: ops.scaled_fp8_quant(x, scale, group_shape=(-1, -1)),
                     lambda: pre(cache), args.warmup, args.iters, "scaled_fp8_quant")
        gbs = nbytes / us / 1e3
        print(f"{layout:11} {cache:6} {us:8.2f} {gbs:7.0f} {100 * gbs / args.peak_gbs:5.1f}% "
              f"{100 * us / m_us:11.1f}%", flush=True)


if __name__ == "__main__":
    main()

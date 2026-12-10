#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""RemapByteRowBlocks probes (rbb_probe.cpp), m=4096, H=2048, top-8, real routing of
step 1555. µs per call and GB/s over the minimal traffic (8.4 MB read + 67 MB written).
Exact variants are checked against the installed remap's copy of the same call.

--cache clean: 128 MB read before every call; warm: back to back;
        norm:  post layernorm (fused_add_rms_norm) before every call, the model's state.

  bash build.sh && python bench_probe.py --device 0
"""
from __future__ import annotations

import argparse
import statistics
import sys
from collections import defaultdict
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from moe_kernels_bench import DATA, HIDDEN, Call, Pre, load_routing  # noqa: E402

VARIANTS = {  # id: (description, exact copy)
    0: ("repo RemapByteRowBlocks (uncached stores)", True),
    1: ("same, cached stores", True),
    9: ("same, .uc.uc.wb stores", True),
    4: ("2 tokens a work-group", True),
    5: ("4 tokens a work-group", True),
    6: ("8 tokens a work-group", True),
    2: ("stores only (no load), uncached", False),
    10: ("stores only (no load), cached", False),
    3: ("contiguous destination, uncached", False),
    11: ("contiguous destination, cached", False),
}


def time_us(fn, pre, iters, keep):
    for _ in range(3):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    return sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
               if keep(e.key)) / iters


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--layers", type=int, default=8)
    p.add_argument("--variants", default=",".join(map(str, VARIANTS)))
    p.add_argument("--cache", default="clean,warm,norm")
    p.add_argument("--iters", type=int, default=20)
    args = p.parse_args()
    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "librbb_probe.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    pre_ = Pre(dev, gen)
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, {1555}, args.layers)
    variants = [int(v) for v in args.variants.split(",")]
    res = defaultdict(list)
    bad = defaultdict(int)
    for i, (_, _, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        c.remap()
        torch.xpu.synchronize()
        ref = c.r_hidden.view(torch.uint8).clone()
        out = torch.empty_like(ref)
        src = c.hidden.view(torch.uint8)
        nbytes = src.numel() + ref.numel()
        a = torch.empty(nbytes // 2, dtype=torch.uint8, device=dev)
        b = torch.empty_like(a)
        for v in variants:
            if VARIANTS[v][1]:
                out.fill_(0xAA)
                torch.ops.rbb_probe.run(out, src, c.u2p, v)
                torch.xpu.synchronize()
                if not torch.equal(out, ref):
                    bad[v] += 1
            for cache in args.cache.split(","):
                pre = lambda: pre_(cache, "remap", c)
                us = time_us(lambda: torch.ops.rbb_probe.run(out, src, c.u2p, v), pre, args.iters,
                             lambda k: "rbb_probe" in k)
                res[(cache, f"v{v:<2} {VARIANTS[v][0]}")].append((us, nbytes))
        for cache in args.cache.split(","):
            pre = lambda: pre_(cache, "remap", c)
            other = lambda k: ("copy" in k.lower() or "memcpy" in k.lower() or "fill" in k.lower())
            res[(cache, f"torch copy {nbytes / 2e6:.1f} -> {nbytes / 2e6:.1f} MB (cached)")].append(
                (time_us(lambda: b.copy_(a), pre, args.iters, other), nbytes))
            res[(cache, f"torch fill {ref.numel() / 1e6:.1f} MB (cached, write only)")].append(
                (time_us(lambda: out.fill_(3), pre, args.iters, other), ref.numel()))
        del c
        torch.xpu.empty_cache()
    for (cache, label), r in res.items():
        us = statistics.fmean(x[0] for x in r)
        gbs = statistics.fmean(x[1] for x in r) / us / 1e3
        v = int(label[1:3]) if label.startswith("v") else None
        flag = f"  MISMATCH in {bad[v]} calls" if v is not None and bad.get(v) else ""
        print(f"{cache:6} {us:7.1f} us {gbs:6.0f} GB/s  {label}{flag}")


if __name__ == "__main__":
    main()

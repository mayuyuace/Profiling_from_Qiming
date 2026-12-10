#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Floor of ScaleRemapQuad at m=4096 (probes.cpp), real routing of step 1555.

Prints µs per call of each probe plus torch references for the same byte counts
(copy of 2.5 MB, fill of the 2.1 MB surface). Exact probes are checked against the
installed remap_hidden_states of the same call.

  bash build_probe.sh && python bench_probe.py --device 0 --layers 8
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
from moe_kernels_bench import DATA, HIDDEN, FLUSH_BYTES, Call, load_routing  # noqa: E402

SCALE_K = HIDDEN // 32
PROBES = [  # (label, mode, groups, exact)
    ("6 real kernel (v4)", 6, 0, True),
    ("0 store only (host table, no loads)", 0, 0, False),
    ("7 store only, 64 B aligned runs (table load kept)", 7, 0, False),
    ("8 store only, 64 B aligned runs, no table", 8, 0, False),
    ("1 + src loads, rows without p2u", 1, 0, False),
    ("2 + p2u (host table, no desc/SLM/search)", 2, 0, True),
    ("3 search on global desc (no SLM/barrier)", 3, 0, True),
    ("5 real loads, no stores", 5, 0, False),
    ("4 persistent, 128 WGs", 4, 128, True),
    ("4 persistent, 256 WGs", 4, 256, True),
    ("4 persistent, 512 WGs", 4, 512, True),
    ("4 persistent, 1024 WGs", 4, 1024, True),
]


def qinfo_table(c):
    d = c.desc.long().cpu()
    raw, pad = d[0], d[1]
    ne = raw.numel() - 1
    quads = (c.rows + 3 * ne + 3) // 4
    p = torch.arange(quads) * 4
    e = (torch.searchsorted(pad, p, right=True) - 1).clamp(max=ne - 1)
    m = p - pad[e]
    live = (raw[e + 1] - raw[e] - m).clamp(max=4)
    q = torch.stack([pad[e] * SCALE_K + m, pad[e + 1] - pad[e], raw[e] + m, live], 1)
    q[p >= pad[ne]] = torch.tensor([0, 4, 0, -1])
    return q.int().contiguous().to(c.desc.device)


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
    p.add_argument("--cache", default="clean,warm")
    p.add_argument("--iters", type=int, default=20)
    args = p.parse_args()
    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libscale_remap_probe.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    flush = torch.randn(FLUSH_BYTES // 4, device=dev, generator=gen)
    sink = torch.empty((), device=dev)
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, {1555}, args.layers)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}, {len(calls)} calls")
    res = defaultdict(list)
    bad = defaultdict(int)
    for i, (_, _, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        c.scale = torch.randint(0, 255, c.scale.shape, dtype=torch.uint8, device=dev,
                                generator=gen).view(torch.float8_e8m0fnu)
        c.remap()
        torch.xpu.synchronize()
        used = int(c.desc[1, -1].item()) * SCALE_K
        ref = c.r_scale.view(torch.uint8).flatten()[:used]
        qi = qinfo_table(c)
        src = c.scale.view(torch.uint8)
        dst = torch.empty_like(c.r_scale).view(torch.uint8)
        nbytes = c.m * SCALE_K + used + c.rows * 4
        a = torch.empty(nbytes, dtype=torch.uint8, device=dev)
        b = torch.empty_like(a)
        surf = torch.empty(used, dtype=torch.uint8, device=dev)
        for cache in args.cache.split(","):
            def pre():
                if cache == "clean":
                    torch.sum(flush, dim=0, out=sink)
            for label, mode, groups, exact in PROBES:
                fn = lambda: torch.ops.scale_remap_probe.run(dst, src, c.p2u, c.desc, qi, mode, groups)
                if exact and cache == "clean":
                    dst.fill_(0xAA); fn(); torch.xpu.synchronize()
                    if not torch.equal(dst.flatten()[:used], ref):
                        bad[label] += 1
                res[(cache, label)].append(time_us(fn, pre, args.iters, lambda k: "scale_remap_probe" in k))
            not_flush = lambda k: "reduce" not in k.lower() and "sum" not in k.lower()
            res[(cache, f"torch copy {nbytes / 1e6:.2f} MB")].append(
                time_us(lambda: b.copy_(a), pre, args.iters, not_flush))
            res[(cache, f"torch fill {used / 1e6:.2f} MB")].append(
                time_us(lambda: surf.fill_(7), pre, args.iters, not_flush))
        del c
        torch.xpu.empty_cache()
    for (cache, label), v in res.items():
        flag = f"  MISMATCH in {bad[label]} calls" if bad.get(label) else ""
        print(f"{cache:6} {statistics.fmean(v):7.2f} us  {label}{flag}")


if __name__ == "__main__":
    main()

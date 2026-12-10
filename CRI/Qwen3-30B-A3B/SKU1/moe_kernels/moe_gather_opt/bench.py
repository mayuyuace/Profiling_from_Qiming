#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""moe_gather analysis at m=4096 (Qwen3-30B-A3B: hidden 2048, 128 experts, top-8).

Real per-layer routing of step 1555 (moe_kernels_bench.Call: the installed
remap_hidden_states builds u2p / p2u). Every config is checked against the
installed torch.ops._moe_C.moe_gather (bit-exact for repo-template configs).

  python bench.py --device 1 --layers 8 --cache clean,chain --groups all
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
from moe_kernels_bench import DATA, FLUSH_BYTES, HIDDEN, TOP_K, Call, load_routing  # noqa: E402

PEAK = 1536.0


def configs(groups):
    P = torch.ops.gather_probe.run
    C = []

    def add(g, name, fn, kind="exact"):
        if g in groups or "all" in groups:
            C.append((name, fn, kind))

    add("base", "installed op", lambda c: torch.ops._moe_C.moe_gather(c.out, c.gemm2_out, c.topk_w, c.u2p, 128, c.p2u))
    add("base", "v0 repo launcher", lambda c: P(c.out, c.gemm2_out, c.topk_w, c.u2p, c.p2u, 0, 0, 0, 0, 0, 0))
    add("base", "v1 = launcher pick (rg 320, 64B, sparse, swz auto)",
        lambda c: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, 0, 64, 1, -1, 320))
    add("base", "v2 ordered (p2u order)", lambda c: P(c.out, c.gemm2_out, c.topk_w, c.u2p, c.p2u, 2, 0, 0, 0, 0, 0))
    # launcher knobs
    for rg in (64, 128, 192, 256, 320, 512, 1024):
        add("rg", f"rg wg={rg:4d} 64B sparse swz", lambda c, rg=rg: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, 0, 64, 1, -1, rg))
    for swz in (-1, 0):
        for sp in (1, 0):
            for lanes in (64, 128, 256):
                for by in (16, 32, 64):
                    add("sweep", f"lanes={lanes:3d} {by:2d}B sparse={sp} swz={'auto' if swz < 0 else 'off'}",
                        lambda c, l=lanes, b=by, s=sp, z=swz: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, l, b, s, z, 0))
            add("sweep", f"rg320 64B sparse={sp} swz={'auto' if swz < 0 else 'off'}",
                lambda c, s=sp, z=swz: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, 0, 64, s, z, 320))
    # isolation: full / read-only / write-only, plus contiguous sources
    for lanes, by, wg in ((64, 64, 64), (64, 64, 256), (128, 32, 256), (256, 16, 256)):
        tag = f"lanes={lanes} {by}B wg={wg}"
        add("iso", f"iso full      {tag}", lambda c, l=lanes, b=by, w=wg: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 10, l, b, 0, 0, w), "loose")
        add("iso", f"iso read-only {tag}", lambda c, l=lanes, b=by, w=wg: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 11, l, b, 0, 0, w), "none")
        add("iso", f"iso write-only{tag}", lambda c, l=lanes, b=by, w=wg: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 12, l, b, 0, 0, w), "none")
        add("iso", f"iso full CONTIG src {tag}", lambda c, l=lanes, b=by, w=wg: P(c.out, c.gemm2_out, c.topk_w, c.ident, None, 10, l, b, 0, 0, w), "none")
        add("iso", f"iso rd-only CONTIG {tag}", lambda c, l=lanes, b=by, w=wg: P(c.out, c.gemm2_out, c.topk_w, c.ident, None, 11, l, b, 0, 0, w), "none")
    for lanes, by in ((256, 16), (256, 32), (128, 32), (64, 64), (128, 64), (256, 64)):
        tag = f"lanes={lanes} {by}B wg=256"
        add("guard", f"iso full       {tag}", lambda c, l=lanes, b=by: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 10, l, b, 0, 0, 256), "loose")
        add("guard", f"iso full+GUARD {tag}", lambda c, l=lanes, b=by: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 13, l, b, 0, 0, 256), "loose")
        add("guard", f"repo lanes={lanes} {by}B swz off", lambda c, l=lanes, b=by: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, l, b, 1, 0, 0)) if by <= 64 else None
    for vec, lanes in ((8, 256), (16, 128), (16, 256)):
        for kb in (1, 2, 4, 8):
            add("dense", f"dense {vec * 2:2d}B lanes={lanes} KB={kb}",
                lambda c, v=vec, l=lanes, k=kb: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 20, v, l, k, 0, 0))
    for vec in (8, 16):
        for wgs in (64, 128, 256, 512, 1024, 2048):
            add("dense", f"pipe  {vec * 2:2d}B persistent wgs={wgs}",
                lambda c, v=vec, g=wgs: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 21, v, 0, 0, 0, g))
    add("dense", "repo lanes=256 32B swz off", lambda c: P(c.out, c.gemm2_out, c.topk_w, c.u2p, None, 1, 256, 32, 1, 0, 0))
    add("iso", "repo pick, CONTIG src (identity u2p)", lambda c: P(c.out, c.gemm2_out, c.topk_w, c.ident, None, 1, 0, 64, 1, -1, 320), "none")
    add("iso", "repo pick, swz off, CONTIG src", lambda c: P(c.out, c.gemm2_out, c.topk_w, c.ident, None, 1, 0, 64, 1, 0, 320), "none")
    add("ref", "torch sum(view[m,8,h]) contiguous", lambda c: torch.sum(c.gemm2_out.view(c.m, TOP_K, HIDDEN), dim=1, out=c.out), "none")
    add("ref", "torch copy 75.5 MB (151 MB moved)", lambda c: c.cpdst.copy_(c.cpsrc), "none")
    add("ref", "torch fill 16.8 MB (write)", lambda c: c.out.fill_(0), "none")
    return C


class Pre:
    def __init__(self, dev):
        self.buf = torch.randn(FLUSH_BYTES // 4, device=dev)
        self.sink = torch.empty((), device=dev)

    def __call__(self, mode, c):
        if mode == "clean":
            torch.sum(self.buf, dim=0, out=self.sink)
        elif mode == "chain":
            c.gemm2_out.copy_(c.gemm2_scratch)  # producer writes the 134 MB gemm2 out


def prof(fn, pre, warm, iters):
    for _ in range(warm):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as p:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    out = defaultdict(float)
    for ev in p.key_averages():
        us = getattr(ev, "self_device_time_total", 0.0) or getattr(ev, "self_xpu_time_total", 0.0)
        if us:
            out[ev.key] += us / iters
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", type=int, default=1)
    ap.add_argument("--layers", type=int, default=8)
    ap.add_argument("--steps", default="1555")
    ap.add_argument("--cache", default="clean,chain")
    ap.add_argument("--groups", default="all")
    ap.add_argument("--assign", default="random")
    ap.add_argument("--iters", type=int, default=10)
    a = ap.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libgather_probe.so"))
    torch.xpu.set_device(a.device)
    dev = torch.device("xpu", a.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    steps = {int(s) for s in a.steps.split(",") if s}
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, steps, a.layers)
    info = torch.ops.gather_probe.info(4096, HIDDEN)
    print(f"device {a.device} {torch.xpu.get_device_name(a.device)}: swizzle rows={info[0]} "
          f"channels={info[1]} is_cri={info[2]}; {len(calls)} layers, assign={a.assign}", flush=True)
    pre = Pre(dev)
    C = configs(set(a.groups.split(",")))
    res = defaultdict(list)
    for i, (step, layer, counts) in enumerate(calls):
        c = Call(counts, a.assign, seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        c.gemm2_scratch = c.gemm2_out.clone()
        c.ident = torch.arange(c.m * TOP_K, dtype=torch.int32, device=dev).view(c.m, TOP_K)
        n = (c.m * TOP_K * HIDDEN * 2 + c.m * HIDDEN * 2) // 4  # read + write = 151 MB
        c.cpsrc = torch.empty(n, dtype=torch.bfloat16, device=dev)
        c.cpdst = torch.empty_like(c.cpsrc)
        torch.ops._moe_C.moe_gather(c.out, c.gemm2_out, c.topk_w, c.u2p, 128, c.p2u)
        ref = c.out.clone()
        for name, fn, kind in C:
            c.out.zero_(); fn(c); torch.xpu.synchronize()
            if kind == "exact" and not torch.equal(c.out, ref):
                print(f"  MISMATCH {name}: max diff {(c.out.float() - ref.float()).abs().max().item()}")
            elif kind == "loose":
                d = (c.out.float() - ref.float()).abs().max().item()
                if d > 0.05 * ref.float().abs().max().item():
                    print(f"  MISMATCH {name}: max diff {d}")
        pre_t = {m: prof(lambda: None, lambda m=m: pre(m, c), 2, a.iters) for m in a.cache.split(",")}
        for name, fn, _ in C:
            for mode in a.cache.split(","):
                per = prof(lambda: fn(c), lambda: pre(mode, c), 3, a.iters)
                res[(name, mode)].append(sum(per.values()) - sum(pre_t[mode].values()))
        print(f"  layer {layer} done", flush=True)
        del c
        torch.xpu.empty_cache()

    nbytes = 4096 * TOP_K * HIDDEN * 2 + 4096 * TOP_K * 8 + 4096 * HIDDEN * 2
    modes = a.cache.split(",")
    print(f"\nus per call, mean over {len(calls)} layers; GB/s and MBU use {nbytes / 1e6:.0f} MB (gather bytes)")
    print(f"{'config':58}" + "".join(f"{m:>9} {'GB/s':>6} {'MBU':>5}" for m in modes))
    for name, _, _ in C:
        line = f"{name:58}"
        for m in modes:
            t = statistics.fmean(res[(name, m)])
            line += f"{t:9.1f} {nbytes / t / 1e3:6.0f} {nbytes / t / 1e3 / PEAK * 100:4.0f}%"
        print(line)


if __name__ == "__main__":
    main()

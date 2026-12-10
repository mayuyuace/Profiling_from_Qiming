#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Launcher rule check for dense MoE gather (128 experts, top-8, bf16).

For each (m, hidden) the repo launcher (variant 0, ordered path enabled via p2u
like the model) is compared with repo-template direct configs. Random routing:
each token picks 8 distinct experts uniformly. All configs are checked
bit-exact against the installed op.

  python bench_shapes.py --device 1
"""
from __future__ import annotations

import argparse
import statistics
from collections import defaultdict
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
E, K = 128, 8

CONFIGS = [  # name, (lanes, bytes, swizzle)
    ("256L 32B swz off", (256, 32, 0)),
    ("256L 32B swz auto", (256, 32, -1)),
    ("128L 32B swz off", (128, 32, 0)),
    ("256L 64B swz off", (256, 64, 0)),
    ("128L 64B swz off", (128, 64, 0)),
    ("rg320 64B swz off", (0, 64, 0)),
]


def setup(m, h, dev, gen):
    ids = torch.rand((m, E), device=dev, generator=gen).argsort(dim=1)[:, :K].int()
    flat = ids.flatten()
    order = torch.argsort(flat, stable=True)
    u2p = torch.empty_like(flat)
    u2p[order] = torch.arange(m * K, dtype=torch.int32, device=dev)
    return dict(
        inp=torch.randn((m * K, h), dtype=torch.bfloat16, device=dev, generator=gen),
        w=torch.rand((m, K), dtype=torch.float32, device=dev, generator=gen),
        u2p=u2p.view(m, K).contiguous(), p2u=(order // K).int().contiguous(),
        out=torch.empty((m, h), dtype=torch.bfloat16, device=dev))


def prof(fn, pre, iters=10):
    for _ in range(3):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as p:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    return sum((getattr(e, "self_device_time_total", 0.0) or 0.0) / iters
               for e in p.key_averages() if "Gather" in e.key)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", type=int, default=1)
    ap.add_argument("--ms", default="2048,4096,8192,16384")
    ap.add_argument("--hiddens", default="2048,3072,4096")
    ap.add_argument("--seeds", type=int, default=2)
    a = ap.parse_args()
    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    torch.ops.load_library(str(HERE / "libgather_probe.so"))
    P = torch.ops.gather_probe.run
    torch.xpu.set_device(a.device)
    dev = torch.device("xpu", a.device)
    flush = torch.randn(32 << 20, device=dev)
    sink = torch.empty((), device=dev)
    pre = lambda: torch.sum(flush, dim=0, out=sink)  # noqa: E731  clean L2 (128 MB read)
    print(f"device {a.device} {torch.xpu.get_device_name(a.device)}, clean L2, {a.seeds} routings/shape, "
          f"µs (GB/s)", flush=True)
    names = ["repo launcher"] + [n for n, _ in CONFIGS]
    print(f"{'m':>6} {'hidden':>6} " + "".join(f"{n:>20}" for n in names) + f"{'best vs repo':>14}")
    for h in map(int, a.hiddens.split(",")):
        for m in map(int, a.ms.split(",")):
            t = defaultdict(list)
            nbytes = m * K * h * 2 + m * h * 2 + m * K * 8
            for s in range(a.seeds):
                gen = torch.Generator(device=dev).manual_seed(s)
                d = setup(m, h, dev, gen)
                torch.ops._moe_C.moe_gather(d["out"], d["inp"], d["w"], d["u2p"], E, d["p2u"])
                ref = d["out"].clone()
                fns = {"repo launcher": lambda: P(d["out"], d["inp"], d["w"], d["u2p"], d["p2u"], 0, 0, 0, 0, 0, 0)}
                for n, (lanes, by, swz) in CONFIGS:
                    rg = 320 if lanes == 0 else 0
                    fns[n] = (lambda l=lanes, b=by, z=swz, r=rg:
                              P(d["out"], d["inp"], d["w"], d["u2p"], None, 1, l, b, 1, z, r))
                for n, fn in fns.items():
                    d["out"].zero_(); fn(); torch.xpu.synchronize()
                    if not torch.equal(d["out"], ref):
                        print(f"  MISMATCH m={m} h={h} {n}")
                    t[n].append(prof(fn, pre))
                del d
                torch.xpu.empty_cache()
            mean = {n: statistics.fmean(v) for n, v in t.items()}
            best = min(CONFIGS, key=lambda c: mean[c[0]])[0]
            line = f"{m:6d} {h:6d} " + "".join(
                f"{mean[n]:9.1f} ({nbytes / mean[n] / 1e3:5.0f})    " for n in names)
            line += f"  {best}: {100 * (mean[best] / mean['repo launcher'] - 1):+.1f}%"
            print(line, flush=True)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Router GEMM tile configs, m=4096: oneDNN F.linear vs the cute kernel (plain and with
the norm prologue), clean L2 (128 MB read before every call). µs per call."""
import sys
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_post_norm_split as t  # noqa: E402

torch.ops.load_library(str(HERE / "_post_norm_split.so"))
dev = torch.device("xpu", int(sys.argv[1]) if len(sys.argv) > 1 else 0)
torch.xpu.set_device(dev)
cfgs = [int(c) for c in (sys.argv[2] if len(sys.argv) > 2 else "0,1,2,3,4,5,6").split(",")]
g = torch.Generator(device=dev).manual_seed(0)
nw, gw = t.weights(20, dev)
m = 4096
x = torch.randn((m, t.H), dtype=torch.bfloat16, device=dev, generator=g)
ir = torch.rand(m, dtype=torch.float32, device=dev, generator=g)
lg = torch.empty((m, t.E), dtype=torch.bfloat16, device=dev)
flush = torch.randn(32 << 20, device=dev, generator=g)
sink = torch.empty((), device=dev)


def us(fn, key, iters=30):
    for _ in range(3):
        torch.sum(flush, dim=0, out=sink); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            torch.sum(flush, dim=0, out=sink); fn()
        torch.xpu.synchronize()
    return sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
               if key(e.key)) / iters


print(f"oneDNN F.linear: {us(lambda: torch.nn.functional.linear(x, gw), lambda k: 'gemm' in k):.1f} us")
for c in cfgs:
    a = us(lambda: torch.ops._pns.router_gemm(x, None, None, gw, lg, c), lambda k: "RouterGemm" in k)
    b = us(lambda: torch.ops._pns.router_gemm(x, ir, nw, gw, lg, c), lambda k: "RouterGemm" in k)
    print(f"cfg{c}: plain {a:6.1f}  norm prologue {b:6.1f} us")

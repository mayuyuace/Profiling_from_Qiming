#!/usr/bin/env python3
"""cute router GEMM (gate_gemm.cpp) vs oneDNN F.linear: correctness and clean-L2 time, m=4096."""
import sys

import torch

sys.path.insert(0, "/mnt/cached_oses/qiming/tmp_fused_emu/postnorm")
from bench_iso import prof  # noqa: E402

torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/cute/_gate_gemm.so")
dev = "xpu"
m, K, N = int(sys.argv[1]) if len(sys.argv) > 1 else 4096, 2048, 128
g = torch.Generator(device=dev).manual_seed(0)
x = torch.randn((m, K), dtype=torch.bfloat16, device=dev, generator=g)
W = torch.randn((N, K), dtype=torch.bfloat16, device=dev, generator=g) * 0.02
ref = torch.nn.functional.linear(x, W)
exact = x.float() @ W.float().t()
flush = torch.ones(64 << 20, dtype=torch.float32, device=dev)
sink = torch.empty((1,), dtype=torch.float32, device=dev)
pre = lambda: torch.sum(flush, dim=0, keepdim=True, out=sink)
print(f"m={m} K={K} N={N}")
print(f"{'oneDNN F.linear':24} {sum(prof(lambda: torch.nn.functional.linear(x, W), pre).values()):7.1f} us")
names = {0: "256x128x32 sg8x4 (32x32)", 1: "128x128x32 sg4x2 (32x64)", 2: "256x128x32 sg8x2 (32x64)",
         3: "512x128x32 sg16x2 (32x64)", 4: "192x128x32 sg8x4 (24x32)", 5: "128x128x32 sg8x1 (16x128)",
         6: "256x128x32 sg16x1 (16x128)", 7: "256x128x64 sg8x2 (32x64)", 8: "128x128x32 sg8x2 (16x64)"}
for cfg, name in names.items():
    out = torch.empty((m, N), dtype=torch.bfloat16, device=dev)
    try:
        torch.ops._pnmx_cute.gate_gemm(x, W, out, cfg)
        torch.xpu.synchronize()
    except Exception as e:  # noqa: BLE001
        print(f"cfg{cfg} {name:26} FAILED: {str(e).splitlines()[0][:100]}")
        continue
    err = ((out.float() - exact).abs().max() / exact.abs().max()).item()
    same = (out.view(torch.int16) == ref.view(torch.int16)).float().mean().item()
    us = sum(prof(lambda: torch.ops._pnmx_cute.gate_gemm(x, W, out, cfg), pre).values())
    print(f"cfg{cfg} {name:26} {us:7.1f} us  rel err vs fp32 {err:.1e}  bit-equal to oneDNN {100 * same:5.1f}%")

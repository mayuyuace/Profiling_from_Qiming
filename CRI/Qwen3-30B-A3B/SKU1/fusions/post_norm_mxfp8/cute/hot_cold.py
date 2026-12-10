#!/usr/bin/env python3
"""Is pass 1 compute or memory bound? Time it with the data hot in L2 (m=1024, 8 MB of input,
no flush) vs cold (256 MB flush before each call), and compare with the current kernels."""
import sys

import torch

sys.path.insert(0, "/mnt/cached_oses/qiming/tmp_fused_emu/postnorm")
from bench_iso import prof  # noqa: E402
import vllm._custom_ops  # noqa: F401,E402

torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/cute/_postnorm_mx_gate_v3.so")
dev, H, E = "xpu", 2048, 128
fi = torch.finfo(torch.float8_e4m3fn)
flush = torch.ones(64 << 20, dtype=torch.float32, device=dev)
sink = torch.empty((1,), dtype=torch.float32, device=dev)
cold = lambda: torch.sum(flush, dim=0, keepdim=True, out=sink)
hot = lambda: None
g = torch.Generator(device=dev).manual_seed(0)
for m in (1024, 4096):
    hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
    res = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
    nw = torch.rand(H, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
    gw = torch.randn((E, H), dtype=torch.bfloat16, device=dev, generator=g) * 0.02
    q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    h2 = hidden.clone()
    for name, pre in (("cold", cold), ("hot ", hot)):
        tn = sum(prof(lambda: torch.ops._C.fused_add_rms_norm(h2, res, nw, 1e-6), pre).values())
        tq = sum(prof(lambda: torch.ops._C.per_token_group_fp8_quant(
            h2, q, s, 32, 1e-10, fi.min, fi.max, True, False, False), pre).values())
        t1 = sum(prof(lambda: torch.ops._pnmx3.postnorm_mx_gate_v3(
            hidden, res, nw, gw, q, s, lg, 1e-6, 1e-10, 4, 1), pre).values())
        print(f"m={m} {name}: fused_add_rms_norm {tn:6.1f}  mxfp8 quant {tq:6.1f}  (sum {tn + tq:6.1f})  "
              f"v3 pass1 {t1:6.1f} us")

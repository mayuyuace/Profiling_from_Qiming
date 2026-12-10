#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Where the cute router GEMM and oneDNN differ on real data: compare both against the
fp64 product, to tell an accumulation-order effect from an output-rounding one."""
import sys
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_post_norm_split as t  # noqa: E402

torch.ops.load_library(str(HERE / "_post_norm_split.so"))
dev = torch.device("xpu", 0)
g = torch.Generator(device=dev).manual_seed(1)
nw, gw = t.weights(20, dev)
m = 4096
hidden = torch.randn((m, t.H), dtype=torch.bfloat16, device=dev, generator=g)
residual = torch.randn((m, t.H), dtype=torch.bfloat16, device=dev, generator=g) * 4
h, _, _, _, ref = t.reference(hidden, residual, nw, gw)
out = torch.empty_like(ref)
torch.ops._pns.router_gemm(h, None, None, gw, out, 0)
exact = (h.double() @ gw.double().t())
d = (out.view(torch.int16) != ref.view(torch.int16))
idx = d.nonzero()
print("differing:", idx.shape[0])
e = exact[d].cpu()
o = out[d].double().cpu()
r = ref[d].double().cpu()
# nearest bf16 of the exact value
rn = exact.float().bfloat16()[d].double().cpu()
print("cute == round(exact):", int((o == rn).sum()), " oneDNN == round(exact):", int((r == rn).sum()))
print("|cute-exact| < |onednn-exact|:", int(((o - e).abs() < (r - e).abs()).sum()))
print("cute toward zero vs oneDNN:", int((o.abs() < r.abs()).sum()), "/", o.numel())
# distance of exact from the bf16 rounding midpoint, in units of the bf16 ulp
ulp = (torch.nextafter(rn.float().bfloat16().float(), torch.tensor(float('inf'))).double() - rn).abs()
for i in range(min(12, o.numel())):
    print(f"  exact={e[i]: .8f} cute={o[i]: .6f} onednn={r[i]: .6f}")

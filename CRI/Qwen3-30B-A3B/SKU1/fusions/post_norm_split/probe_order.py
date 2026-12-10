#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Probe the fp32 K accumulation order of the router GEMM (oneDNN F.linear vs the
cute kernel). Row r of x is all ones except +2^25 at column a_r and -2^25 at b_r;
w is all ones. A 1 added while the big value sits in the accumulator is lost, so
the output (number of surviving ones) shows which partial sums are formed."""
import sys
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
torch.ops.load_library(str(HERE / "_post_norm_split.so"))
dev = torch.device("xpu", int(sys.argv[1]) if len(sys.argv) > 1 else 0)
torch.xpu.set_device(dev)
M, K, N = 4096, 2048, 128
BIG = 2.0 ** 25
pairs = []
for a in range(0, K, 1):  # b = a + d for several d
    for d in (1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 255, 256, 257, 1023, 1024, 1025):
        if a + d < K:
            pairs.append((a, a + d))
import random
random.seed(0)
pairs = random.sample(pairs, M)
x = torch.ones((M, K), dtype=torch.float32)
for r, (a, b) in enumerate(pairs):
    x[r, a] = BIG
    x[r, b] = -BIG
x = x.to(torch.bfloat16).to(dev)
w = torch.ones((N, K), dtype=torch.bfloat16, device=dev)
ref = torch.nn.functional.linear(x, w)[:, 0].float().cpu()
out = torch.empty((M, N), dtype=torch.bfloat16, device=dev)
torch.ops._pns.router_gemm(x, None, None, w, out, int(sys.argv[2]) if len(sys.argv) > 2 else 0)
cute = out[:, 0].float().cpu()
seq = torch.tensor([float(K - 2 - (b - a - 1)) for a, b in pairs])  # strictly sequential order
print("rows where oneDNN == sequential:", int((ref == seq).sum()), "/", M)
print("rows where cute   == sequential:", int((cute == seq).sum()), "/", M)
print("rows where cute   == oneDNN    :", int((cute == ref).sum()), "/", M)
bad = [(pairs[i], float(ref[i]), float(cute[i]), float(seq[i])) for i in range(M) if ref[i] != cute[i]]
for p in sorted(bad)[:40]:
    print("  (a,b)=%s onednn=%g cute=%g seq=%g" % p)

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""How far the cute router GEMM (K2) is from oneDNN's F.linear: ulp distance of the
differing bf16 logits and the router decision (top-8 set and softmax top-8 weights,
norm_topk_prob=True as Qwen3-30B-A3B), all checkpoint layers, m=4096 / 8192."""
import sys
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import test_post_norm_split as t  # noqa: E402

torch.ops.load_library(str(HERE / "_post_norm_split.so"))
dev = torch.device("xpu", int(sys.argv[1]) if len(sys.argv) > 1 else 0)
torch.xpu.set_device(dev)
g = torch.Generator(device=dev).manual_seed(1)


def route(lg):
    p = torch.softmax(lg.float(), -1)
    w, i = torch.topk(p, t.K, -1)
    return i, w / w.sum(-1, keepdim=True)


tot = n_diff = set_diff = 0
max_ulp = 0
max_w = 0.0
for layer in t.layers_in_ckpt():
    nw, gw = t.weights(layer, dev)
    for m in (4096, 8192):
        hidden = torch.randn((m, t.H), dtype=torch.bfloat16, device=dev, generator=g)
        residual = torch.randn((m, t.H), dtype=torch.bfloat16, device=dev, generator=g) * 4
        _, _, _, _, lg_ref = t.reference(hidden, residual, nw, gw)
        _, _, _, _, lg = t.split(hidden, residual, nw, gw, 0)
        a = lg.view(torch.int16).int()
        b = lg_ref.view(torch.int16).int()
        d = (a != b)
        tot += d.numel()
        n_diff += int(d.sum())
        if d.any():
            max_ulp = max(max_ulp, int((a - b)[d].abs().max()))
        i1, w1 = route(lg)
        i0, w0 = route(lg_ref)
        set_diff += int((i1.sort(-1).values != i0.sort(-1).values).any(-1).sum())
        same = (i1 == i0).all(-1)
        if same.any():
            max_w = max(max_w, float((w1 - w0)[same].abs().max()))
print(f"logits differing: {n_diff} / {tot} ({100 * n_diff / tot:.4f}%), max {max_ulp} bf16 ulp")
print(f"tokens whose top-8 expert set differs: {set_diff} / {tot // t.E}")
print(f"max |top-8 weight diff| where the ordered top-8 agrees: {max_w:.2e}")

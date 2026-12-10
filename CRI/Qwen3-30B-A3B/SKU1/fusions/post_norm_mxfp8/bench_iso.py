#!/usr/bin/env python3
"""Isolated timing of postnorm_mx_gate (phase ablation, TM) vs the current kernels, m=4096.
A 256 MB read before every call gives a clean L2."""
import argparse
from collections import defaultdict

import torch

import vllm._custom_ops  # noqa: F401

torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/_pnmx.so")
dev = "xpu"
H, E = 2048, 128
fi = torch.finfo(torch.float8_e4m3fn)


def pack_gate(W):
    """mlp.gate.weight [E, H] -> VNNI packed [H/2, E, 2] for postnorm_mx_gate."""
    e, h = W.shape
    return W.t().contiguous().view(h // 2, 2, e).permute(0, 2, 1).contiguous()


def prof(fn, pre, iters=50, warmup=5):
    for _ in range(warmup):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as p:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    per = defaultdict(float)
    for ev in p.key_averages():
        us = getattr(ev, "self_device_time_total", None) or getattr(ev, "self_xpu_time_total", 0.0)
        if us and "reduce_kernel" not in ev.key and "Reduce" not in ev.key:
            per[ev.key[:60]] += us / iters
    return per


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--m", type=int, default=4096)
    ap.add_argument("--tms", default="8,16,32")
    ap.add_argument("--phases", default="1,2,3")
    args = ap.parse_args()
    m = args.m
    g = torch.Generator(device=dev).manual_seed(0)
    hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
    res = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
    nw = torch.rand(H, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
    gW = torch.randn((E, H), dtype=torch.bfloat16, device=dev, generator=g) * 0.02
    gwt = pack_gate(gW)
    q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    flush = torch.ones(64 << 20, dtype=torch.float32, device=dev)
    sink = torch.empty((1,), dtype=torch.float32, device=dev)
    pre = lambda: torch.sum(flush, dim=0, keepdim=True, out=sink)

    def show(name, per):
        tot = sum(per.values())
        print(f"{name:28} {tot:7.1f} us   " + "  ".join(f"{k[:40]}={v:.1f}" for k, v in per.items()))

    h2 = hidden.clone()
    show("base fused_add_rms_norm", prof(lambda: torch.ops._C.fused_add_rms_norm(h2, res, nw, 1e-6), pre))
    show("base mxfp8 quant", prof(lambda: torch.ops._C.per_token_group_fp8_quant(
        h2, q, s, 32, 1e-10, fi.min, fi.max, True, False, False), pre))
    show("base gate F.linear", prof(lambda: torch.nn.functional.linear(h2, gW), pre))
    for tm in [int(x) for x in args.tms.split(",")]:
        for ph in [int(x) for x in args.phases.split(",")]:
            show(f"pnmx tm={tm} phases={ph}", prof(lambda: torch.ops._pnmx.postnorm_mx_gate(
                hidden, res, nw, gwt, q, s, lg, 1e-6, 1e-10, tm, ph), pre))


if __name__ == "__main__":
    main()

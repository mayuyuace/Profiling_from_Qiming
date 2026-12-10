#!/usr/bin/env python3
"""v3 (cute) fused post-norm: correctness vs the current 3 kernels (real layer weights) + clean-L2 time."""
import argparse
import sys

import torch

sys.path.insert(0, "/mnt/cached_oses/qiming/tmp_fused_emu/postnorm")
import test_postnorm as tp  # noqa: E402
from bench_iso import prof  # noqa: E402

torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/cute/_postnorm_mx_gate_v3.so")
dev, H, E = "xpu", 2048, 128
CFG = {0: "WM128 sg8x2 (16x64)", 1: "WM64 sg4x2 (16x64)", 2: "WM256 sg8x2 (32x64)",
       3: "WM64 sg4x4 (16x32)", 4: "WM32 sg2x4 (16x32)"}


def run(hidden, residual, nw, gw, cfg, phases=3):
    r = residual.clone()
    m = hidden.shape[0]
    q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    torch.ops._pnmx3.postnorm_mx_gate_v3(hidden, r, nw, gw, q, s, lg, tp.EPS, tp.QEPS, cfg, phases)
    return r, q, s, lg


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cfgs", default="0,1,2,3,4")
    ap.add_argument("--ms", default="4096,1,37,300,4097")
    ap.add_argument("--bench", action="store_true")
    args = ap.parse_args()
    cfgs = [int(c) for c in args.cfgs.split(",")]
    nw, gw = tp.weights(20)
    g = torch.Generator(device=dev).manual_seed(0)
    for m in [int(x) for x in args.ms.split(",")]:
        hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
        residual = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g) * 4
        h_ref, r_ref, q_ref, s_ref, lg_ref = tp.reference(hidden, residual, nw, gw)
        for cfg in cfgs:
            r, q, s, lg = run(hidden, residual, nw, gw, cfg)
            torch.xpu.synchronize()
            qd = (q.view(torch.uint8) != q_ref.view(torch.uint8)).sum().item()
            sd = (s.view(torch.uint8) != s_ref.view(torch.uint8)).sum().item()
            ld = (lg.view(torch.int16) != lg_ref.view(torch.int16)).float().mean().item()
            rel = ((lg.float() - lg_ref.float()).abs().max() / lg_ref.float().abs().max()).item()
            agree = (tp.topset(lg) == tp.topset(lg_ref)).all(-1).float().mean().item()
            print(f"m={m:5d} cfg{cfg} {CFG[cfg]:22} residual={'eq' if torch.equal(r, r_ref) else 'DIFF'} "
                  f"q diff={qd} scale diff={sd} logits {100 * ld:5.2f}% != ref (max rel {rel:.1e}) "
                  f"top8 == ref {100 * agree:6.2f}%")
    if args.bench:
        m = 4096
        hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
        res = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
        q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
        s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
        lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
        flush = torch.ones(64 << 20, dtype=torch.float32, device=dev)
        sink = torch.empty((1,), dtype=torch.float32, device=dev)
        pre = lambda: torch.sum(flush, dim=0, keepdim=True, out=sink)
        h2 = hidden.clone()
        fi = torch.finfo(torch.float8_e4m3fn)
        base = (sum(prof(lambda: torch.ops._C.fused_add_rms_norm(h2, res, nw, 1e-6), pre).values()) +
                sum(prof(lambda: torch.ops._C.per_token_group_fp8_quant(
                    h2, q, s, 32, 1e-10, fi.min, fi.max, True, False, False), pre).values()) +
                sum(prof(lambda: torch.nn.functional.linear(h2, gw), pre).values()))
        print(f"\nclean L2, m={m}: current 3 kernels = {base:.1f} us")
        for cfg in cfgs:
            t = {ph: sum(prof(lambda: torch.ops._pnmx3.postnorm_mx_gate_v3(
                hidden, res, nw, gw, q, s, lg, 1e-6, 1e-10, cfg, ph), pre).values()) for ph in (1, 2, 3)}
            print(f"cfg{cfg} {CFG[cfg]:22} pass1 {t[1]:6.1f}  pass2 {t[2]:6.1f}  full {t[3]:6.1f} us")


if __name__ == "__main__":
    main()

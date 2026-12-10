#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""ScaleRemap (remap_hidden_states' mxfp8 scale scatter) variants, m=4096, real routing.

Loads libscale_remap_opt.so (build.sh). Inputs are those of moe_kernels_bench.py's
`remap` part (step 1555 routing, `random` assign): the installed remap_hidden_states
is run once per layer for p2u / rows_per_expert / desc and the reference scale
surface. Every variant is checked bit-exact on the used part of the padded surface
(dst pre-filled with 0xAA, so missing writes are caught) before it is timed.

--cache  clean: read 128 MB before every call (L2 clean)
         warm:  back to back
         remap: the installed remap_hidden_states before every call (its copy
                writes ~67 MB, like the model where ScaleRemap follows
                RemapHiddenStates); only this study's kernels are timed.

  python bench.py --device 0 --layers 0 --variants 0,1,2,3,4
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
from moe_kernels_bench import DATA, HIDDEN, FLUSH_BYTES, Call, load_routing  # noqa: E402

VARIANTS = {
    0: "repo ScaleRemap (copy)",
    1: "quad: 4 padded rows x 16 cols per lane, dword stores, SG16",
    2: "quad 16 cols, SG32",
    3: "quad 8 cols, SG16",
    4: "quad 32 cols, SG16",
    5: "quad 4 cols, SG16",
    6: "quad 8 cols, SG32",
    20: "ScaleRemapQuad (scale_remap_quad.h, repo-ready)",
    7: "quad 32 cols, SG32",
    8: "quad 64 cols (whole row), SG16",
    9: "quad 64 cols, SG32",
    10: "quad 32 cols, SG16, WG64",
    11: "quad 32 cols, SG32, WG64",
    12: "quad 16 cols, SG32, WG64",
    13: "quad 64 cols, SG16, WG64",
    14: "quad 32 cols, SG16, WG128",
}
SCALE_K = HIDDEN // 32


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--steps", default="1555")
    p.add_argument("--layers", type=int, default=8, help="first N layer calls (0 = all)")
    p.add_argument("--variants", default=",".join(map(str, VARIANTS)))
    p.add_argument("--cache", default="clean,warm,remap")
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=20)
    p.add_argument("--show-keys", action="store_true")
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libscale_remap_opt.so"))

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    steps = {int(s) for s in args.steps.split(",") if s}
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, steps, args.layers)
    variants = [int(x) for x in args.variants.split(",")]
    flush = torch.randn(FLUSH_BYTES // 4, device=dev, generator=gen)
    sink = torch.empty((), device=dev)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}, {len(calls)} calls")

    res = defaultdict(list)
    for i, (step, layer, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        # random scales so a wrong source row is visible
        c.scale = torch.randint(0, 255, c.scale.shape, dtype=torch.uint8, device=dev,
                                generator=gen).view(torch.float8_e8m0fnu)
        c.r_scale.view(torch.uint8).fill_(0xAA)
        dst = torch.empty_like(c.r_scale)
        used = 0
        nbytes = 0

        def run(v):
            torch.ops.scale_remap_opt.run(dst, c.scale, c.p2u, c.rows_per_expert, c.desc, v)

        for v in variants:
            # RowsPerExpertCount ranks with atomics, so p2u (the row order inside an
            # expert) changes from call to call: take the reference from the same call.
            c.remap()
            torch.xpu.synchronize()
            used = int(c.desc[1, -1].item()) * SCALE_K
            nbytes = c.m * SCALE_K + used + c.rows * 4  # src scales, dst surface, p2u
            ref = c.r_scale.view(torch.uint8).flatten()[:used].clone()
            dst.view(torch.uint8).fill_(0xAA)
            run(v)
            torch.xpu.synchronize()
            got = dst.view(torch.uint8).flatten()[:used]
            ok = torch.equal(got, ref)
            if not ok:
                print(f"  MISMATCH v{v} layer {layer}: {(got != ref).sum().item()} / {used} bytes")
            for cache in args.cache.split(","):
                def pre():
                    if cache == "clean":
                        torch.sum(flush, dim=0, out=sink)
                    elif cache == "remap":
                        c.remap()
                for _ in range(args.warmup):
                    pre(); run(v)
                torch.xpu.synchronize()
                with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                    for _ in range(args.iters):
                        pre(); run(v)
                    torch.xpu.synchronize()
                us = 0.0
                for e in prof.key_averages():
                    t = getattr(e, "self_device_time_total", 0) or 0
                    if args.show_keys and t:
                        print(f"    {t / args.iters:8.2f}  {e.key[:120]}")
                    if "scale_remap_opt" in e.key or "scale_remap_quad" in e.key:
                        us += t / args.iters
                res[(v, cache)].append((us, nbytes, ok))
        del c, dst
        torch.xpu.empty_cache()

    print(f"\n{'var':>3} {'cache':6} {'us':>8} {'GB/s':>7} {'vs v0':>6} exact  description")
    base = {cache: statistics.fmean(x[0] for x in r) for (v, cache), r in res.items() if v == 0}
    for (v, cache), r in sorted(res.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        us = statistics.fmean(x[0] for x in r)
        gbs = statistics.fmean(x[1] for x in r) / us / 1e3
        rel = f"{us / base[cache]:6.2f}" if cache in base else "   -"
        print(f"{v:3d} {cache:6} {us:8.2f} {gbs:7.0f} {rel} "
              f"{'yes' if all(x[2] for x in r) else 'NO ':5}  {VARIANTS[v]}")


if __name__ == "__main__":
    main()

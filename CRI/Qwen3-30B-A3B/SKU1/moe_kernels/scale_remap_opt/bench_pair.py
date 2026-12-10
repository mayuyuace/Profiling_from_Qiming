#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""RemapHiddenStates copy + ScaleRemap as a pair, m=4096, real routing.

Times this study's copy of the repo's fp8 RemapHiddenStates path together with
the scale scatter (the two kernels that dominate remap_hidden_states):

  0  copy + repo ScaleRemap               (two launches, = repo today)
  1  copy + quad ScaleRemap (bench.py v4)  (two launches)
  2  fused: quad scale work-groups (32 cols) launched in front of the copy
  3  fused, 16 cols

Both outputs (remapped fp8 rows and the used padded scale surface) are checked
bit-exact against the installed remap_hidden_states of the same call.

--cache  clean: read 128 MB before every call
         warm:  back to back
         norm:  post layernorm (fused_add_rms_norm, writes 2 x 16.8 MB) before
                every call, the model's dirty-L2 state (moe_kernels/README.md)

  python bench_pair.py --device 0 --layers 0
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
from moe_kernels_bench import DATA, HIDDEN, Call, Pre, load_routing  # noqa: E402

VARIANTS = {
    0: "copy + repo ScaleRemap",
    1: "copy + quad ScaleRemap (v4)",
    2: "fused copy + quad scales (32 cols)",
    3: "fused copy + quad scales (16 cols)",
}
SCALE_K = HIDDEN // 32


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--steps", default="1555")
    p.add_argument("--layers", type=int, default=8, help="first N layer calls (0 = all)")
    p.add_argument("--variants", default=",".join(map(str, VARIANTS)))
    p.add_argument("--cache", default="clean,warm,norm")
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=20)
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
    pre = Pre(dev, gen)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}, {len(calls)} calls")

    res = defaultdict(list)
    for i, (step, layer, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        c.scale = torch.randint(0, 255, c.scale.shape, dtype=torch.uint8, device=dev,
                                generator=gen).view(torch.float8_e8m0fnu)
        r_hidden = torch.empty_like(c.r_hidden)
        dst = torch.empty_like(c.r_scale)

        def run(v):
            torch.ops.scale_remap_opt.run_pair(r_hidden, c.hidden, dst, c.scale, c.p2u, c.u2p,
                                               c.rows_per_expert, c.desc, v)

        for v in variants:
            c.r_scale.view(torch.uint8).fill_(0xAA)
            c.remap()  # p2u / u2p differ per call (atomics): reference from this call
            torch.xpu.synchronize()
            used = int(c.desc[1, -1].item()) * SCALE_K
            ref_s = c.r_scale.view(torch.uint8).flatten()[:used].clone()
            dst.view(torch.uint8).fill_(0xAA)
            r_hidden.view(torch.uint8).fill_(0x55)
            run(v)
            torch.xpu.synchronize()
            ok = (torch.equal(dst.view(torch.uint8).flatten()[:used], ref_s)
                  and torch.equal(r_hidden.view(torch.uint8), c.r_hidden.view(torch.uint8)))
            if not ok:
                print(f"  MISMATCH v{v} layer {layer}")
            nbytes = c.m * HIDDEN + c.rows * HIDDEN + c.m * SCALE_K + used + c.rows * 4 * 2
            for cache in args.cache.split(","):
                for _ in range(args.warmup):
                    pre(cache, "remap", c); run(v)
                torch.xpu.synchronize()
                with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                    for _ in range(args.iters):
                        pre(cache, "remap", c); run(v)
                    torch.xpu.synchronize()
                us = sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
                         if "scale_remap_opt" in e.key) / args.iters
                res[(v, cache)].append((us, nbytes, ok))
        del c, dst, r_hidden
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

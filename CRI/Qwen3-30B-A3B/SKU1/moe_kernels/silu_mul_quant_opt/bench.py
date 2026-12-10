#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""silu_and_mul_mxfp8_quant (MoE scale layout) variants, m=4096, real routing.

Loads libsilu_opt.so (build.sh) and times every variant on the same inputs
as moe_kernels_bench.py's `act` part: gemm1 out [32768, 1536] bf16, desc from
the installed remap_hidden_states, per-layer routing of step 1555.
Every variant is first checked bit-exact (fp8 out + the used scale surface)
against the installed op (fused_act_quant_xpu "silu"/"mxfp8").

  python bench.py --device 0 --layers 8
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
from moe_kernels_bench import (DATA, INTER, NUM_EXPERTS, FLUSH_BYTES,  # noqa: E402
                               Call, load_routing)

VARIANTS = {
    0: "repo kernel (baseline)",
    1: "U=1 precise, per-lane binary search",
    2: "U=1 precise, sub-group expert lookup",
    3: "U=2 precise, sub-group lookup",
    4: "U=4 precise, sub-group lookup",
    5: "U=1 fast-exp, sub-group lookup",
    6: "U=2 fast-exp, sub-group lookup",
    7: "U=4 fast-exp, sub-group lookup",
    8: "U=1 fast-exp, sub-group lookup, bit RTO pack",
    9: "U=2 fast-exp, sub-group lookup, bit RTO pack",
    10: "U=1 fast-exp, sub-group lookup, WG chunk",
    11: "U=2 fast-exp, sub-group lookup, WG chunk",
    12: "U=1 precise, sub-group lookup, WG chunk",
    13: "U=1 fast-exp, desc in registers",
    14: "U=2 fast-exp, desc in registers",
    15: "U=1 precise, desc in registers",
    16: "U=1 fast-exp, cached expert range, WG chunk",
    17: "U=1 fast-exp, cached expert range, grid stride",
    18: "U=1 fast-exp, src in regs, ballot lookup",
    19: "U=1 precise, src in regs, ballot lookup",
    24: "U=1 fast-exp, batched per-lane lookup (32 iters)",
    25: "U=1 precise, batched per-lane lookup (32 iters)",
    26: "U=1 fast-exp, per-row scale offset table (remap output)",
    27: "U=1 precise, per-row scale offset table (remap output)",
    20: "column-owner, 16 rows/run, fast-exp",
    21: "column-owner, 64 rows/run, fast-exp",
    22: "column-owner, 256 rows/run, fast-exp",
    23: "column-owner, 64 rows/run, precise",
    30: "padded-quad tiling, uint32 scale stores, fast-exp",
    31: "padded-quad tiling, uint32 scale stores, precise",
    40: "padded-row tile (16 rows/WG), SLM scale transpose, uint32 stores, fast-exp",
    41: "padded-row tile (16 rows/WG), SLM scale transpose, uint32 stores, precise",
    42: "padded-row tile 32 rows/WG, fast-exp",
    43: "padded-row tile 64 rows/WG, fast-exp",
    44: "padded-row tile 128 rows/WG, fast-exp",
    45: "padded-row tile 8 rows/WG, fast-exp",
    46: "padded-row tile 8 rows/WG, precise",
    50: "v5 + L1 prefetch 1 iteration ahead",
    51: "v5 + L1 prefetch 2 iterations ahead",
    52: "v5 + L1 prefetch 4 iterations ahead",
    53: "v5 (U=1) with 256 GRF",
    54: "U=2 fast-exp, sub-group lookup, 256 GRF",
    55: "U=4 fast-exp, sub-group lookup, 256 GRF",
    60: "U=2 adjacent blocks per sub-group, fast-exp",
    61: "U=3 adjacent blocks (= 1 full row) per sub-group, fast-exp",
    62: "U=4 adjacent blocks per sub-group, fast-exp",
    63: "U=2 adjacent blocks, 256 GRF",
    64: "U=4 adjacent blocks, 256 GRF",
    70: "lean: const VPR, unrolled lookup, 32-bit offsets, uint32 pack, fast-exp",
    71: "lean, precise exp",
    96: "DEBUG lean without scale side",
    97: "DEBUG lean with lookup, no scale store",
    98: "DEBUG lean, row-major scales, 1 lane x 8 B store",
    99: "DEBUG lean, row-major scales, 8 lanes x 1 B store",
    80: "quad4: 4 padded rows per sub-group, dword scale stores, fast-exp",
    81: "quad4, precise exp",
    82: "quad4 general (runtime VPR, tail mask, repo math), R=4",
    83: "quad4 general, R=8",
    84: "quad4 general R=4, uint32 pack",
    90: "DEBUG v5 without scale store",
    91: "DEBUG v5 without silu math",
    92: "DEBUG v5 lookup kept, row-major byte store",
    93: "DEBUG v5 lookup kept, private line byte stores",
    94: "DEBUG v5 lookup kept, private line one 8B store",
    95: "DEBUG v5 no lookup, private line byte stores",
}


def row_info(c):
    """What remap would publish per permuted row: [scale base, ld | pad << 16 | last << 30].
    base = dst[e] * scale_k + (row - src[e]); the scale of group k is at base + k * ld."""
    d = c.desc.long().cpu()
    src, dst = d[0], d[1]
    rows = torch.arange(c.rows)
    e = torch.searchsorted(src, rows, right=True) - 1
    ld = dst[e + 1] - dst[e]
    n_e = src[e + 1] - src[e]
    base = dst[e] * (INTER // 32) + (rows - src[e])
    ldl = ld | ((ld - n_e) << 16) | ((rows == src[e + 1] - 1).long() << 30)
    return torch.stack([base, ldl], 1).int().contiguous().to(c.desc.device)


def run(c, v, wpe):
    out = torch.empty((c.rows, INTER), dtype=torch.float8_e4m3fn, device=c.gemm1_out.device)
    sc = torch.empty((c.padded, INTER // 32), dtype=torch.float8_e8m0fnu, device=out.device)
    torch.ops.silu_opt.run(out, c.gemm1_out, sc, c.desc, v, wpe, getattr(c, "rowinfo", None))
    return out, sc


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--steps", default="1555")
    p.add_argument("--layers", type=int, default=8, help="first N layer calls of the step (0 = all)")
    p.add_argument("--variants", default=",".join(map(str, VARIANTS)))
    p.add_argument("--wgs-per-eu", default="0", help="comma list; 0 = repo launch size")
    p.add_argument("--cache", default="clean,warm")
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=20)
    p.add_argument("--peak-gbs", type=float, default=0.0)
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import fused_act_quant_xpu, mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libsilu_opt.so"))

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    steps = {int(s) for s in args.steps.split(",") if s}
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, steps, args.layers)
    variants = [int(x) for x in args.variants.split(",")]
    wpes = [int(x) for x in args.wgs_per_eu.split(",")]
    flush = torch.randn(FLUSH_BYTES // 4, device=dev, generator=gen)
    sink = torch.empty((), device=dev)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}, {len(calls)} calls")

    res = defaultdict(list)
    for i, (step, layer, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        c.rowinfo = row_info(c)
        ref_q, ref_s = fused_act_quant_xpu("silu", c.gemm1_out, "mxfp8", c.desc, c.padded)
        used = int(c.desc[1, -1].item()) * (INTER // 32)  # padded scale rows actually written
        ref_s = ref_s.view(torch.uint8).flatten()[:used]
        nbytes = c.bytes()["act"]
        for v in variants:
            for wpe in wpes:
                q, s = run(c, v, wpe)
                ok_q = torch.equal(q.view(torch.uint8), ref_q.view(torch.uint8))
                ok_s = torch.equal(s.view(torch.uint8).flatten()[:used], ref_s)
                if not (ok_q and ok_s):
                    nq = (q.view(torch.uint8) != ref_q.view(torch.uint8)).sum().item()
                    ns = (s.view(torch.uint8).flatten()[:used] != ref_s).sum().item()
                    print(f"  MISMATCH v{v} wpe={wpe} layer {layer}: out {nq} bytes, scales {ns} bytes")
                for cache in args.cache.split(","):
                    def pre():
                        if cache == "clean":
                            torch.sum(flush, dim=0, out=sink)
                    for _ in range(args.warmup):
                        pre(); run(c, v, wpe)
                    torch.xpu.synchronize()
                    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                        for _ in range(args.iters):
                            pre(); run(c, v, wpe)
                        torch.xpu.synchronize()
                    us = sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
                             if "silu" in e.key) / args.iters
                    res[(v, wpe, cache)].append((us, nbytes, ok_q and ok_s))
        del c
        torch.xpu.empty_cache()

    print(f"\n{'var':>3} {'wpe':>4} {'cache':6} {'us':>8} {'GB/s':>7} {'MBU':>6} {'vs v0':>6} exact  description")
    base = {}
    for (v, wpe, cache), r in res.items():
        us = statistics.fmean(x[0] for x in r)
        if v == 0:
            base.setdefault(cache, us)
    for (v, wpe, cache), r in sorted(res.items(), key=lambda kv: (kv[0][2], kv[0][0], kv[0][1])):
        us = statistics.fmean(x[0] for x in r)
        gbs = statistics.fmean(x[1] for x in r) / us / 1e3
        mbu = f"{100 * gbs / args.peak_gbs:5.1f}%" if args.peak_gbs else "   -"
        rel = f"{us / base[cache]:6.2f}" if cache in base else "   -"
        print(f"{v:3d} {wpe:4d} {cache:6} {us:8.2f} {gbs:7.0f} {mbu:>6} {rel} "
              f"{'yes' if all(x[2] for x in r) else 'NO ':5}  {VARIANTS[v]}")


if __name__ == "__main__":
    main()

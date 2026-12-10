#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Post-attention chain of a Qwen3-30B-A3B MoE layer at m=4096, base vs split,
real routing (48 layers of step 1555), real norm / gate weights of the checkpoint.

  base:  fused_add_rms_norm -> per_token_group_fp8_quant (w13, mxfp8)
         -> F.linear (router) -> topk -> remap_hidden_states
  split: PostNormMx (K1) -> RouterGemmNorm (K2) -> topk -> remap_hidden_states

Every iteration starts like the model: o_proj's output is written (a 16.8 MB bf16
copy stands in for it), after a 128 MB read that leaves the L2 clean. After remap
a 128 MB read ("downstream") stands in for grouped GEMM 1: the dirty lines the
chain leaves behind are written back there, so its time is part of the cost.

--remap patched: the remap of branch qiming/faster_ScaleRemap (main + ScaleRemapQuad,
         ../../moe_kernels/scale_remap_opt/patch/libremap_patched.so)
         installed: the installed _moe_C

  python bench_chain.py --device 0
"""
from __future__ import annotations

import argparse
import statistics
import sys
from collections import defaultdict
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
MK = HERE.parent.parent / "moe_kernels"
sys.path.insert(0, str(MK))
sys.path.insert(0, str(HERE))
import moe_kernels_bench as mb  # noqa: E402
import test_post_norm_split as t  # noqa: E402

GROUPS = [
    ("norm", ("fused_add_rms_norm", "PostNormMx")),
    ("w13_quant", ("per_token_group",)),
    ("router", ("RouterGemmNorm", "gemm", "Gemm")),
    ("topk", ("topk", "TopK", "sort", "Sort", "radix", "Radix")),
    ("remap", ("Remap", "ScaleRemap", "RowsPerExpertCount", "ExpertCumsum", "FinalizeRowMapping",
               "Memset", "Fill")),
    ("reduce", ("reduce_kernel",)),
]
SHOW = ["norm", "w13_quant", "router", "topk", "remap", "downstream"]


def group(name):
    for g, keys in GROUPS:
        if any(k in name for k in keys):
            return g
    return "other"


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--layers", type=int, default=0, help="first N layer calls (0 = all 48)")
    p.add_argument("--modes", default="base,split")
    p.add_argument("--cfg", type=int, default=0, help="RouterGemmNorm tile config")
    p.add_argument("--remap", default="patched", choices=["patched", "installed"])
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=10)
    p.add_argument("--verbose", action="store_true")
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "_post_norm_split.so"))
    if args.remap == "patched":
        torch.ops.load_library(str(MK / "scale_remap_opt/patch/libremap_patched.so"))
        remap_op = torch.ops.srq_patched.remap_hidden_states
    else:
        remap_op = torch.ops._moe_C.remap_hidden_states
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    calls = mb.load_routing(mb.DATA / "rows_per_expert.csv", 4096, {1555}, args.layers)
    m, H, E, K = 4096, t.H, t.E, t.K
    fi = torch.finfo(torch.float8_e4m3fn)
    layers = t.layers_in_ckpt()

    flush = torch.randn(mb.FLUSH_BYTES // 4, device=dev, generator=gen)
    down = torch.randn(mb.FLUSH_BYTES // 4, device=dev, generator=gen)
    sink = torch.empty((), device=dev)
    x_attn = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=gen)
    residual0 = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=gen) * 4
    hid = torch.empty_like(x_attn)
    res = torch.empty_like(residual0)
    inv_rms = torch.empty(m, dtype=torch.float32, device=dev)
    logits = torch.empty((m, E), dtype=torch.bfloat16, device=dev)

    def remap(c):
        remap_op(hidden_states=c.hidden, hidden_states_scales=c.scale,
                 remapped_hidden_states=c.r_hidden, remapped_hidden_states_scales=c.r_scale,
                 expert_map=None, rows_per_expert=c.rows_per_expert,
                 unpermuted_row_to_permuted_row=c.u2p, topk_ids=c.topk_ids,
                 total_experts_num=E, local_experts_num=E, expert_scale_desc=c.desc,
                 expert_plan=None, permuted_to_unpermuted_row=c.p2u)

    def run(mode, c, nw, gw, timed=True):
        res.copy_(residual0)               # written by the previous layer, long ago:
        torch.sum(flush, dim=0, out=sink)  # ... so clean the L2 after it
        hid.copy_(x_attn)                  # o_proj writes its output
        if mode == "base":
            torch.ops._C.fused_add_rms_norm(hid, res, nw, t.EPS)
            torch.ops._C.per_token_group_fp8_quant(hid, c.hidden, c.scale, 32, t.QEPS,
                                                   fi.min, fi.max, True, False, False)
            lg = torch.nn.functional.linear(hid, gw)
        else:
            torch.ops._pns.post_norm_mx(hid, res, nw, t.EPS, c.hidden, c.scale, inv_rms, None)
            torch.ops._pns.router_gemm(res, inv_rms, nw, gw, logits, args.cfg)
            lg = logits
        torch.topk(lg, K, dim=-1)
        remap(c)
        torch.sum(down, dim=0, out=sink)    # grouped GEMM 1 stand-in

    tot = defaultdict(lambda: defaultdict(list))
    printed = set()
    for i, (step, layer, counts) in enumerate(calls):
        c = mb.Call(counts, "random", i, dev, gen, mxfp_scale_padded_rows)
        nw, gw = t.weights(layers[i % len(layers)], dev)
        for mode in args.modes.split(","):
            for _ in range(args.warmup):
                run(mode, c, nw, gw)
            torch.xpu.synchronize()
            with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                for _ in range(args.iters):
                    run(mode, c, nw, gw)
                torch.xpu.synchronize()
            per = defaultdict(float)
            evs = [e for e in prof.events()
                   if (getattr(e, "self_device_time_total", 0) or 0) > 0 and e.device_type.name != "CPU"]
            evs.sort(key=lambda e: e.time_range.start)
            n_red = 0
            for ev in evs:
                us = ev.self_device_time_total
                g = group(ev.name)
                if g == "reduce":  # 1st of an iteration: L2 flush, 2nd: downstream
                    g = "flush" if n_red % 2 == 0 else "downstream"
                    n_red += 1
                if args.verbose and mode not in printed and len(per) < 40:
                    print(f"   [{mode}] {g:10} {us:8.2f}  {ev.name[:100]}")
                per[g] += us / args.iters
            for g, us in per.items():
                tot[mode][g].append(us)
            printed.add(mode)
        del c
        torch.xpu.empty_cache()

    print(f"\n{len(calls)} calls, us per call; downstream = 128 MB fp32 read after remap "
          f"(grouped GEMM 1 stand-in, pays the dirty lines left behind)")
    print(f"{'mode':6} " + " ".join(f"{g:>10}" for g in SHOW) + f" {'sum':>8}")
    for mode, d in tot.items():
        mean = {g: statistics.fmean(v) for g, v in d.items()}
        s = sum(mean.get(g, 0.0) for g in SHOW)
        print(f"{mode:6} " + " ".join(f"{mean.get(g, 0.0):10.1f}" for g in SHOW) + f" {s:8.1f}")


if __name__ == "__main__":
    main()

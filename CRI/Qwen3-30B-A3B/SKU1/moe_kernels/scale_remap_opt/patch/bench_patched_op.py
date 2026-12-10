#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Whole remap_hidden_states op, installed (_moe_C) vs patched (libremap_patched.so),
48 layers of step 1555 (real routing, random assign), µs per call per kernel.
--cache clean | warm | norm (post layernorm before every call, the model's state).

  python bench_patched_op.py --device 0
"""
import argparse
import statistics
import sys
from collections import defaultdict
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent))
from moe_kernels_bench import DATA, NUM_EXPERTS, Call, Pre, load_routing  # noqa: E402

NAMES = ("RemapByteRowBlocks", "RemapHiddenStates", "ScaleRemapWide", "ScaleRemapQuad", "ScaleRemap", "RowsPerExpertCount", "ExpertCumsum",
         "FinalizeRowMapping", "Memset", "FillFunctor")


def short(key):
    for n in NAMES:
        if n in key:
            return n
    return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--layers", type=int, default=0)
    p.add_argument("--cache", default="clean,warm,norm")
    p.add_argument("--iters", type=int, default=20)
    args = p.parse_args()
    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libremap_patched.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    pre = Pre(dev, gen)
    calls = load_routing(DATA / "rows_per_expert.csv", 4096, {1555}, args.layers)
    ops = {"installed": torch.ops._moe_C.remap_hidden_states,
           "patched": torch.ops.srq_patched.remap_hidden_states}
    res = defaultdict(lambda: defaultdict(list))
    for i, (_, _, counts) in enumerate(calls):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        for name, op in ops.items():
            def run():
                op(hidden_states=c.hidden, hidden_states_scales=c.scale,
                   remapped_hidden_states=c.r_hidden, remapped_hidden_states_scales=c.r_scale,
                   expert_map=None, rows_per_expert=c.rows_per_expert,
                   unpermuted_row_to_permuted_row=c.u2p, topk_ids=c.topk_ids,
                   total_experts_num=NUM_EXPERTS, local_experts_num=NUM_EXPERTS,
                   expert_scale_desc=c.desc, expert_plan=None, permuted_to_unpermuted_row=c.p2u)
            for cache in args.cache.split(","):
                for _ in range(3):
                    pre(cache, "remap", c); run()
                torch.xpu.synchronize()
                with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                    for _ in range(args.iters):
                        pre(cache, "remap", c); run()
                    torch.xpu.synchronize()
                per = defaultdict(float)
                for e in prof.key_averages():
                    k = short(e.key)
                    if k:
                        per[k] += (getattr(e, "self_device_time_total", 0) or 0) / args.iters
                res[(name, cache)]["total"].append(sum(per.values()))
                for k, v in per.items():
                    res[(name, cache)][k].append(v)
        del c
        torch.xpu.empty_cache()
    print(f"{len(calls)} calls, us per call")
    for (name, cache), d in sorted(res.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        parts = " ".join(f"{k}={statistics.fmean(v):.1f}" for k, v in sorted(d.items()) if k != "total")
        print(f"{cache:6} {name:9} total {statistics.fmean(d['total']):6.1f}  {parts}")


if __name__ == "__main__":
    main()

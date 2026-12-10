#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""ScaleRemap (v0), main's ScaleRemapWide (v21, #718) and ScaleRemapQuad (v20) over
model shapes and token counts. Cells: old / wide / quad µs; '*' marks the launches
where main's covers() picks ScaleRemapWide (main's time is then the wide one).

Synthetic routing (uniform or zipf over the local experts), the split path only
(num_rows > 512, where remap_hidden_states launches ScaleRemap). Device time from
torch.profiler, mean over --iters calls; clean = 128 MB read before every call.

  python perf_sweep.py --device 0
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from test_scale_remap_quad import make_counts  # noqa: E402

# name: (hidden, experts (local), topk, local fraction of the routes)
SHAPES = {
    "Qwen3-30B-A3B (H2048, E128, top8)": (2048, 128, 8, 1.0),
    "Qwen3-235B-A22B (H4096, E128, top8)": (4096, 128, 8, 1.0),
    "gpt-oss (H2880, E128, top4)": (2880, 128, 4, 1.0),
    "gpt-oss-20b (H2880, E32, top4)": (2880, 32, 4, 1.0),
    "DeepSeek-V3 (H7168, E256, top8)": (7168, 256, 8, 1.0),
    "DeepSeek-V3 EP8 (H7168, 32 of 256 local)": (7168, 32, 8, 0.125),
    "Llama4-Maverick (H5120, E128, top1)": (5120, 128, 1, 1.0),
}
TOKENS = [513, 1024, 2048, 4096, 8192, 16384, 32768]


def time_us(fn, pre, iters, warmup=3):
    for _ in range(warmup):
        pre(); fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre(); fn()
        torch.xpu.synchronize()
    return sum((getattr(e, "self_device_time_total", 0) or 0) for e in prof.key_averages()
               if "scale_remap" in e.key) / iters


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--dist", default="uniform,zipf")
    p.add_argument("--cache", default="clean,warm")
    p.add_argument("--iters", type=int, default=20)
    args = p.parse_args()
    torch.ops.load_library(str(HERE / "libscale_remap_opt.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    rng = np.random.default_rng(0)
    flush = torch.empty(128 << 20, dtype=torch.uint8, device=dev).random_()
    sink = torch.empty((), dtype=torch.int64, device=dev)
    print(f"device {args.device} {torch.xpu.get_device_name(args.device)}")
    print(f"{'shape':42} {'dist':8} {'cache':6} " + " ".join(f"{t:>17}" for t in TOKENS))
    print(f"{'':42} {'':8} {'':6} " + " ".join(f"{'old/wide/quad':>17}" for _ in TOKENS))
    worst = 0.0
    worst_main = 0.0
    for name, (hidden, experts, topk, frac) in SHAPES.items():
        scale_k = hidden // 32
        for dist in args.dist.split(","):
            for cache in args.cache.split(","):
                cells = []
                for t in TOKENS:
                    routes_all = t * topk
                    counts = make_counts(rng, max(1, int(routes_all * frac)), experts, dist)
                    raw = np.concatenate([[0], np.cumsum(counts)]).astype(np.int32)
                    pad = np.concatenate([[0], np.cumsum((counts + 3) // 4 * 4)]).astype(np.int32)
                    p2u = np.full(routes_all, -1, dtype=np.int32)
                    p2u[: raw[-1]] = rng.integers(0, t, raw[-1])
                    src = torch.randint(0, 256, (t, scale_k), dtype=torch.uint8, device=dev)
                    desc = torch.from_numpy(np.stack([raw, pad])).to(dev).contiguous()
                    rpe = torch.from_numpy(counts.astype(np.int32)).to(dev)
                    p2u_t = torch.from_numpy(p2u).to(dev)
                    dst = torch.empty((routes_all + 3 * experts, scale_k), dtype=torch.uint8, device=dev)

                    def pre():
                        if cache == "clean":
                            torch.sum(flush, dim=0, out=sink)
                    vs = (0, 21, 20) if scale_k % 16 == 0 else (0, 20)
                    us = {v: time_us(lambda v=v: torch.ops.scale_remap_opt.run(dst, src, p2u_t, rpe, desc, v),
                                     pre, args.iters) for v in vs}
                    routes = routes_all * frac
                    covers = scale_k % 16 == 0 and (experts * scale_k >= 16384 or routes * scale_k >= 4 << 20)
                    main_us = us[21] if covers else us[0]
                    worst = max(worst, us[20] / us[0])
                    worst_main = max(worst_main, us[20] / main_us)
                    wide = f"{us[21]:5.1f}" if 21 in us else "    -"
                    cells.append(f"{us[0]:5.1f}/{wide}/{us[20]:4.1f}{'*' if covers else ' '}")
                print(f"{name:42} {dist:8} {cache:6} " + " ".join(f"{c:>17}" for c in cells), flush=True)
    print(f"worst quad/old ratio: {worst:.2f}, worst quad/main (wide where covers) ratio: {worst_main:.2f}")


if __name__ == "__main__":
    main()

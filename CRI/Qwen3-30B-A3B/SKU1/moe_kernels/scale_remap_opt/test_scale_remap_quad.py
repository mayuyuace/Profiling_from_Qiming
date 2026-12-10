#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Correctness of ScaleRemapQuad (scale_remap_quad.h, variant 20) against the repo
ScaleRemap (verbatim copy, variant 0), on synthetic launches.

ScaleRemap's contract is (scales [T, scale_k], permuted_to_unpermuted_row,
expert_scale_desc) -> padded MN-major surface. Here these are built directly, so any
shape can be covered: scale_k not a multiple of 4 / 32, 1..1024 local experts, empty
experts, a single hot expert, expert parallelism (only part of the routes local, the
rest of p2u = -1), routes per expert all multiples of 4 (no padding) or all 1.
The whole destination buffer (pre-filled with 0xAA, sized like the repo's
num_routes + 3 * experts rows) must be byte-identical, so writes outside the used
surface are caught too.

  python test_scale_remap_quad.py --device 0
"""
from __future__ import annotations

import argparse
import itertools
import random
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent


def make_counts(rng, routes, experts, dist):
    if dist == "uniform":
        return rng.multinomial(routes, np.full(experts, 1 / experts))
    if dist == "zipf":
        w = 1.0 / np.arange(1, experts + 1) ** 1.2
        rng.shuffle(w)
        return rng.multinomial(routes, w / w.sum())
    if dist == "sparse":  # most experts empty
        k = max(1, experts // 8)
        c = np.zeros(experts, dtype=np.int64)
        c[rng.choice(experts, k, replace=False)] = rng.multinomial(routes, np.full(k, 1 / k))
        return c
    if dist == "one":  # everything on one expert
        c = np.zeros(experts, dtype=np.int64)
        c[rng.integers(experts)] = routes
        return c
    if dist == "mult4":  # no padding anywhere
        c = rng.multinomial(routes // 4, np.full(experts, 1 / experts)) * 4
        c[0] += routes - c.sum()
        return c
    if dist == "ones":  # 1 row per expert (3 padding rows each)
        c = np.zeros(experts, dtype=np.int64)
        c[: min(routes, experts)] = 1
        return c
    raise ValueError(dist)


def case(dev, rng, tokens, topk, experts, scale_k, dist, local_frac):
    routes_all = tokens * topk
    routes = max(1, int(routes_all * local_frac))
    counts = make_counts(rng, routes, experts, dist)
    routes = int(counts.sum())
    raw = np.concatenate([[0], np.cumsum(counts)]).astype(np.int32)
    padc = (counts + 3) // 4 * 4
    pad = np.concatenate([[0], np.cumsum(padc)]).astype(np.int32)
    p2u = np.full(routes_all, -1, dtype=np.int32)
    p2u[:routes] = rng.integers(0, tokens, routes)
    src = torch.randint(0, 256, (tokens, scale_k), dtype=torch.uint8, device=dev)
    desc = torch.from_numpy(np.stack([raw, pad])).to(dev).contiguous()
    rpe = torch.from_numpy(counts.astype(np.int32)).to(dev)
    p2u_t = torch.from_numpy(p2u).to(dev)
    rows_out = routes_all + 3 * experts
    outs = []
    for v in (0, 20):
        dst = torch.full((rows_out, scale_k), 0xAA, dtype=torch.uint8, device=dev)
        torch.ops.scale_remap_opt.run(dst, src, p2u_t, rpe, desc, v)
        outs.append(dst)
    torch.xpu.synchronize()
    ok = torch.equal(outs[0], outs[1])
    bad = 0 if ok else int((outs[0] != outs[1]).sum().item())
    return ok, bad


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--random-cases", type=int, default=300)
    p.add_argument("--seed", type=int, default=0)
    args = p.parse_args()
    torch.ops.load_library(str(HERE / "libscale_remap_opt.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    rng = np.random.default_rng(args.seed)
    pyr = random.Random(args.seed)

    scale_ks = [1, 2, 3, 4, 5, 6, 8, 12, 16, 24, 32, 45, 64, 90, 96, 128, 160, 224, 256]
    experts = [1, 2, 4, 32, 128, 129, 256, 512, 1024]
    tokens = [513, 1000, 2048, 4096, 8192]
    dists = ["uniform", "zipf", "sparse", "one", "mult4", "ones"]

    cases = []
    # model shapes
    for sk, (e, k) in itertools.product([64, 90, 128, 224], [(128, 8), (32, 4), (256, 8), (512, 10)]):
        for t in (513, 4096):
            for d in ("uniform", "zipf"):
                cases.append((t, k, e, sk, d, 1.0))
    # every scale_k and distribution once
    for sk in scale_ks:
        for d in dists:
            cases.append((pyr.choice(tokens), 8, pyr.choice(experts), sk, d, 1.0))
    # expert parallelism: few local routes
    for sk in (64, 90, 224):
        for frac in (0.5, 0.125, 0.01):
            cases.append((4096, 8, 32, sk, "uniform", frac))
    # random mix
    for _ in range(args.random_cases):
        cases.append((pyr.choice(tokens), pyr.choice([1, 2, 4, 6, 8, 10, 16]), pyr.choice(experts),
                      pyr.choice(scale_ks), pyr.choice(dists), pyr.choice([1.0, 1.0, 0.5, 0.1])))

    fails = 0
    for c in cases:
        ok, bad = case(dev, rng, *c)
        if not ok:
            fails += 1
            print(f"FAIL tokens={c[0]} topk={c[1]} experts={c[2]} scale_k={c[3]} dist={c[4]} "
                  f"local={c[5]}: {bad} bytes differ")
    print(f"{len(cases) - fails} / {len(cases)} cases bit-identical")


if __name__ == "__main__":
    main()

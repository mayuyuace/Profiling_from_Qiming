#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qwen3-30B-A3B MoE non-GEMM kernels at m=4096 on CRI SKU1, one kernel at a time.

Replays, with the real per-layer routing of the profiled run, the three MoE
kernels that vllm_xpu_kernels' XpuFusedMoe._apply_kernel launches around the
grouped GEMMs (mxfp8, TP=1, VLLM_XPU_FUSED_MOE_USE_GATE_UP=0):

  remap   torch.ops._moe_C.remap_hidden_states
          RemapHiddenStates + ScaleRemap + RowsPerExpertCount / ExpertCumsum /
          FinalizeRowMapping / Memset / Fill
  act     fused_act_quant_xpu("silu", gemm1_out, "mxfp8", ...)
          silu_and_mul_mxfp8_quant          (moe_gemm_2_quant_act_xpu)
  gather  torch.ops._moe_C.moe_gather       MoeGather

Shapes per call: hidden 2048, inter 768 (gemm1 out 1536), 128 experts, top-8,
m = 4096 tokens -> 32768 routed rows.

Two things decide whether an isolated kernel matches the model:

--assign   which tokens each expert gets. rows_per_expert.csv has only the
           per-expert counts, not the token ids.
           strided: expert slots laid out back to back, slot i -> token i % m
                    (moe_bench's topk_from_rows): every expert gets a contiguous
                    run of tokens -> regular, cache friendly gathers.
           random:  the same counts, but the token order and each token's
                    top-k slot order are shuffled, like a real router.
--cache    the L2 (32 MB on SKU1) state the kernel starts from.
           warm:  the same kernel back to back.
           clean: read a 128 MB buffer before every call (L2 full of clean lines).
           dirty: copy a 128 MB buffer before every call. NOTE: torch's large copy
                  barely leaves dirty lines in L2 (it does not slow remap down
                  like a real producer does); use norm / chain for that.
           norm:  (remap only) the post-attention fused_add_rms_norm before every
                  call: it writes residual + out, 2 x 16.8 MB bf16 > L2.
           chain: run what precedes the kernel in the model before every call:
                  remap  <- post layernorm (fused_add_rms_norm) + w13 quant
                            (bf16 -> mxfp8 hidden, writes the remap input)
                            + MoE gate GEMM (bf16 4096x2048 @ 2048x128) + topk
                  act    <- gemm1 output written (100 MB bf16, like grouped GEMM 1)
                  gather <- gemm2 output written (134 MB bf16, like grouped GEMM 2)
Only the target kernels are timed (torch.profiler device time); the flush /
predecessor kernels have other names and are excluded.

  python moe_kernels_bench.py --device 3                       # all modes, step 1555
  python moe_kernels_bench.py --device 3 --assign random --cache clean,chain --per-call

--fresh-alloc / --gap-ms / --hold-gib test other model-vs-bench differences
(output allocated every call / idle device between calls / 90% memory used).
"""

from __future__ import annotations

import argparse
import csv
import itertools
import time
import statistics
from collections import defaultdict
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
DATA = HERE.parent / "data"

HIDDEN = 2048
INTER = 768
NUM_EXPERTS = 128
TOP_K = 8
FLUSH_BYTES = 128 << 20

KERNELS = {
    "remap": ("RemapHiddenStates", "ScaleRemap", "RowsPerExpertCount", "ExpertCumsum",
              "FinalizeRowMapping", "Memset", "FillFunctor<int>"),
    "act": ("silu_and_mul_mxfp8_quant",),
    "gather": ("MoeGather",),
}
# model_kernels_m4096.csv: op label and kernel short names of each part
MODEL_OPS = {"remap": "remap_hidden_states", "act": "moe_gemm_2_quant_act_xpu", "gather": "moe_gather"}


def short(name: str) -> str | None:
    for part, keys in KERNELS.items():
        for k in keys:
            if k in name:
                return k.replace("FillFunctor<int>", "Fill")
    return None


# ------------------------------------------------------------------ routing --

def load_routing(path, m, steps, max_calls):
    calls = []
    with open(path, newline="") as f:
        for r in csv.DictReader(f):
            if int(r["m"]) != m or (steps and int(r["step"]) not in steps):
                continue
            counts = np.array([int(r[f"e{i}"]) for i in range(NUM_EXPERTS)])
            calls.append((int(r["step"]), int(r["layer"]), counts))
    calls.sort(key=lambda c: (c[0], c[1]))
    return calls[:max_calls] if max_calls else calls


def topk_ids_from_rows(rows: np.ndarray, assign: str, seed: int) -> np.ndarray:
    """[m, 8] expert ids whose per-expert counts equal rows. Slots laid out per
    expert, slot i -> token i % m: an expert (rows <= m) never hits a token
    twice. 'random' then relabels the tokens and shuffles each token's slots."""
    m = int(rows.sum()) // TOP_K
    slots = np.repeat(np.arange(NUM_EXPERTS), rows)
    ids = np.empty((m, TOP_K), dtype=np.int32)
    ids[np.arange(len(slots)) % m, np.arange(len(slots)) // m] = slots
    if assign == "random":
        rng = np.random.default_rng(seed)
        ids = ids[rng.permutation(m)]
        ids = np.take_along_axis(ids, rng.permuted(np.tile(np.arange(TOP_K), (m, 1)), axis=1), axis=1)
    return ids


# ------------------------------------------------------------------- bench ---

class Call:
    """Every tensor of one MoE layer call (remap metadata computed once)."""

    def __init__(self, counts, assign, seed, dev, gen, mxfp_scale_padded_rows):
        ids = topk_ids_from_rows(counts, assign, seed)
        self.m = m = ids.shape[0]
        self.rows = rows = m * TOP_K
        self.counts = counts
        self.topk_ids = torch.from_numpy(ids).to(dev)
        self.topk_w = torch.rand((m, TOP_K), dtype=torch.float32, device=dev, generator=gen)
        bits = torch.randint(0, 0x7E, (m, HIDDEN), dtype=torch.uint8, device=dev, generator=gen)
        self.hidden = bits.view(torch.float8_e4m3fn)
        self.hidden_bf16 = torch.randn((m, HIDDEN), dtype=torch.bfloat16, device=dev, generator=gen)
        self.scale = torch.full((m, HIDDEN // 32), 127, dtype=torch.uint8, device=dev).view(torch.float8_e8m0fnu)
        self.padded = mxfp_scale_padded_rows(rows, NUM_EXPERTS)
        self.r_hidden = torch.empty((rows, HIDDEN), dtype=torch.float8_e4m3fn, device=dev)
        self.r_scale = torch.empty((self.padded, HIDDEN // 32), dtype=torch.float8_e8m0fnu, device=dev)
        i32 = dict(dtype=torch.int32, device=dev)
        self.rows_per_expert = torch.empty(NUM_EXPERTS, **i32)
        self.u2p = torch.empty((m, TOP_K), **i32)
        self.desc = torch.empty((2, NUM_EXPERTS + 1), **i32)
        self.p2u = torch.empty(rows, **i32)
        self.gemm1_out = torch.randn((rows, 2 * INTER), dtype=torch.bfloat16, device=dev, generator=gen)
        self.gemm2_out = torch.randn((rows, HIDDEN), dtype=torch.bfloat16, device=dev, generator=gen)
        self.out = torch.empty((m, HIDDEN), dtype=torch.bfloat16, device=dev)
        self.remap()  # metadata for act / gather
        torch.xpu.synchronize()
        assert torch.equal(self.rows_per_expert.cpu(), torch.from_numpy(counts).int())

    def remap(self, fresh=False):
        if fresh:  # the model allocates every output per layer (torch.empty)
            dev = self.hidden.device
            self.r_hidden = torch.empty_like(self.r_hidden)
            self.r_scale = torch.empty_like(self.r_scale)
            self.rows_per_expert = torch.empty_like(self.rows_per_expert)
            self.u2p, self.desc, self.p2u = (torch.empty_like(self.u2p), torch.empty_like(self.desc),
                                             torch.empty_like(self.p2u))
        torch.ops._moe_C.remap_hidden_states(
            hidden_states=self.hidden, hidden_states_scales=self.scale,
            remapped_hidden_states=self.r_hidden, remapped_hidden_states_scales=self.r_scale,
            expert_map=None, rows_per_expert=self.rows_per_expert,
            unpermuted_row_to_permuted_row=self.u2p, topk_ids=self.topk_ids,
            total_experts_num=NUM_EXPERTS, local_experts_num=NUM_EXPERTS,
            expert_scale_desc=self.desc, expert_plan=None, permuted_to_unpermuted_row=self.p2u)

    def act(self, fused_act_quant_xpu, fresh=False):  # act allocates its outputs itself
        return fused_act_quant_xpu("silu", self.gemm1_out, "mxfp8", self.desc, self.padded)

    def gather(self, fresh=False):
        if fresh:
            self.out = torch.empty_like(self.out)
        torch.ops._moe_C.moe_gather(self.out, self.gemm2_out, self.topk_w, self.u2p,
                                    NUM_EXPERTS, self.p2u)

    def bytes(self):
        """Minimal HBM traffic per part (each byte read / written once)."""
        m, rows, p = self.m, self.rows, self.padded
        return {
            "remap": m * HIDDEN + rows * HIDDEN + m * HIDDEN // 32 + p * HIDDEN // 32 + m * TOP_K * 4 * 3,
            "act": rows * 2 * INTER * 2 + rows * INTER + p * INTER // 32,
            "gather": rows * HIDDEN * 2 + m * TOP_K * (4 + 4) + m * HIDDEN * 2,
        }


class Pre:
    """Per-call cache conditioning, launched before the timed kernel."""

    def __init__(self, dev, gen):
        n = FLUSH_BYTES // 4
        self.buf = torch.randn(n, dtype=torch.float32, device=dev, generator=gen)
        self.src = torch.randn(n, dtype=torch.float32, device=dev, generator=gen)
        self.sink = torch.empty((), dtype=torch.float32, device=dev)
        self.gate_w = torch.randn((HIDDEN, NUM_EXPERTS), dtype=torch.bfloat16, device=dev, generator=gen)
        self.logits = torch.empty((4096, NUM_EXPERTS), dtype=torch.bfloat16, device=dev)
        self.residual = torch.randn((4096, HIDDEN), dtype=torch.bfloat16, device=dev, generator=gen)
        self.norm_w = torch.ones(HIDDEN, dtype=torch.bfloat16, device=dev)

    def __call__(self, mode, part, c: Call, gap_s=0.0):
        if gap_s:
            # idle device before the call, like the model's per-op profiler start/stop + sync
            torch.xpu.synchronize()
            time.sleep(gap_s)
        if mode == "clean":
            torch.sum(self.buf, dim=0, out=self.sink)
        elif mode == "dirty":
            self.buf.copy_(self.src)
        elif mode == "norm" and part == "remap":
            # only the post layernorm (fused_add_rms_norm, writes 2 x 16.8 MB bf16)
            torch.ops._C.fused_add_rms_norm(c.hidden_bf16, self.residual, self.norm_w, 1e-6)
        elif mode == "chain":
            if part == "remap":
                # post layernorm: fused_add_rms_norm writes residual + out (bf16, 2 x 16.8 MB)
                torch.ops._C.fused_add_rms_norm(c.hidden_bf16, self.residual, self.norm_w, 1e-6)
                # w13 quant_act (per_token_group_quant_mxfp8) writes the remap input
                fi = torch.finfo(torch.float8_e4m3fn)
                torch.ops._C.per_token_group_fp8_quant(c.hidden_bf16, c.hidden, c.scale, 32, 1e-10,
                                                       fi.min, fi.max, True, False, False)
                torch.mm(c.hidden_bf16, self.gate_w, out=self.logits)   # MoE gate GEMM
                torch.topk(self.logits, TOP_K, dim=-1)                  # router (small)
            elif part == "act":
                c.gemm1_out.copy_(c.gemm1_out.flip(0))   # grouped GEMM 1 writes gemm1 out
            else:
                c.gemm2_out.copy_(c.gemm2_out.flip(0))   # grouped GEMM 2 writes gemm2 out


def profile(fn, pre, warmup, iters):
    """Mean device us per call of each target kernel."""
    for _ in range(warmup):
        pre()
        fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            pre()
            fn()
        torch.xpu.synchronize()
    per = defaultdict(float)
    for ev in prof.key_averages():
        us = getattr(ev, "self_device_time_total", None) or getattr(ev, "self_xpu_time_total", 0.0)
        k = short(ev.key)
        if us and k:
            per[k] += us / iters
    return per


def load_model(path):
    model = defaultdict(lambda: defaultdict(float))  # (part, step, layer) -> kernel -> us
    inv = {v: k for k, v in MODEL_OPS.items()}
    with open(path, newline="") as f:
        for r in csv.DictReader(f):
            part = inv.get(r["op"])
            if part:
                model[(part, int(r["step"]), int(r["layer"]))][r["kernel"]] += float(r["us"])
    return model


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--parts", default="remap,act,gather")
    p.add_argument("--assign", default="strided,random", help="comma list: strided,random")
    p.add_argument("--cache", default="warm,clean,dirty,norm,chain",
                   help="comma list: warm,clean,dirty,norm,chain")
    p.add_argument("--routing-csv", default=str(DATA / "rows_per_expert.csv"))
    p.add_argument("--model-csv", default=str(DATA / "model_kernels_m4096.csv"))
    p.add_argument("--m", type=int, default=4096)
    p.add_argument("--steps", default="1555",
                   help="steps whose 48 layer calls are replayed (comma list; empty = all)")
    p.add_argument("--max-calls", type=int, default=0)
    p.add_argument("--peak-gbs", type=float, default=1536.0)
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=10)
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--gap-ms", type=float, default=0.0,
                   help="sync + idle this long before every call (model: per-op profiler gaps)")
    p.add_argument("--fresh-alloc", action="store_true",
                   help="allocate the kernel outputs every call, like the model")
    p.add_argument("--hold-gib", type=float, default=0.0,
                   help="keep this much device memory allocated (model: ~90%% used by KV cache)")
    p.add_argument("--per-call", action="store_true")
    p.add_argument("--csv-out", default=None)
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401  (loads _moe_C)
    from vllm_xpu_kernels.moe_utils import fused_act_quant_xpu, mxfp_scale_padded_rows
    import vllm._custom_ops  # noqa: F401  (registers _C ops)

    parts = args.parts.split(",")
    steps = {int(s) for s in args.steps.split(",") if s}
    calls = load_routing(args.routing_csv, args.m, steps, args.max_calls)
    model = load_model(args.model_csv)
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    pre = Pre(dev, gen)
    print(f"device={args.device} ({torch.xpu.get_device_name(args.device)}) m={args.m} "
          f"calls={len(calls)} (steps {sorted(steps) or 'all'}) parts={parts} "
          f"L2={torch.xpu.get_device_properties(args.device).last_level_cache_size >> 20} MB "
          f"gap_ms={args.gap_ms} fresh_alloc={args.fresh_alloc} hold_gib={args.hold_gib}")

    hold = [torch.empty(1 << 30, dtype=torch.uint8, device=dev) for _ in range(int(args.hold_gib))]
    fr = args.fresh_alloc
    fns = {"remap": lambda c: c.remap(fr), "act": lambda c: c.act(fused_act_quant_xpu, fr),
           "gather": lambda c: c.gather(fr)}
    res = defaultdict(list)  # (part, assign, cache) -> [(step, layer, {kernel: us}, bytes)]
    for assign in args.assign.split(","):
        for i, (step, layer, counts) in enumerate(calls):
            c = Call(counts, assign, seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
            nbytes = c.bytes()
            for part, cache in itertools.product(parts, args.cache.split(",")):
                if cache == "norm" and part != "remap":
                    continue  # norm only conditions remap (its predecessor in the model)
                per = profile(lambda: fns[part](c), lambda: pre(cache, part, c, args.gap_ms / 1000),
                              args.warmup, args.iters)
                res[(part, assign, cache)].append((step, layer, dict(per), nbytes[part]))
                if args.per_call:
                    mo = model.get((part, step, layer), {})
                    print(f"  {part:6} {assign:7} {cache:5} step={step} layer={layer:2d} "
                          f"active={int((counts > 0).sum()):3d} bench={sum(per.values()):7.2f} "
                          f"model={sum(mo.values()):7.2f}  " +
                          " ".join(f"{k}={v:.1f}" for k, v in sorted(per.items())), flush=True)
            del c
            torch.xpu.empty_cache()

    rows_out = []
    for part in parts:
        mkeys = [(part, s, l) for s, l, _ in calls]
        mods = [model[k] for k in mkeys if k in model]
        m_tot = statistics.fmean(sum(x.values()) for x in mods) if mods else float("nan")
        kernels = sorted({k for x in mods for k in x} | {k for key, v in res.items() if key[0] == part
                                                           for _, _, per, _ in v for k in per})
        print(f"\n== {part}: us per call, mean over {len(calls)} calls (model = same step/layer calls)")
        print(f"{'assign':8} {'cache':6} {'total':>8} {'GB/s':>7} {'MBU':>6} {'bench/model':>12}  per kernel")
        line = " ".join(f"{k}={statistics.fmean(x.get(k, 0.0) for x in mods):.1f}" for k in kernels)
        print(f"{'model':8} {'':6} {m_tot:8.2f} {'':>7} {'':>6} {'':>12}  {line}")
        for (pt, assign, cache), v in res.items():
            if pt != part:
                continue
            tot = statistics.fmean(sum(per.values()) for _, _, per, _ in v)
            by = statistics.fmean(b for *_, b in v)
            gbs = by / tot / 1e3
            line = " ".join(f"{k}={statistics.fmean(per.get(k, 0.0) for _, _, per, _ in v):.1f}" for k in kernels)
            print(f"{assign:8} {cache:6} {tot:8.2f} {gbs:7.0f} {100 * gbs / args.peak_gbs:5.1f}% "
                  f"{100 * tot / m_tot:11.1f}%  {line}")
            for step, layer, per, b in v:
                mo = model.get((part, step, layer), {})
                rows_out.append([part, assign, cache, step, layer, f"{sum(per.values()):.3f}",
                                 f"{sum(mo.values()):.3f}" if mo else "", b,
                                 ";".join(f"{k}={u:.3f}" for k, u in sorted(per.items()))])

    if args.csv_out:
        Path(args.csv_out).parent.mkdir(parents=True, exist_ok=True)
        with open(args.csv_out, "w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["part", "assign", "cache", "step", "layer", "bench_us", "model_us", "bytes", "kernels"])
            w.writerows(rows_out)
        print(f"\nper-call csv -> {args.csv_out}")


if __name__ == "__main__":
    main()

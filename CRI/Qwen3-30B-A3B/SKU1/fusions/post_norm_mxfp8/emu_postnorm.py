#!/usr/bin/env python3
"""Emulate dirty_l2_analysis.md option A (post layernorm writes mxfp8 directly).

Per MoE layer call of the real routing (step 1555, 48 calls, m=4096), times every
kernel of the chain that runs between attention's o_proj and grouped GEMM 1:

  base: fused_add_rms_norm (bf16 out + residual) -> w13 quant (per_token_group mxfp8)
        -> gate GEMM bf16 -> topk -> remap_hidden_states
  A:    rms_norm_per_block_quant(residual, mxfp8, e8m0) -> gate GEMM on the fp8 input
        -> topk -> remap_hidden_states
  A0:   A without the gate GEMM (lower bound / gate GEMM cost)

--gate selects how A's fp8 gate GEMM is emulated:
  scaled: torch._scaled_mm(fp8 x, fp8 w) per-tensor scales (real fp8 kernel, if supported)
  bf16h:  bf16 mm on a [m, hidden/2] bf16 view of the fp8 bytes (same bytes read)

Remap reads the norm's actual fp8 output and e8m0 scales in A, so its input is
exactly what a fused kernel would produce.
"""
import argparse
import statistics
import sys
from collections import defaultdict

import torch

sys.path.insert(0, "/mnt/cached_oses/qiming/Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/moe_kernels")
import moe_kernels_bench as mb  # noqa: E402

GROUPS = [
    ("norm", ("fused_add_rms_norm", "rms_norm_per_block", "RmsNorm", "rms_norm", "pnmx")),
    ("w13_quant", ("per_token_group",)),
    ("gate", ("gemm", "Gemm", "scaled_mm", "matmul")),
    ("topk", ("topk", "TopK", "sort", "Sort", "radix", "Radix")),
    ("remap", ("RemapHiddenStates", "ScaleRemap", "RowsPerExpertCount", "ExpertCumsum",
               "FinalizeRowMapping", "Memset", "Fill")),
]


def pack_gate(W):
    """mlp.gate.weight [E, H] -> VNNI packed [H/2, E, 2] for postnorm_mx_gate."""
    e, h = W.shape
    return W.t().contiguous().view(h // 2, 2, e).permute(0, 2, 1).contiguous()


def group(name):
    for g, keys in GROUPS:
        if any(k in name for k in keys):
            return g
    return "other:" + name[:60]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--modes", default="base,A,A0,C8,C16,C32")
    p.add_argument("--gate", default="scaled", choices=["scaled", "bf16h"])
    p.add_argument("--steps", default="1555")
    p.add_argument("--max-calls", type=int, default=0)
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=10)
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--assign", default="random")
    p.add_argument("--check", action="store_true", help="compare A's norm output with base's")
    p.add_argument("--verbose", action="store_true", help="print raw kernel names once")
    args = p.parse_args()

    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    import vllm._custom_ops as ops

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    steps = {int(s) for s in args.steps.split(",") if s}
    calls = mb.load_routing(str(mb.DATA / "rows_per_expert.csv"), 4096, steps, args.max_calls)
    H, E, K = mb.HIDDEN, mb.NUM_EXPERTS, mb.TOP_K
    m = 4096
    fi = torch.finfo(torch.float8_e4m3fn)

    x_attn = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=gen)  # o_proj out
    residual0 = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=gen)
    norm_w = (torch.rand(H, dtype=torch.bfloat16, device=dev, generator=gen) + 0.5)
    gate_w = torch.randn((H, E), dtype=torch.bfloat16, device=dev, generator=gen) * 0.02
    gate_W = gate_w.t().contiguous()  # [E, H] like mlp.gate.weight
    gate_wt = pack_gate(gate_W)  # VNNI packed for the fused kernel
    if any(md.startswith("C") for md in args.modes.split(",")):
        torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/_pnmx.so")
    cq = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    cs = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    gate_w8 = gate_w.t().contiguous().to(torch.float8_e4m3fn).t()  # column-major for _scaled_mm
    one = torch.ones((), dtype=torch.float32, device=dev)
    logits = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    gate_wh = torch.randn((H // 2, E), dtype=torch.bfloat16, device=dev, generator=gen)
    hid = x_attn.clone()
    res = residual0.clone()

    def gate_fp8(xq):
        if args.gate == "scaled":
            return torch._scaled_mm(xq, gate_w8, scale_a=one, scale_b=one, out_dtype=torch.bfloat16)
        return torch.mm(xq.view(torch.bfloat16), gate_wh)

    def run(mode, c):
        # o_proj writes the attention output: restore it (not timed as a group of interest)
        hid.copy_(x_attn)
        if mode == "base":
            torch.ops._C.fused_add_rms_norm(hid, res, norm_w, 1e-6)
            torch.ops._C.per_token_group_fp8_quant(hid, c.hidden, c.scale, 32, 1e-10,
                                                   fi.min, fi.max, True, False, False)
            torch.nn.functional.linear(hid, gate_W)  # ReplicatedLinear: weight [E, H]
            torch.topk(logits, K, dim=-1)
            c.remap()
        elif mode.startswith("C"):
            # option C prototype: one kernel writes residual, mxfp8 + scales, bf16 logits
            torch.ops._pnmx.postnorm_mx_gate(hid, res, norm_w, gate_wt, cq, cs, logits,
                                             1e-6, 1e-10, int(mode[1:]))
            c.hidden, c.scale = cq, cs
            torch.topk(logits, K, dim=-1)
            c.remap()
        else:
            out, scale = ops.rms_norm_per_block_quant(hid, norm_w, 1e-6, torch.float8_e4m3fn,
                                                      [1, 32], residual=res, scale_ue8m0=True)
            c.hidden, c.scale = out, scale.view(torch.float8_e8m0fnu)
            if mode == "A":
                lg = gate_fp8(out)
                torch.topk(lg, K, dim=-1)
            else:
                torch.topk(logits, K, dim=-1)
            c.remap()

    if args.check:
        c = mb.Call(calls[0][2], args.assign, 0, dev, gen, mxfp_scale_padded_rows)
        r1 = residual0.clone(); h1 = x_attn.clone()
        torch.ops._C.fused_add_rms_norm(h1, r1, norm_w, 1e-6)
        q1 = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
        s1 = torch.empty((m, H // 32), dtype=torch.uint8, device=dev).view(torch.float8_e8m0fnu)
        torch.ops._C.per_token_group_fp8_quant(h1, q1, s1, 32, 1e-10, fi.min, fi.max, True, False, False)
        r2 = residual0.clone(); h2 = x_attn.clone()
        q2, s2 = ops.rms_norm_per_block_quant(h2, norm_w, 1e-6, torch.float8_e4m3fn, [1, 32],
                                              residual=r2, scale_ue8m0=True)
        torch.xpu.synchronize()
        print("scale dtype/shape/stride", s2.dtype, tuple(s2.shape), s2.stride())
        s2 = s2.view(torch.float8_e8m0fnu) if s2.dtype != torch.float8_e8m0fnu else s2
        print("residual equal:", torch.equal(r1, r2))
        print("scale diff:", (s1.view(torch.uint8) != s2.contiguous().view(torch.uint8)).sum().item(), "/", s1.numel())
        dq = (q1.view(torch.uint8) != q2.view(torch.uint8))
        print("q diff:", dq.sum().item(), "/", q1.numel(),
              "max |deq diff|:", (q1.float() - q2.float()).abs().max().item())
        lg_ref = h1 @ gate_w
        lg_a = gate_fp8(q2) if args.gate == "scaled" else None
        if lg_a is not None:
            # fp8 x with per-32 e8m0 scales: dequant for an accuracy view of the router
            deq = (q2.float().view(m, H // 32, 32) * s2.float().view(m, H // 32, 1)).view(m, H)
            lg_deq = deq.bfloat16() @ gate_w
            t_ref = torch.topk(lg_ref.float(), K, -1).indices.sort(-1).values
            t_deq = torch.topk(lg_deq.float(), K, -1).indices.sort(-1).values
            print("router top-8 set equal (mxfp8 dequant vs bf16, random data):",
                  (t_ref == t_deq).all(-1).float().mean().item())
        return

    print(f"device={args.device} calls={len(calls)} gate={args.gate} assign={args.assign}")
    tot = defaultdict(lambda: defaultdict(list))
    printed = False
    for i, (step, layer, counts) in enumerate(calls):
        c = mb.Call(counts, args.assign, i, dev, gen, mxfp_scale_padded_rows)
        for mode in args.modes.split(","):
            for _ in range(args.warmup):
                run(mode, c)
            torch.xpu.synchronize()
            with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
                for _ in range(args.iters):
                    run(mode, c)
                torch.xpu.synchronize()
            per = defaultdict(float)
            for ev in prof.key_averages():
                us = getattr(ev, "self_device_time_total", None) or getattr(ev, "self_xpu_time_total", 0.0)
                if not us:
                    continue
                if args.verbose and not printed:
                    print(f"   [{mode}] {us / args.iters:8.2f}  {ev.key[:110]}")
                per[group(ev.key)] += us / args.iters
            for g, us in per.items():
                tot[mode][g].append(us)
        printed = True
        del c
        torch.xpu.empty_cache()

    gs = ["norm", "w13_quant", "gate", "topk", "remap"]
    others = sorted({g for d in tot.values() for g in d if g not in gs})
    print(f"\nus per call, mean over {len(calls)} calls ('other' includes the o_proj-output restore copy)")
    print(f"{'mode':5} " + " ".join(f"{g:>10}" for g in gs) + f" {'sum':>9}  others")
    for mode, d in tot.items():
        mean = {g: statistics.fmean(v) for g, v in d.items()}
        s = sum(mean.get(g, 0.0) for g in gs)
        print(f"{mode:5} " + " ".join(f"{mean.get(g, 0.0):10.1f}" for g in gs) + f" {s:9.1f}  " +
              " ".join(f"{g}={mean[g]:.1f}" for g in others if g in mean))


if __name__ == "__main__":
    main()

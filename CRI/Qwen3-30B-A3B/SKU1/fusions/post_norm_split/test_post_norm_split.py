#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""K1 PostNormMx + K2 RouterGemmNorm vs the current three kernels
(fused_add_rms_norm -> per_token_group_fp8_quant mxfp8 -> F.linear gate), with the
real post_attention_layernorm / mlp.gate weights of Qwen3-30B-A3B (MXFP8 checkpoint).

K1's outputs (residual, xq, xs, and its debug bf16 norm) must be bit-identical.
K2's logits must be bit-identical to the same router GEMM run on the reference
norm ("plain"): that proves the prologue rebuilds the norm exactly. Against
oneDNN's F.linear the logits differ only by the fp32 accumulation order
(rounding ties, ~0.02% of values; see check_logits.py), reported separately.

  python test_post_norm_split.py --device 0
"""
import argparse
from pathlib import Path

import torch
from safetensors import safe_open

import vllm._custom_ops  # noqa: F401  (_C ops)

HERE = Path(__file__).resolve().parent
CKPT = ("/root/.cache/huggingface/hub/models--INCModel2--Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound/"
        "snapshots/db8380e17be91656a2c7a9228fa6e8e6a799e077/model-00010-of-00010.safetensors")
H, E, K = 2048, 128, 8
EPS, QEPS = 1e-6, 1e-10
fi = torch.finfo(torch.float8_e4m3fn)


def weights(layer, dev):
    with safe_open(CKPT, "pt") as f:
        nw = f.get_tensor(f"model.layers.{layer}.post_attention_layernorm.weight").to(dev, torch.bfloat16)
        gw = f.get_tensor(f"model.layers.{layer}.mlp.gate.weight").to(dev, torch.bfloat16)
    return nw, gw


def layers_in_ckpt():
    with safe_open(CKPT, "pt") as f:
        return sorted({int(k.split(".")[2]) for k in f.keys()
                       if k.endswith("mlp.gate.weight") and k.startswith("model.layers.")})


def reference(hidden, residual, nw, gw):
    h, r = hidden.clone(), residual.clone()
    torch.ops._C.fused_add_rms_norm(h, r, nw, EPS)
    q = torch.empty(h.shape, dtype=torch.float8_e4m3fn, device=h.device)
    s = torch.empty((h.shape[0], H // 32), dtype=torch.float8_e8m0fnu, device=h.device)
    torch.ops._C.per_token_group_fp8_quant(h, q, s, 32, QEPS, fi.min, fi.max, True, False, False)
    logits = torch.nn.functional.linear(h, gw)
    return h, r, q, s, logits


def split(hidden, residual, nw, gw, cfg):
    m = hidden.shape[0]
    dev = hidden.device
    r = residual.clone()
    q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    ir = torch.empty(m, dtype=torch.float32, device=dev)
    normed = torch.empty((m, H), dtype=torch.bfloat16, device=dev)
    lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    torch.ops._pns.post_norm_mx(hidden, r, nw, EPS, q, s, ir, normed)
    torch.ops._pns.router_gemm(r, ir, nw, gw, lg, cfg)
    return r, q, s, normed, lg


def diff(a, b):
    a = a.contiguous().view(torch.uint8)
    b = b.contiguous().view(torch.uint8)
    return int((a != b).sum().item())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", type=int, default=0)
    ap.add_argument("--cfgs", default="0,1,2,3,4,5,6")
    ap.add_argument("--ms", default="4096,1,37,300,4097,8192")
    ap.add_argument("--layers", default="", help="default: every layer in the checkpoint file")
    args = ap.parse_args()
    torch.ops.load_library(str(HERE / "_post_norm_split.so"))
    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    layers = [int(x) for x in args.layers.split(",")] if args.layers else layers_in_ckpt()
    cfgs = [int(c) for c in args.cfgs.split(",")]
    g = torch.Generator(device=dev).manual_seed(0)
    fails = 0
    total = 0
    vs_onednn = []
    for layer in layers:
        nw, gw = weights(layer, dev)
        for m in [int(x) for x in args.ms.split(",")]:
            hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
            residual = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g) * 4
            h_ref, r_ref, q_ref, s_ref, lg_ref = reference(hidden, residual, nw, gw)
            for cfg in cfgs:
                r, q, s, normed, lg = split(hidden, residual, nw, gw, cfg)
                plain = torch.empty_like(lg)
                torch.ops._pns.router_gemm(h_ref, None, None, gw, plain, cfg)
                torch.xpu.synchronize()
                d = {"residual": diff(r, r_ref), "norm": diff(normed, h_ref), "xq": diff(q, q_ref),
                     "xs": diff(s, s_ref), "logits_vs_plain": diff(lg, plain)}
                onednn = diff(lg, lg_ref)
                total += 1
                vs_onednn.append(onednn / lg.numel())
                if any(d.values()):
                    fails += 1
                    print(f"layer {layer} m={m} cfg{cfg}: " + " ".join(f"{k}={v}" for k, v in d.items()))
    print(f"{total - fails} / {total} (layer, m, cfg) cases: K1 outputs bit-identical, K2 == plain")
    print(f"K2 logits != oneDNN F.linear: max {100 * max(vs_onednn):.4f}% of values per case")


if __name__ == "__main__":
    main()

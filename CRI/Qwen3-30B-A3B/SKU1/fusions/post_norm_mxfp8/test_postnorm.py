#!/usr/bin/env python3
"""postnorm_mx_gate vs the current three kernels (fused_add_rms_norm -> per_token_group mxfp8
-> bf16 gate GEMM), with the real post_attention_layernorm / mlp.gate weights of one layer."""
import argparse

import torch
from safetensors import safe_open

import vllm._custom_ops  # noqa: F401  (_C ops)

SO = "/mnt/cached_oses/qiming/tmp_fused_emu/postnorm/_pnmx.so"
CKPT = ("/root/.cache/huggingface/hub/models--INCModel2--Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound/"
        "snapshots/db8380e17be91656a2c7a9228fa6e8e6a799e077/model-00010-of-00010.safetensors")
torch.ops.load_library(SO)
dev = "xpu"
H, E, K = 2048, 128, 8
EPS, QEPS = 1e-6, 1e-10
fi = torch.finfo(torch.float8_e4m3fn)


def pack_gate(W):
    """mlp.gate.weight [E, H] -> VNNI packed [H/2, E, 2] for postnorm_mx_gate."""
    e, h = W.shape
    return W.t().contiguous().view(h // 2, 2, e).permute(0, 2, 1).contiguous()


def weights(layer):
    with safe_open(CKPT, "pt") as f:
        nw = f.get_tensor(f"model.layers.{layer}.post_attention_layernorm.weight").to(dev, torch.bfloat16)
        gw = f.get_tensor(f"model.layers.{layer}.mlp.gate.weight").to(dev, torch.bfloat16)
    return nw, gw


def reference(hidden, residual, nw, gw):
    h, r = hidden.clone(), residual.clone()
    torch.ops._C.fused_add_rms_norm(h, r, nw, EPS)
    q = torch.empty(h.shape, dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((h.shape[0], H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    torch.ops._C.per_token_group_fp8_quant(h, q, s, 32, QEPS, fi.min, fi.max, True, False, False)
    logits = torch.mm(h, gw.t())  # ReplicatedLinear: F.linear(x, W)
    return h, r, q, s, logits


def fused(hidden, residual, nw, gwt, tm):
    r = residual.clone()
    m = hidden.shape[0]
    q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
    s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
    lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
    torch.ops._pnmx.postnorm_mx_gate(hidden, r, nw, gwt, q, s, lg, EPS, QEPS, tm)
    return r, q, s, lg


def topset(lg):
    return torch.topk(lg.float(), K, dim=-1).indices.sort(-1).values


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--layer", type=int, default=20)
    p.add_argument("--tms", default="8,16,32")
    p.add_argument("--ms", default="4096,1,37,300,4097,8192")
    args = p.parse_args()
    nw, gw = weights(args.layer)
    gwt = pack_gate(gw)
    g = torch.Generator(device=dev).manual_seed(0)
    bad = 0
    for m in [int(x) for x in args.ms.split(",")]:
        hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
        residual = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g) * 4
        h_ref, r_ref, q_ref, s_ref, lg_ref = reference(hidden, residual, nw, gw)
        lg_f32 = h_ref.float() @ gw.float().t()  # exact-ish router on the same normed bf16
        for tm in [int(x) for x in args.tms.split(",")]:
            r, q, s, lg = fused(hidden, residual, nw, gwt, tm)
            torch.xpu.synchronize()
            r_ok = torch.equal(r, r_ref)
            qd = (q.view(torch.uint8) != q_ref.view(torch.uint8)).sum().item()
            sd = (s.view(torch.uint8) != s_ref.view(torch.uint8)).sum().item()
            ld = (lg.float() - lg_ref.float()).abs()
            rel = (ld.max() / lg_ref.float().abs().max()).item()
            ulp = (lg.view(torch.int16) != lg_ref.view(torch.int16)).float().mean().item()
            t_ours, t_ref, t_f32 = topset(lg), topset(lg_ref), topset(lg_f32)
            agree = (t_ours == t_ref).all(-1).float().mean().item()
            ours_f32 = (t_ours == t_f32).all(-1).float().mean().item()
            ref_f32 = (t_ref == t_f32).all(-1).float().mean().item()
            ok = r_ok and qd == 0 and sd == 0
            bad += not ok
            print(f"m={m:5d} tm={tm:2d} residual={'eq' if r_ok else 'DIFF'} q diff={qd}/{q.numel()} "
                  f"scale diff={sd}/{s.numel()} logits: max rel {rel:.2e}, {100 * ulp:5.2f}% != ref | "
                  f"top8 set == ref {100 * agree:6.2f}%  (vs fp32: ours {100 * ours_f32:6.2f}%, "
                  f"ref {100 * ref_f32:6.2f}%)  {'OK' if ok else 'DIFF'}")
    print("all residual / mxfp8 bit-exact" if bad == 0 else f"{bad} cases with residual/mxfp8 differences")


if __name__ == "__main__":
    main()

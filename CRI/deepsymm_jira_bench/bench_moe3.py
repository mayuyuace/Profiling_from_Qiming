"""Qwen3-30B-A3B MoE layer (routed experts only), 4096 global tokens: vLLM vs DeepSymm.

Paths (all share the same global routing and the same expert weights):

  vllm_tp     plain-TP step, which is what vLLM runs when eager SP is off or the
              step is below the threshold: every rank holds all 4096 tokens ->
              MXFP8 quant -> XpuFusedMoe (remap + grouped GEMMs + moe_gather) on
              TP-sharded experts -> all_reduce (DeepSymm custom AR when it fits,
              else XCCL; both timed).
  vllm_sp     the same vLLM kernels in SP layout (not a path vLLM ships; built
              from vLLM components): local chunk -> [quant] -> XCCL all_gather ->
              XpuFusedMoe -> XCCL reduce_scatter.
                vllm_sp_bf16ag : gather BF16 then quantize all tokens
                vllm_sp_q8ag   : quantize local, gather FP8 data + E8M0 scales
  ds_ref      DeepSymm test reference: quant local -> XCCL all_gather ->
              symm_mem.local_permute_copy_ -> grouped GEMM (XPUGroupedGemmExperts)
              -> symm_mem.local_unpermute_copy_ -> XCCL reduce_scatter.
  ds_fused    exactly what vLLM eager-SP MoE runs (XPUDeepSymmPrepareFinalize +
              XPUGroupedGemmExperts): quant local -> SymmBuffer
              allgather_local_permute_fusion[_with_scale] -> grouped GEMM ->
              unpermute_reducescatter_fusion.

Per-stage rows split each path into dispatch (comm + permute), experts (GEMMs)
and combine (unpermute + comm), using the vLLM permute (_moe_C.remap_hidden_states)
and gather (_moe_C.moe_gather) kernels for the vllm_* paths.

The shared expert of Qwen3-30B-A3B does not exist (all layers are sparse).
"""

import argparse
import json
import os
import statistics

import torch
import torch.distributed as dist

p = argparse.ArgumentParser()
p.add_argument("--dtype", choices=["bf16", "mxfp8"], required=True)
p.add_argument("--warmup", type=int, default=10)
p.add_argument("--iters", type=int, default=30)
p.add_argument("--rounds", type=int, default=2)
p.add_argument("--tag", default="default")
p.add_argument("--out", default=None)
args = p.parse_args()

T, H, I, E, TOPK = 4096, 2048, 768, 128, 8

for k_dst, cands in (
    ("RANK", ("PMI_RANK", "OMPI_COMM_WORLD_RANK")),
    ("WORLD_SIZE", ("PMI_SIZE", "OMPI_COMM_WORLD_SIZE")),
    ("LOCAL_RANK", ("MPI_LOCALRANKID", "OMPI_COMM_WORLD_LOCAL_RANK")),
):
    if k_dst not in os.environ:
        for c in cands:
            if os.environ.get(c):
                os.environ[k_dst] = os.environ[c]
                break
os.environ.setdefault("MASTER_ADDR", "127.0.0.1")
os.environ.setdefault("MASTER_PORT", "29878")
local_rank = int(os.environ.get("LOCAL_RANK", os.environ["RANK"]))
torch.xpu.set_device(local_rank)
dev = torch.device(f"xpu:{local_rank}")
dist.init_process_group(backend="xccl", device_id=dev)
rank, tp = dist.get_rank(), dist.get_world_size()
group = dist.group.WORLD
Tl, Il = T // tp, I // tp

import vllm._custom_ops  # noqa: E402,F401
import vllm.model_executor.layers.fused_moe.modular_kernel as mk  # noqa: E402
from deep_symm.collectives import (  # noqa: E402
    all_reduce_out_of_place,
    query_deepsymm_allreduce_size,
)
from deep_symm.moe_tp import SymmBuffer  # noqa: E402
from vllm.model_executor.layers.fused_moe.activation import MoEActivation  # noqa: E402
from vllm.model_executor.layers.fused_moe.config import (  # noqa: E402
    FusedMoEConfig,
    FusedMoEParallelConfig,
    FusedMoEQuantConfig,
    RoutingMethodType,
)
from vllm.model_executor.layers.fused_moe.experts.xpu_grouped_gemm_moe import (  # noqa: E402
    XPUGroupedGemmExperts,
)
from vllm_xpu_kernels.fused_moe_interface import XpuFusedMoe  # noqa: E402

MX = args.dtype == "mxfp8"


def _xpu_mxfp8_quantize_impl(x: torch.Tensor, dtype: torch.dtype | None = None) -> tuple[torch.Tensor, torch.Tensor]:
    finfo = torch.finfo(torch.float8_e4m3fn)
    xq = torch.empty_like(x, dtype=torch.float8_e4m3fn)
    xs = torch.empty(x.shape[:-1] + (x.shape[-1] // 32,), device=x.device, dtype=torch.float8_e8m0fnu)
    torch.ops._C.per_token_group_fp8_quant(x, xq, xs, 32, 1e-10, finfo.min, finfo.max, True, False, False)
    return xq, xs


def _xpu_mxfp8_quantize_fake(x: torch.Tensor, dtype: torch.dtype | None = None) -> tuple[torch.Tensor, torch.Tensor]:
    return (torch.empty_like(x, dtype=torch.float8_e4m3fn),
            torch.empty(x.shape[:-1] + (x.shape[-1] // 32,), device=x.device, dtype=torch.float8_e8m0fnu))


if not hasattr(torch.ops.vllm, "xpu_mxfp8_quantize"):
    # Same registration vllm/_xpu_ops.py performs (that module cannot be
    # imported here: it pulls an incompatible deepklox). Body identical to
    # _xpu_mxfp8_quantize_impl for bf16 inputs.
    from vllm.utils.torch_utils import direct_register_custom_op

    direct_register_custom_op(op_name="xpu_mxfp8_quantize", op_func=_xpu_mxfp8_quantize_impl,
                              fake_impl=_xpu_mxfp8_quantize_fake)


def quant(x):
    """moe_kernel_quantize_input(quant_dtype="mxfp8") on XPU == xpu_mxfp8_quantize."""
    if not MX:
        return x, None
    return torch.ops.vllm.xpu_mxfp8_quantize(x, None)


# ------------------------------------------------------------------ data
g = torch.Generator(device=dev).manual_seed(7)  # identical routing on all ranks
x_full = torch.randn(T, H, device=dev, dtype=torch.bfloat16, generator=g)
scores = torch.rand(T, E, device=dev, generator=g)
topk_w_full, topk_ids_full = torch.topk(scores.softmax(-1), TOPK, dim=-1)
topk_w_full = (topk_w_full / topk_w_full.sum(-1, keepdim=True)).float().contiguous()
topk_ids_full = topk_ids_full.to(torch.int32).contiguous()
sl = slice(rank * Tl, (rank + 1) * Tl)
x_loc = x_full[sl].contiguous()
topk_w_loc = topk_w_full[sl].contiguous()
topk_ids_loc = topk_ids_full[sl].contiguous()

torch.manual_seed(100 + rank)  # TP shard of the intermediate dim differs per rank
if MX:
    w13 = (torch.randn(E, 2 * Il, H, device=dev) * 0.5).to(torch.float8_e4m3fn)
    w2 = (torch.randn(E, H, Il, device=dev) * 0.5).to(torch.float8_e4m3fn)
    w13_s = torch.randint(118, 122, (E, 2 * Il, H // 32), device=dev, dtype=torch.uint8).view(torch.float8_e8m0fnu)
    w2_s = torch.randint(118, 122, (E, H, Il // 32), device=dev, dtype=torch.uint8).view(torch.float8_e8m0fnu)
else:
    w13 = torch.randn(E, 2 * Il, H, device=dev, dtype=torch.bfloat16) * 0.02
    w2 = torch.randn(E, H, Il, device=dev, dtype=torch.bfloat16) * 0.02
    w13_s = w2_s = None

# vLLM TP experts (XPUExperts / XPUExpertsMxFp8 -> XpuFusedMoe); prepack in place.
# XPUGroupedGemmExperts sees the same markers and reuses that layout, as in vLLM.
fmoe = XpuFusedMoe(w13=w13, w13_scales=w13_s, w13_bias=None, w2=w2, w2_scales=w2_s, w2_bias=None,
                   n_experts_per_token=TOPK, activation="silu", num_experts=E)
fmoe.prepack_weights()

qc = (FusedMoEQuantConfig.make(quant_dtype="mxfp8", w1_scale=w13_s, w2_scale=w2_s)
      if MX else FusedMoEQuantConfig.make())
moe_cfg = FusedMoEConfig(
    num_experts=E, experts_per_token=TOPK, hidden_dim=H, intermediate_size=I,
    num_local_experts=E, num_logical_experts=E, activation=MoEActivation.SILU, device=dev,
    routing_method=RoutingMethodType.Renormalize,
    moe_parallel_config=FusedMoEParallelConfig.make_no_parallel(), in_dtype=torch.bfloat16)
gexp = XPUGroupedGemmExperts(moe_config=moe_cfg, quant_config=qc)
gexp.b_prepacked = getattr(w13, "xpu_b_prepacked", False)
M_perm = T * TOPK
ws13 = torch.empty(M_perm, 2 * Il, device=dev, dtype=torch.bfloat16)
ws2 = torch.empty(M_perm, Il, device=dev, dtype=torch.bfloat16)
perm_out = torch.empty(M_perm, H, device=dev, dtype=torch.bfloat16)


def grouped_gemm(hs, hs_scale, rows_per_expert):
    gexp.apply(output=perm_out, hidden_states=hs, w1=w13, w2=w2, topk_weights=topk_w_full,
               topk_ids=topk_ids_full, activation=MoEActivation.SILU, global_num_experts=E,
               expert_map=None, a1q_scale=hs_scale, a2_scale=None, workspace13=ws13, workspace2=ws2,
               expert_tokens_meta=mk.ExpertTokensMetadata(expert_num_tokens=rows_per_expert,
                                                          expert_num_tokens_cpu=None),
               apply_router_weight_on_input=False)
    return perm_out


# ------------------------------------------------------------------ comm helpers (vLLM)
ar_max = query_deepsymm_allreduce_size(tp)


def xccl_ag(x):
    xv = x.view(torch.uint8) if x.element_size() == 1 else x
    out = torch.empty((xv.shape[0] * tp,) + xv.shape[1:], dtype=xv.dtype, device=dev)
    dist.all_gather_into_tensor(out, xv, group=group)
    return out.view(x.dtype)


def xccl_rs(x):
    out = torch.empty((x.shape[0] // tp,) + x.shape[1:], dtype=x.dtype, device=dev)
    dist.reduce_scatter_tensor(out, x, group=group)
    return out


def xccl_ar(x):
    out = torch.empty_like(x)
    if hasattr(dist, "all_reduce_out"):
        dist.all_reduce_out(out, x, group=group)
    else:
        out.copy_(x)
        dist.all_reduce(out, group=group)
    return out


def ds_ar(x):  # vLLM DeepSymmAllreduce.all_reduce
    out = torch.empty_like(x)
    all_reduce_out_of_place(x, out, group=group)
    return out


ar_bytes = T * H * 2
vllm_ar = ds_ar if ar_bytes <= ar_max else xccl_ar


def fused_moe(hs, hs_scale):
    out = torch.empty(hs.shape[0], H, device=dev, dtype=torch.bfloat16)
    tw = topk_w_full if hs.shape[0] == T else topk_w_loc
    ti = topk_ids_full if hs.shape[0] == T else topk_ids_loc
    fmoe.apply(output=out, hidden_states=hs, topk_weights=tw, topk_ids=ti, a1q_scale=hs_scale)
    return out


# ------------------------------------------------------------------ vLLM permute / gather (standalone)
def vllm_remap(hs, hs_scale):
    """XpuFusedMoe._apply_kernel's remap_hidden_states call."""
    n = hs.shape[0] * TOPK
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    rem = torch.empty(n, hs.shape[1], dtype=hs.dtype, device=dev)
    rem_s = (torch.empty(mxfp_scale_padded_rows(n, E), hs_scale.shape[1], dtype=hs_scale.dtype, device=dev)
             if hs_scale is not None else None)
    rpe = torch.empty(E, dtype=torch.int32, device=dev)
    u2p = torch.empty(hs.shape[0], TOPK, dtype=torch.int32, device=dev)
    desc = torch.empty(2, E + 1, dtype=torch.int32, device=dev) if hs_scale is not None else None
    p2u = torch.empty(n, dtype=torch.int32, device=dev)
    torch.ops._moe_C.remap_hidden_states(
        hidden_states=hs, hidden_states_scales=hs_scale, remapped_hidden_states=rem,
        remapped_hidden_states_scales=rem_s, expert_map=None, rows_per_expert=rpe,
        unpermuted_row_to_permuted_row=u2p, topk_ids=topk_ids_full, total_experts_num=E,
        local_experts_num=E, expert_scale_desc=desc, expert_plan=None, permuted_to_unpermuted_row=p2u)
    return rem, rem_s, rpe, u2p, p2u


_, _, _, U2P, P2U = vllm_remap(*quant(x_full))


def vllm_gather(gemm2_out):
    out = torch.empty(T, H, device=dev, dtype=torch.bfloat16)
    torch.ops._moe_C.moe_gather(out, gemm2_out, topk_w_full, U2P, E, P2U)
    return out


# ------------------------------------------------------------------ DeepSymm
xq_loc, xs_loc = quant(x_loc)
sbuf = SymmBuffer(group=group, num_max_tokens_per_rank=Tl, hidden=H, num_topk=TOPK,
                  combine_reduce_type=torch.bfloat16,
                  dispatch_scale_dtype=xs_loc.dtype if MX else torch.float32,
                  dispatch_group_size=(H // xs_loc.shape[-1]) if MX else None)
remapped = torch.empty(M_perm, H, device=dev, dtype=xq_loc.dtype)
_state = {}


def ds_dispatch(xq, xs):
    """XPUDeepSymmPrepareFinalize.prepare (after quant)."""
    if MX:
        _, rscale, h = sbuf.allgather_local_permute_fusion_with_scale(
            hidden_shard=xq, topk_idx=topk_ids_loc, topk_weights=topk_w_loc, num_experts=E,
            remap_hidden_states=remapped, scale=xs, expert_map=None)
    else:
        _, h = sbuf.allgather_local_permute_fusion(
            hidden_shard=xq, topk_idx=topk_ids_loc, topk_weights=topk_w_loc, num_experts=E,
            remap_hidden_states=remapped, expert_map=None)
        rscale = None
    _state["h"] = h
    return remapped, rscale, h


out_loc = torch.empty(Tl, H, device=dev, dtype=torch.bfloat16)


def ds_combine(expert_out, h):
    sbuf.unpermute_reducescatter_fusion(expert_output=expert_out, handle=h, output=out_loc)
    return out_loc


# Handle / permutation used by the ds_ref path (same layout as the fused dispatch).
_, R_SCALE, HANDLE = ds_dispatch(xq_loc, xs_loc)
ABS = HANDLE.abs_scatter_idx.contiguous()
GW = HANDLE.global_topk_weights.contiguous()
RPE_DS = HANDLE.rows_per_expert


def ds_ref_dispatch(xq, xs):
    g_hidden = xccl_ag(xq)
    out = torch.empty(M_perm, H, device=dev, dtype=xq.dtype)
    torch.ops.symm_mem.local_permute_copy_(g_hidden, ABS, 0, out)
    if xs is None:
        return out, None
    g_scale = xccl_ag(xs)
    out_s = torch.empty(M_perm, xs.shape[1], device=dev, dtype=xs.dtype)
    torch.ops.symm_mem.local_permute_copy_(g_scale, ABS, 0, out_s)
    return out, out_s


def ds_ref_combine(expert_out):
    contrib = torch.empty(T, H, device=dev, dtype=torch.bfloat16)
    torch.ops.symm_mem.local_unpermute_copy_(expert_out, ABS, GW, 0, T, contrib)
    return xccl_rs(contrib)


# ------------------------------------------------------------------ full paths
def p_vllm_tp(ar=vllm_ar):
    return ar(fused_moe(*quant(x_full)))


def p_vllm_sp_bf16ag():
    return xccl_rs(fused_moe(*quant(xccl_ag(x_loc))))


def p_vllm_sp_q8ag():
    xq, xs = quant(x_loc)
    if MX:
        return xccl_rs(fused_moe(xccl_ag(xq), xccl_ag(xs)))
    return xccl_rs(fused_moe(xccl_ag(xq), None))


def p_ds_ref():
    hs, hss = ds_ref_dispatch(*quant(x_loc))
    return ds_ref_combine(grouped_gemm(hs, hss, RPE_DS))


def p_ds_fused():
    hs, hss, h = ds_dispatch(*quant(x_loc))
    return ds_combine(grouped_gemm(hs, hss, h.rows_per_expert), h)


# ------------------------------------------------------------------ correctness
def rel(a, b):
    return ((a.float() - b.float()).norm() / b.float().norm()).item()


ref_full = p_vllm_tp(xccl_ar)[sl]
checks = {
    "vllm_tp_dsAR": rel(p_vllm_tp(ds_ar)[sl], ref_full) if ar_bytes <= ar_max else None,
    "vllm_sp_bf16ag": rel(p_vllm_sp_bf16ag(), ref_full),
    "vllm_sp_q8ag": rel(p_vllm_sp_q8ag(), ref_full),
    "ds_ref": rel(p_ds_ref(), ref_full),
    "ds_fused": rel(p_ds_fused(), ref_full),
}

# ------------------------------------------------------------------ stage inputs
Q_FULL = quant(x_full)
G_BF16 = xccl_ag(x_loc)
PERM_HS, PERM_S, _, _, _ = vllm_remap(*Q_FULL)
GEMM2_OUT = torch.randn(M_perm, H, device=dev, dtype=torch.bfloat16)
MOE_OUT = fused_moe(*Q_FULL)
DS_HS, DS_S, _ = ds_dispatch(xq_loc, xs_loc)

paths = {
    # full routed-MoE layer
    "full/vllm_tp": p_vllm_tp,
    "full/vllm_tp_xcclAR": lambda: p_vllm_tp(xccl_ar),
    "full/vllm_sp_bf16ag": p_vllm_sp_bf16ag,
    "full/vllm_sp_q8ag": p_vllm_sp_q8ag,
    "full/ds_ref": p_ds_ref,
    "full/ds_fused": p_ds_fused,
    # dispatch = (quant) + comm + permute
    "dispatch/vllm_tp(quant+remap, no comm)": lambda: vllm_remap(*quant(x_full)),
    "dispatch/vllm_sp_bf16ag(AG+quant+remap)": lambda: vllm_remap(*quant(xccl_ag(x_loc))),
    "dispatch/vllm_sp_q8ag(quant+AG+remap)": lambda: vllm_remap(
        xccl_ag(quant(x_loc)[0]), xccl_ag(quant(x_loc)[1]) if MX else None),
    "dispatch/ds_ref(quant+AG+permute)": lambda: ds_ref_dispatch(*quant(x_loc)),
    "dispatch/ds_fused(quant+fused)": lambda: ds_dispatch(*quant(x_loc)),
    # experts (GEMMs) only
    "experts/XpuFusedMoe(incl remap+gather)": lambda: fused_moe(*Q_FULL),
    "experts/grouped_gemm(ds layout)": lambda: grouped_gemm(DS_HS, DS_S, RPE_DS),
    # combine = unpermute + comm
    "combine/vllm_tp(gather+AR)": lambda: vllm_ar(vllm_gather(GEMM2_OUT)),
    "combine/vllm_tp(gather+xcclAR)": lambda: xccl_ar(vllm_gather(GEMM2_OUT)),
    "combine/vllm_sp(gather+RS)": lambda: xccl_rs(vllm_gather(GEMM2_OUT)),
    "combine/ds_ref(unpermute+RS)": lambda: ds_ref_combine(GEMM2_OUT),
    "combine/ds_fused": lambda: ds_combine(GEMM2_OUT, HANDLE),
    # pieces
    "piece/AR_only": lambda: vllm_ar(MOE_OUT),
    "piece/xcclAR_only": lambda: xccl_ar(MOE_OUT),
    "piece/RS_only": lambda: xccl_rs(MOE_OUT),
    "piece/AG_bf16_only": lambda: xccl_ag(x_loc),
    "piece/remap_only": lambda: vllm_remap(*Q_FULL),
    "piece/moe_gather_only": lambda: vllm_gather(GEMM2_OUT),
    "piece/quant_full": lambda: quant(x_full),
    "piece/quant_local": lambda: quant(x_loc),
}


def time_b2b(fn):
    for _ in range(args.warmup):
        fn()
    torch.xpu.synchronize()
    dist.barrier()
    s, e = torch.xpu.Event(enable_timing=True), torch.xpu.Event(enable_timing=True)
    s.record()
    for _ in range(args.iters):
        fn()
    e.record()
    e.synchronize()
    t = torch.tensor([s.elapsed_time(e) / args.iters], device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX, group=group)
    return t.item()


res = {k: [] for k in paths}
for _ in range(args.rounds):
    for k, f in paths.items():
        res[k].append(time_b2b(f))

env_snapshot = {k: v for k, v in os.environ.items()
                if k.startswith(("FUSION_RING", "RING_", "MOE_TP", "VLLM_XPU", "XPU_"))}
for k in paths:
    rec = dict(tag=args.tag, tp=tp, dtype=args.dtype, path=k, b2b=statistics.median(res[k]),
               samples=res[k], ar_impl="deepsymm" if vllm_ar is ds_ar else "xccl",
               rel_err_vs_vllm_tp=checks, env=env_snapshot)
    if rank == 0:
        print(json.dumps({kk: vv for kk, vv in rec.items() if kk not in ("env", "rel_err_vs_vllm_tp")}), flush=True)
        if args.out:
            with open(args.out, "a") as fh:
                fh.write(json.dumps(rec) + "\n")
if rank == 0:
    print("rel_err vs vllm_tp:", json.dumps(checks), flush=True)

dist.barrier()
dist.destroy_process_group()

"""Three-way comparison of the eager-SP linear comm+GEMM ops (Qwen3-30B-A3B).

Paths, all starting from the same BF16 activation that vLLM holds at the call site:
  vllm      : what vLLM runs with eager SP but WITHOUT --enable-eager-sp-fuse-gemm-comms
              (SPMode.SP): XCCL all_gather(BF16) -> XPUMxFp8LinearKernel (quant +
              _xpu_C.fp8_gemm), or GEMM -> XCCL reduce_scatter.  BF16 uses F.linear
              (or _xpu_C.bf16_gemm when VLLM_XPU_USE_VLLM_KERNELS_BF16_GEMM=1).
  vllm_rm   : same as vllm but with row-major activation scales, i.e. what the
              non-fused vLLM GEMM gets once DeepSymm fused comm is enabled
              (deep_symm.py sets layer.mxfp8_block_major_a_scale = False). MXFP8 only.
  ds_ref    : DeepSymm's own benchmark reference (_plain_* : collective + aten GEMM).
  ds_fused  : the exact DeepSymm call vLLM makes (DeepSymm*FusedCommKernel).

Kernel-only rows (``*_kernel``) feed pre-quantized FP8 input, i.e. exactly what
DeepSymm's own tests time. GEMM-only rows time the single-device GEMMs.

M is fixed to 4096 global tokens. Nothing in deep_symm or vllm is modified.
"""

import argparse
import json
import os
import statistics

import torch
import torch.distributed as dist
import torch.nn.functional as F

p = argparse.ArgumentParser()
p.add_argument("--dtype", choices=["bf16", "mxfp8"], required=True)
p.add_argument("--ops", default="ag,rs")
p.add_argument("--warmup", type=int, default=20)
p.add_argument("--iters", type=int, default=50)
p.add_argument("--rounds", type=int, default=3)
p.add_argument("--tag", default="default")
p.add_argument("--out", default=None, help="append JSON lines here (rank 0)")
p.add_argument("--gemm-only", action="store_true", help="also time single-device GEMMs")
p.add_argument("--profile", action="store_true", help="dump kineto traces to ./traces")
args = p.parse_args()

M_GLOBAL = 4096
HIDDEN = 2048
QKV_TOTAL = 5120  # (32 + 2*4) * 128
ATTN_TOTAL = 4096  # 32 * 128

# ---------------------------------------------------------------- distributed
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
os.environ.setdefault("MASTER_PORT", "29877")
local_rank = int(os.environ.get("LOCAL_RANK", os.environ["RANK"]))
torch.xpu.set_device(local_rank)
dev = torch.device(f"xpu:{local_rank}")
dist.init_process_group(backend="xccl", device_id=dev)
rank, tp = dist.get_rank(), dist.get_world_size()
group = dist.group.WORLD
gname = group.group_name

from deep_symm import async_tp  # noqa: E402
from deep_symm.async_tp import (  # noqa: E402
    _plain_all_gather_matmul,
    _plain_all_gather_scaled_matmul,
    _plain_matmul_reduce_scatter,
    _plain_scaled_matmul_reduce_scatter,
    _scaled_mm,
)

ST = async_tp.ScalingType
torch.manual_seed(1234 + rank)


# ---------------------------------------------------------------- vLLM pieces
def vllm_all_gather(x):  # GroupCoordinator.all_gather(dim=0) -> XCCL
    out = torch.empty((x.shape[0] * tp,) + x.shape[1:], dtype=x.dtype, device=x.device)
    dist.all_gather_into_tensor(out, x, group=group)
    return out


def vllm_reduce_scatter(x):  # XpuCommunicator.reduce_scatter(dim=0) -> XCCL
    out = torch.empty((x.shape[0] // tp,) + x.shape[1:], dtype=x.dtype, device=x.device)
    dist.reduce_scatter_tensor(out, x.contiguous(), group=group)
    return out


import vllm._custom_ops  # noqa: E402,F401  registers torch.ops._C / _xpu_C

if args.dtype == "mxfp8":
    from vllm.model_executor.kernels.linear.mxfp8.xpu import (
        _gemm_accepts_block_major_a_scale,
        _quant_mxfp8_block_major,
    )

    def xpu_mxfp8_quantize(x):
        # Verbatim body of vllm/_xpu_ops.py::_xpu_mxfp8_quantize_impl (the op
        # behind torch.ops.vllm.xpu_mxfp8_quantize); importing vllm._xpu_ops
        # pulls an incompatible deepklox in this env.
        dtype = torch.float8_e4m3fn
        finfo = torch.finfo(dtype)
        x_q = torch.empty_like(x, dtype=dtype)
        shape = x.shape[:-1] + (x.shape[-1] // 32,)
        e8m0 = x.dtype in (torch.bfloat16, torch.float16) and x.data_ptr() % 16 == 0
        x_s = torch.empty(shape, device=x.device,
                          dtype=torch.float8_e8m0fnu if e8m0 else torch.float32)
        torch.ops._C.per_token_group_fp8_quant(
            x, x_q, x_s, 32, 1e-10, finfo.min, finfo.max, True, False, False)
        if not e8m0:
            x_s = x_s.to(torch.float8_e8m0fnu)
        return x_q, x_s


class Layer:
    """Weight held the way vLLM holds it after process_weights_after_loading."""

    def __init__(self, n, k):
        self.n, self.k = n, k
        layout_ab = os.environ.get("VLLM_XPU_FORCE_AB_LAYOUT_WEIGHT", "0") == "1"
        self.layout_ab = layout_ab
        if args.dtype == "bf16":
            w = torch.randn(n, k, device=dev, dtype=torch.bfloat16) * 0.02
            self.weight = w.t().contiguous().t() if layout_ab else w
        else:
            w = (torch.randn(n, k, device=dev, dtype=torch.bfloat16)).to(torch.float8_e4m3fn)
            self.weight = w.t().contiguous().t() if layout_ab else w
            # e8m0 around 2^-6
            s = torch.randint(118, 124, (n, k // 32), device=dev, dtype=torch.uint8)
            self.scale_kn = s.t().contiguous().view(torch.float8_e8m0fnu)  # oneDNN [K/32, N]
            self.scale_nk = s.contiguous().view(torch.float8_e8m0fnu)  # DeepSymm [N, K/32]
            self.block_major = _gemm_accepts_block_major_a_scale(M_GLOBAL, n, k, layout_ab)

    # XPUMxFp8LinearKernel.apply_weights
    def vllm_gemm(self, x, row_major=False):
        if args.dtype == "bf16":
            if os.environ.get("VLLM_XPU_USE_VLLM_KERNELS_BF16_GEMM", "0") == "1":
                return torch.ops._xpu_C.bf16_gemm(x, self.weight.t(), x.dtype, None)
            return F.linear(x, self.weight)
        if self.block_major and not row_major:
            xq, xs = _quant_mxfp8_block_major(x)
        else:
            xq, xs = xpu_mxfp8_quantize(x)
        return torch.ops._xpu_C.fp8_gemm(xq, self.weight.t(), torch.bfloat16, xs, self.scale_kn, None)

    def quant(self, x):  # DeepSymmMXFP8FusedCommKernel._get_quantized_inputs
        xq, xs = xpu_mxfp8_quantize(x.view(-1, x.shape[-1]))
        if xs.dtype == torch.uint8:
            xs = xs.view(torch.float8_e8m0fnu)
        return xq, xs


def make_case(op):
    if op == "ag":  # qkv_proj: local tokens in, full tokens out
        lay = Layer(QKV_TOTAL // tp, HIDDEN)
        x = torch.randn(M_GLOBAL // tp, HIDDEN, device=dev, dtype=torch.bfloat16)
    else:  # o_proj: full tokens in, local tokens out
        lay = Layer(HIDDEN, ATTN_TOTAL // tp)
        x = torch.randn(M_GLOBAL, ATTN_TOTAL // tp, device=dev, dtype=torch.bfloat16)
    paths = {}
    W = lay.weight.t()
    if args.dtype == "bf16":
        if op == "ag":
            paths["vllm"] = lambda: lay.vllm_gemm(vllm_all_gather(x))
            paths["ds_ref"] = lambda: _plain_all_gather_matmul(x, W, 0, gname)
            paths["ds_fused"] = lambda: async_tp.fused_all_gather_matmul(x, W, gather_dim=0, group_name=gname)
        else:
            paths["vllm"] = lambda: vllm_reduce_scatter(lay.vllm_gemm(x))
            paths["ds_ref"] = lambda: _plain_matmul_reduce_scatter(x, W, "sum", 0, gname)
            paths["ds_fused"] = lambda: async_tp.fused_matmul_reduce_scatter(x, W, "sum", 0, gname)
        return lay, x, paths, {}

    common = dict(recipe_a=ST.BlockWise1x32, recipe_b=ST.BlockWise1x32)
    xq0, xs0 = lay.quant(x)

    if op == "ag":
        def ref(xq, xs):
            return _plain_all_gather_scaled_matmul(
                xq, W, xs, lay.scale_nk, 0, gname, None, None, torch.bfloat16, False, **common
            )

        def fused(xq, xs):
            return async_tp.fused_all_gather_scaled_matmul_v2(
                xq, W, xs, lay.scale_nk, ST.BlockWise1x32, ST.BlockWise1x32,
                gather_dim=0, group_name=gname, bias=None, result_scale=None,
                out_dtype=torch.bfloat16, use_fast_accum=False, return_A=False,
            )

        paths["vllm"] = lambda: lay.vllm_gemm(vllm_all_gather(x))
        paths["vllm_rm"] = lambda: lay.vllm_gemm(vllm_all_gather(x), row_major=True)
    else:
        def ref(xq, xs):
            return _plain_scaled_matmul_reduce_scatter(
                xq, W, xs, lay.scale_nk, "sum", 0, 0, gname, [xq.shape[0], lay.n],
                None, None, torch.bfloat16, False, **common
            )

        def fused(xq, xs):
            return async_tp.fused_scaled_matmul_v2_reduce_scatter(
                xq, W, xs, lay.scale_nk, ST.BlockWise1x32, ST.BlockWise1x32,
                "sum", 0, 0, gname, [xq.shape[0], lay.n], None, None, torch.bfloat16, False,
            )

        paths["vllm"] = lambda: vllm_reduce_scatter(lay.vllm_gemm(x))
        paths["vllm_rm"] = lambda: vllm_reduce_scatter(lay.vllm_gemm(x, row_major=True))

    paths["ds_ref"] = lambda: ref(*lay.quant(x))
    paths["ds_fused"] = lambda: fused(*lay.quant(x))
    kernel_paths = {
        "ds_ref_kernel": lambda: ref(xq0, xs0),
        "ds_fused_kernel": lambda: fused(xq0, xs0),
        "quant_only": lambda: lay.quant(x),
    }
    return lay, x, paths, kernel_paths


# ---------------------------------------------------------------- timing
def time_path(fn):
    """Per-iteration time, ranks aligned before every iteration; returns the
    per-iteration max across ranks (the slowest rank defines the step)."""
    for _ in range(args.warmup):
        fn()
    torch.xpu.synchronize()
    dist.barrier()
    times = []
    for _ in range(args.iters):
        torch.xpu.synchronize()
        dist.barrier()
        torch.xpu.synchronize()
        s = torch.xpu.Event(enable_timing=True)
        e = torch.xpu.Event(enable_timing=True)
        s.record()
        fn()
        e.record()
        e.synchronize()
        times.append(s.elapsed_time(e))
    t = torch.tensor(times, device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX, group=group)
    return t.cpu().tolist()


def time_b2b(fn, n=None):
    """Back-to-back (no per-iteration barrier): closer to a model forward."""
    n = n or args.iters
    for _ in range(args.warmup):
        fn()
    torch.xpu.synchronize()
    dist.barrier()
    s = torch.xpu.Event(enable_timing=True)
    e = torch.xpu.Event(enable_timing=True)
    s.record()
    for _ in range(n):
        fn()
    e.record()
    e.synchronize()
    t = torch.tensor([s.elapsed_time(e) / n], device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX, group=group)
    return t.item()


def summarize(ts):
    ts = sorted(ts)
    return dict(
        median=statistics.median(ts),
        mean=statistics.fmean(ts),
        p10=ts[len(ts) // 10],
        p90=ts[(len(ts) * 9) // 10],
        min=ts[0],
    )


def rel_err(a, b):
    a, b = a.float(), b.float()
    return ((a - b).norm() / b.norm().clamp_min(1e-12)).item()


def emit(rec):
    rec.update(tag=args.tag, tp=tp, dtype=args.dtype, M=M_GLOBAL)
    if rank == 0:
        print(json.dumps(rec), flush=True)
        if args.out:
            with open(args.out, "a") as f:
                f.write(json.dumps(rec) + "\n")


env_keys = sorted(k for k in os.environ if k.startswith(("ASYNC_TP", "DEEP_SYMM", "VLLM_XPU")))
env_snapshot = {k: os.environ[k] for k in env_keys}

for op in args.ops.split(","):
    lay, x, paths, kpaths = make_case(op)
    shape = dict(N=lay.n, K=lay.k, x=list(x.shape), layout="ab" if lay.layout_ab else "ba")
    if args.dtype == "mxfp8":
        shape["vllm_block_major_a_scale"] = bool(lay.block_major)

    # correctness: everything against vllm
    outs = {k: f() for k, f in paths.items()}
    torch.xpu.synchronize()
    errs = {k: rel_err(v, outs["vllm"]) for k, v in outs.items() if k != "vllm"}
    del outs

    allp = {**paths, **kpaths}
    acc = {k: [] for k in allp}
    b2b = {k: [] for k in allp}
    for _ in range(args.rounds):  # interleave paths across rounds to cancel drift
        for k, f in allp.items():
            acc[k] += time_path(f)
            b2b[k].append(time_b2b(f))
    for k in allp:
        emit(dict(op=op, path=k, **shape, **summarize(acc[k]),
                  b2b=statistics.median(b2b[k]), rel_err_vs_vllm=errs.get(k), env=env_snapshot))
    if args.profile:
        os.makedirs("traces", exist_ok=True)
        for k in ("vllm", "ds_ref", "ds_fused"):
            f = allp[k]
            torch.xpu.synchronize()
            dist.barrier()
            with torch.profiler.profile(activities=[
                    torch.profiler.ProfilerActivity.CPU,
                    torch.profiler.ProfilerActivity.XPU]) as prof:
                for _ in range(5):
                    f()
                torch.xpu.synchronize()
            base = f"traces/{args.tag}_{args.dtype}_tp{tp}_{op}_{k}_rank{rank}"
            prof.export_chrome_trace(base + ".json")
            with open(base + ".txt", "w") as fh:
                fh.write(prof.key_averages().table(sort_by="self_xpu_time_total", row_limit=30))
    del lay, x, paths, kpaths
    torch.xpu.empty_cache()

# ---------------------------------------------------------------- GEMM only
if args.gemm_only and args.dtype == "bf16":
    for op in args.ops.split(","):
        n, k = (QKV_TOTAL // tp, HIDDEN) if op == "ag" else (HIDDEN, ATTN_TOTAL // tp)
        lay = Layer(n, k)
        for m in sorted({M_GLOBAL, M_GLOBAL // tp}):
            x = torch.randn(m, k, device=dev, dtype=torch.bfloat16)
            W = lay.weight.t()
            cands = {
                "F.linear(vllm)": lambda: F.linear(x, lay.weight),
                "torch.mm(deepsymm)": lambda: torch.mm(x, W),
            }
            for name, f in cands.items():
                emit(dict(op=f"gemm_{op}", path=name, N=n, K=k, gemm_M=m,
                          layout="ab" if lay.layout_ab else "ba",
                          **summarize(time_path(f)), b2b=time_b2b(f)))

if args.gemm_only and args.dtype == "mxfp8":
    for op in args.ops.split(","):
        n, k = (QKV_TOTAL // tp, HIDDEN) if op == "ag" else (HIDDEN, ATTN_TOTAL // tp)
        lay = Layer(n, k)
        for m in sorted({M_GLOBAL, M_GLOBAL // tp}):
            x = torch.randn(m, k, device=dev, dtype=torch.bfloat16)
            xq, xs_rm = lay.quant(x)
            _, xs_bm = _quant_mxfp8_block_major(x)
            W = lay.weight.t()
            cands = {
                "fp8_gemm_rowmajor_scale": lambda: torch.ops._xpu_C.fp8_gemm(
                    xq, W, torch.bfloat16, xs_rm, lay.scale_kn, None),
                "fp8_gemm_blockmajor_scale": lambda: torch.ops._xpu_C.fp8_gemm(
                    xq, W, torch.bfloat16, xs_bm, lay.scale_kn, None),
                "aten_scaled_mm_v2": lambda: _scaled_mm(
                    xq, W, xs_rm, lay.scale_nk, None, None, torch.bfloat16, False,
                    ST.BlockWise1x32, ST.BlockWise1x32),
            }
            for name, f in cands.items():
                emit(dict(op=f"gemm_{op}", path=name, N=n, K=k, gemm_M=m,
                          layout="ab" if lay.layout_ab else "ba",
                          **summarize(time_path(f)), b2b=time_b2b(f)))

dist.barrier()
dist.destroy_process_group()

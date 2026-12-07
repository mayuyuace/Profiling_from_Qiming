"""Direction A: o_proj as all-to-all(fp8 input) + local GEMM vs GEMM + reduce-scatter.

Every rank holds the attention output for all M tokens and its K/G slice of
the o_proj input (MXFP8: fp8 data + e8m0 scale per 32 columns). The wanted
result is rank r's M/G rows of x @ W^T, summed over all K.

Paths (all start from the same quantized input, so no quantization is timed):
  vllm        fp8_gemm(M x K/G) -> XCCL reduce_scatter (bf16)
  rs_push     deep_symm.fused_scaled_matmul_v2_reduce_scatter (current best)
  a2a_slots   push each peer its rows (contiguous slot per source), local
              concat to [M/G, K], one fp8_gemm with the full weight
  a2a_strided push each peer its rows straight into the column block of the
              peer's [M/G, K] buffer (strided remote write), one fp8_gemm
Components:
  gemm_rs     fp8_gemm M x K/G (the GEMM inside rs paths)
  gemm_a2a    fp8_gemm M/G x K (the GEMM inside a2a paths)
  comm_slots / comm_strided   the a2a without the GEMM

--graph: time device-only via XPU graph replay (start barrier every call,
no double buffering). Otherwise eager: per-iteration (ranks aligned) and
back-to-back. Run graph and eager in separate processes: once a deep_symm
push call is captured its double buffering stays off.
"""

import argparse
import json
import os
import statistics

import torch
import torch.distributed as dist

p = argparse.ArgumentParser()
p.add_argument("--m", default="2048,4096")
p.add_argument("--hidden", type=int, default=2048)  # o_proj N
p.add_argument("--attn", type=int, default=4096)  # o_proj K (32 heads x 128)
p.add_argument("--paths", default="vllm,rs_push,a2a_slots,a2a_strided,gemm_rs,gemm_a2a,comm_slots,comm_strided")
p.add_argument("--warmup", type=int, default=20)
p.add_argument("--iters", type=int, default=50)
p.add_argument("--rounds", type=int, default=3)
p.add_argument("--graph", action="store_true")
p.add_argument("--graph-reps", type=int, default=10)
p.add_argument("--tag", default="a2a")
p.add_argument("--out", default=None)
args = p.parse_args()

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
rank, G = dist.get_rank(), dist.get_world_size()
group = dist.group.WORLD
gname = group.group_name

import vllm._custom_ops  # noqa: E402,F401  registers torch.ops._C / _xpu_C
from deep_symm import async_tp  # noqa: E402
from torch._C._distributed_c10d import _SymmetricMemory  # noqa: E402

ST = async_tp.ScalingType
fp8_gemm = torch.ops._xpu_C.fp8_gemm
# Newer DeepSymm uses fp8_gemm inside _scaled_mm only once registered (as vLLM does).
if hasattr(async_tp, "register_mxfp8_gemm"):
    async_tp.register_mxfp8_gemm(fp8_gemm)
N, K = args.hidden, args.attn
KL = K // G
E8 = torch.float8_e8m0fnu


def quant(x):
    """vllm _xpu_mxfp8_quantize_impl (row-major e8m0 scales)."""
    finfo = torch.finfo(torch.float8_e4m3fn)
    xq = torch.empty_like(x, dtype=torch.float8_e4m3fn)
    xs = torch.empty(x.shape[:-1] + (x.shape[-1] // 32,), device=x.device, dtype=E8)
    torch.ops._C.per_token_group_fp8_quant(x, xq, xs, 32, 1e-10, finfo.min, finfo.max, True, False, False)
    return xq, xs


# Weights: identical full o_proj on every rank, rank's K slice for the RS paths.
g = torch.Generator(device=dev).manual_seed(42)
w_full = torch.randn(N, K, device=dev, dtype=torch.bfloat16, generator=g).to(torch.float8_e4m3fn)
s_full = torch.randint(118, 124, (N, K // 32), device=dev, dtype=torch.uint8, generator=g)
cols, scols = slice(rank * KL, (rank + 1) * KL), slice(rank * KL // 32, (rank + 1) * KL // 32)
w_sh = w_full[:, cols].contiguous()
s_sh = s_full[:, scols].contiguous()
W_full_kn, W_sh_kn = w_full.t(), w_sh.t()  # [K, N] views of [N, K]
s_full_kn = s_full.t().contiguous().view(E8)  # oneDNN layout [K/32, N]
s_sh_kn = s_sh.t().contiguous().view(E8)
s_sh_nk = s_sh.view(E8)  # deep_symm layout [N, K/32]

_ws = {}


def workspace(nbytes):
    """Own symmetric buffer (2 halves) so deep_symm's workspace parity is untouched."""
    need = 2 * ((nbytes + 4095) // 4096 * 4096)
    t = _ws.get("t")
    if t is None or t.numel() < need:
        t = _SymmetricMemory.empty_strided_p2p((need,), [1], torch.uint8, dev, gname)
        _ws.update(t=t, h=_SymmetricMemory.rendezvous(t), parity=None, views={})
    return _ws["h"], t.numel() // 2 // 4096 * 4096


class A2A:
    """fp8 data [M, KL] + e8m0 scale [M, KL/32] -> [M/G, K] data + [M/G, K/32] scale on each rank."""

    def __init__(self, M, strided):
        self.m = M // G
        self.strided = strided
        m = self.m
        self.data_bytes = m * K
        self.scale_off = (self.data_bytes + 127) // 128 * 128
        self.nbytes = self.scale_off + m * K // 32
        ws, half = workspace(self.nbytes)
        self.ws, self.half = ws, half
        self.views = [self._views(base) for base in (0, half)]

    def _views(self, base):
        m = self.m
        dsts = []
        for s in range(G):
            d = (rank + s) % G
            if self.strided:
                data = self.ws.get_buffer(d, [m, K], torch.uint8, storage_offset=base)
                scale = self.ws.get_buffer(d, [m, K // 32], torch.uint8, storage_offset=base + self.scale_off)
                dsts.append((d, data[:, cols], scale[:, scols]))
            else:
                # slot per source rank: data [G, m, KL], scale [G, m, KL/32]
                data = self.ws.get_buffer(d, [G, m, KL], torch.uint8, storage_offset=base)
                scale = self.ws.get_buffer(d, [G, m, KL // 32], torch.uint8, storage_offset=base + self.scale_off)
                dsts.append((d, data[rank], scale[rank]))
        if self.strided:
            A = self.ws.get_buffer(rank, [m, K], torch.float8_e4m3fn, storage_offset=base)
            S = self.ws.get_buffer(rank, [m, K // 32], E8, storage_offset=base + self.scale_off)
            mine = None
        else:
            A = self.ws.get_buffer(rank, [G, m, KL], torch.uint8, storage_offset=base)
            S = self.ws.get_buffer(rank, [G, m, KL // 32], torch.uint8, storage_offset=base + self.scale_off)
            mine = None
        return dsts, A, S, mine

    def __call__(self, xq, xs):
        if args.graph:
            idx, start = 0, True
        else:
            # same double buffering argument as deep_symm's push ring
            prev = _ws["parity"]
            idx = 0 if prev is None else 1 - prev
            _ws["parity"] = idx
            start = prev is None
        if start:
            self.ws.barrier(channel=0)
        dsts, A, S, _ = self.views[idx]
        m = self.m
        xq8, xs8 = xq.view(torch.uint8), xs.view(torch.uint8)
        for d, ddata, dscale in dsts:
            if not self.strided and d == rank:
                continue  # local piece is read straight from the input below
            ddata.copy_(xq8[d * m : (d + 1) * m])
            dscale.copy_(xs8[d * m : (d + 1) * m])
        self.ws.barrier(channel=0)
        if self.strided:
            return A, S
        r = slice(rank * m, (rank + 1) * m)
        A_parts = [xq8[r] if j == rank else A[j] for j in range(G)]
        S_parts = [xs8[r] if j == rank else S[j] for j in range(G)]
        return torch.cat(A_parts, 1).view(torch.float8_e4m3fn), torch.cat(S_parts, 1).view(E8)


def run_case(M):
    m = M // G
    torch.manual_seed(1234 + rank)
    x = torch.randn(M, KL, device=dev, dtype=torch.bfloat16)
    xq, xs = quant(x)
    a2a = {"slots": A2A(M, strided=False), "strided": A2A(M, strided=True)}
    rs_out = torch.empty(m, N, device=dev, dtype=torch.bfloat16)

    def vllm():
        y = fp8_gemm(xq, W_sh_kn, torch.bfloat16, xs, s_sh_kn, None)
        dist.reduce_scatter_tensor(rs_out, y, group=group)
        return rs_out

    def rs_push():
        return async_tp.fused_scaled_matmul_v2_reduce_scatter(
            xq, W_sh_kn, xs, s_sh_nk, ST.BlockWise1x32, ST.BlockWise1x32,
            "sum", 0, 0, gname, [M, N], None, None, torch.bfloat16, False,
        )

    def a2a_path(kind):
        def f():
            A, S = a2a[kind](xq, xs)
            return fp8_gemm(A, W_full_kn, torch.bfloat16, S, s_full_kn, None)
        return f

    xa = torch.randn(m, K, device=dev, dtype=torch.bfloat16)
    xaq, xas = quant(xa)
    paths = {
        "vllm": vllm,
        "rs_push": rs_push,
        "a2a_slots": a2a_path("slots"),
        "a2a_strided": a2a_path("strided"),
        "gemm_rs": lambda: fp8_gemm(xq, W_sh_kn, torch.bfloat16, xs, s_sh_kn, None),
        "gemm_a2a": lambda: fp8_gemm(xaq, W_full_kn, torch.bfloat16, xas, s_full_kn, None),
        "comm_slots": lambda: a2a["slots"](xq, xs),
        "comm_strided": lambda: a2a["strided"](xq, xs),
    }
    paths = {k: paths[k] for k in args.paths.split(",")}
    if args.graph:
        paths.pop("vllm", None)  # XCCL is not captured here

    # correctness vs XCCL reference (exact same quantized input)
    errs = {}
    if not args.graph:
        ref = vllm().clone()
        for k in ("rs_push", "a2a_slots", "a2a_strided"):
            if k in paths:
                out = paths[k]()
                torch.xpu.synchronize()
                errs[k] = ((out.float() - ref.float()).norm() / ref.float().norm()).item()
        # a2a must be bitwise identical between the two layouts
        if "a2a_slots" in paths and "a2a_strided" in paths:
            errs["slots_vs_strided_maxdiff"] = (paths["a2a_slots"]().float() - paths["a2a_strided"]().float()).abs().max().item()
        e = torch.tensor([v for v in errs.values()], device=dev, dtype=torch.float64)
        if e.numel():
            dist.all_reduce(e, op=dist.ReduceOp.MAX)
            errs = dict(zip(errs, e.tolist()))
    return paths, errs


def time_path(fn):
    for _ in range(args.warmup):
        fn()
    torch.xpu.synchronize()
    dist.barrier()
    ts = []
    for _ in range(args.iters):
        torch.xpu.synchronize()
        dist.barrier()
        torch.xpu.synchronize()
        s, e = torch.xpu.Event(enable_timing=True), torch.xpu.Event(enable_timing=True)
        s.record()
        fn()
        e.record()
        e.synchronize()
        ts.append(s.elapsed_time(e) * 1000)
    t = torch.tensor(ts, device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX)
    return statistics.median(t.tolist())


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
    t = torch.tensor([s.elapsed_time(e) * 1000 / args.iters], device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX)
    return t.item()


def time_graph(fn):
    for _ in range(3):
        fn()
    torch.xpu.synchronize()
    dist.barrier()
    graph = torch.xpu.XPUGraph()
    with torch.xpu.graph(graph):
        for _ in range(args.graph_reps):
            fn()
    torch.xpu.synchronize()
    dist.barrier()
    for _ in range(3):
        graph.replay()
    torch.xpu.synchronize()
    ts = []
    for _ in range(args.iters // 2):
        torch.xpu.synchronize()
        dist.barrier()
        s, e = torch.xpu.Event(enable_timing=True), torch.xpu.Event(enable_timing=True)
        s.record()
        graph.replay()
        e.record()
        e.synchronize()
        ts.append(s.elapsed_time(e) * 1000 / args.graph_reps)
    t = torch.tensor(ts, device=dev, dtype=torch.float64)
    dist.all_reduce(t, op=dist.ReduceOp.MAX)
    return statistics.median(t.tolist())


def emit(rec):
    rec.update(tag=args.tag, tp=G, N=N, K=K, mode="graph" if args.graph else "eager")
    if rank == 0:
        print(json.dumps(rec), flush=True)
        if args.out:
            with open(args.out, "a") as f:
                f.write(json.dumps(rec) + "\n")


for M in [int(v) for v in args.m.split(",")]:
    paths, errs = run_case(M)
    if errs:
        emit(dict(M=M, check=errs))
    res = {k: [] for k in paths}
    for _ in range(args.rounds):
        for k, f in paths.items():
            if args.graph:
                res[k].append(dict(device=time_graph(f)))
            else:
                res[k].append(dict(per_iter=time_path(f), b2b=time_b2b(f)))
    for k, rs in res.items():
        emit(dict(M=M, path=k, **{f: statistics.median(r[f] for r in rs) for f in rs[0]}))

dist.barrier()
dist.destroy_process_group()

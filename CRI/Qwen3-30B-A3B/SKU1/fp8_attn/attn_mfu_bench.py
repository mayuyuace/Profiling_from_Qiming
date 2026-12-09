#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Qwen3-30B-A3B fp8 attention at m=4096 on CRI SKU1: replay + TFLOPS/BW/MFU/MBU.

Self-contained: needs only torch-xpu + vllm + vllm_xpu_kernels (no model, no
other repo); the workload comes from data/.

At m=4096 the served model (XPU_ATTN backend, mxfp8 weights, fp8 query + fp8
KV cache, TP=1) runs mixed chunked-prefill steps: ~2 prefill rows (~4000 new
tokens) plus 1-126 decode rows. XPU_ATTN splits such a step into two FMHA
launches per layer, which this script times separately:

  fmha_decode   XeFMHAFwdSplitKVKernel<DecodeProblemShape> (+ ReduceSplitK)
                decode rows (1 scheduled token)          -> memory bound
  fmha_prefill  XeFMHAFwdKernel<FMHAProblemShape>
                prefill rows (>1 scheduled token, causal) -> compute bound

Per layer, exactly like the backend (vllm/v1/attention/backends/xpu_attn.py):
  reshape_and_cache_flash -> scaled_fp8_quant(q) -> decode-only call -> prefill-only call
with the real per-step (context_len, num_scheduled_tokens) of the profiled run
(data/steps_kernels.csv), vLLM's block ids (allocator replayed over the run),
the LBNHC KV layout and a rotating set of KV caches (cold reads like 48 layers).

Metrics per kernel:
  FLOPs = 4 * head_dim * q_heads * attended (q, k) pairs       (QK^T + PV)
          prefill row (ctx c, n new): n*c + n*(n+1)/2   decode row: c + 1
  bytes = KV read of the attended tokens (fp8) + Q read (fp8) + O write (bf16)
  MFU = TFLOPS / peak, MBU = GB/s / peak.  Peaks: LMProj CRI_160G (SKU1, 0x674c)
  = fp8 1310 TFLOPS @ 2500 MHz, 1536 GB/s.

The card must be idle (see gemm_probe.py): other processes inflate every
kernel and make the decode time jump between steps.

  python attn_mfu_bench.py --device 3 --per-step --csv-out results/m4096_mfu.csv
"""

from __future__ import annotations

import argparse
import csv
import math
import random
import statistics
import time
from collections import defaultdict, deque
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent

# Qwen3-30B-A3B attention geometry (global, before TP).
NUM_HEADS = 32
NUM_KV_HEADS = 4
HEAD_DIM = 128
BLOCK_SIZE = 64
NUM_LAYERS = 48

COMPONENTS = ("kv_write", "q_fp8_quant", "fmha_decode", "reduce_splitk", "fmha_prefill", "other")


def classify(kernel: str) -> str:
    if "qk_norm_rope" in kernel:
        return "qk_norm_rope"
    if "reshape_and_cache" in kernel:
        return "kv_write"
    if "scaled_fp8_quant" in kernel:
        return "q_fp8_quant"
    if "ReduceSplitK" in kernel:
        return "reduce_splitk"
    if "DecodeProblemShape" in kernel:
        return "fmha_decode"
    if "fmha" in kernel.lower():
        return "fmha_prefill"
    return "other"


# ----------------------------------------------------------------- workload --

def _step_requests(r: dict) -> list[tuple[int, int, str]]:
    """[(context_len, num_scheduled_tokens, request_id), ...] of one steps csv row."""
    ids = (r.get("request_ids") or "").split(";")
    ctxs, lens = r["context_lens"].split(";"), r["num_scheduled_tokens"].split(";")
    out = []
    for i, (c, n) in enumerate(zip(ctxs, lens)):
        if c.strip() and n.strip():
            out.append((int(c), int(n), ids[i].strip() if i < len(ids) else f"#{i}"))
    return out


def load_steps(path, m: int, num_steps: int):
    """(step_id, requests) of every step with this m, decode rows first (vLLM's
    V2 runner order: decodes, then by scheduled tokens). Dummy runs are skipped."""
    with open(path, newline="") as f:
        rows = sorted((r for r in csv.DictReader(f) if int(r["m"]) == m), key=lambda r: int(r["step"]))
    steps = []
    for r in rows:
        reqs = _step_requests(r)
        if reqs:
            steps.append((int(r["step"]), sorted(reqs, key=lambda x: (x[1] != 1, x[1]))))
        if num_steps and len(steps) == num_steps:
            break
    if not steps:
        raise SystemExit(f"no step with m={m} in {path}")
    return steps


def replay_block_tables(path, want_steps: set[int]) -> dict[int, dict[str, list[int]]]:
    """vLLM's block ids per request, by replaying its allocator over every step.

    Free queue ordered by block id (block 0 = null block); each step a request is
    topped up to ceil((ctx + scheduled) / block) blocks from the queue head; a
    finished request (after its last step) frees its blocks tail-first to the
    queue front (LIFO reuse, no prefix caching)."""
    with open(path, newline="") as f:
        rows = sorted(csv.DictReader(f), key=lambda r: int(r["step"]))
    steps = [(int(r["step"]), _step_requests(r)) for r in rows]
    steps = [(sid, reqs) for sid, reqs in steps if reqs]
    last_seen = {rid: sid for sid, reqs in steps for _, _, rid in reqs}
    freed: deque[int] = deque()
    next_fresh = 1
    owned: dict[str, list[int]] = {}
    out = {}
    for sid, reqs in steps:
        for ctx, n, rid in reqs:
            blocks = owned.setdefault(rid, [])
            while len(blocks) < math.ceil((ctx + n) / BLOCK_SIZE):
                if freed:
                    blocks.append(freed.popleft())
                else:
                    blocks.append(next_fresh)
                    next_fresh += 1
        if sid in want_steps:
            out[sid] = {rid: list(owned[rid]) for _, _, rid in reqs}
        for _, _, rid in reqs:
            if last_seen[rid] == sid:
                for b in owned.pop(rid):
                    freed.appendleft(b)
    return out


class StepInputs:
    """All tensors of one step's attention on one rank (fp8 query + fp8 KV)."""

    def __init__(self, reqs, heads, kv_heads, gen, dev, min_kv_bytes, tables=None,
                 pool_blocks=0, max_model_len=8192):
        bf16 = torch.bfloat16
        self.heads, self.kv_heads = heads, kv_heads
        q_lens = [n for _, n in reqs]
        seq_lens = [c + n for c, n in reqs]
        self.num_tokens = sum(q_lens)
        self.num_decodes = sum(1 for n in q_lens if n == 1)

        blocks_per_req = [math.ceil(s / BLOCK_SIZE) for s in seq_lens]
        if tables is not None:
            perm = [b for t, nb in zip(tables, blocks_per_req) for b in t[:nb]]
            num_blocks = max(pool_blocks, max(perm) + 1)
        else:
            num_blocks = max(pool_blocks, sum(blocks_per_req) + 1)
            perm = list(range(1, sum(blocks_per_req) + 1))
        # The V2 runner hands the kernel rows of its persistent block table
        # [max_num_reqs, cdiv(max_model_len, block)], zero padded.
        max_blocks = max(max(blocks_per_req), math.ceil(max_model_len / BLOCK_SIZE))
        table, slots, it = [], [], iter(perm)
        for (ctx, n), nb in zip(reqs, blocks_per_req):
            row = [next(it) for _ in range(nb)]
            for pos in range(ctx, ctx + n):
                slots.append(row[pos // BLOCK_SIZE] * BLOCK_SIZE + pos % BLOCK_SIZE)
            table.append(row + [0] * (max_blocks - nb))

        # LBNHC (server log "Using LBNHC KV cache layout"): physically
        # [blocks, block, kv_heads, 2*head], logically [blocks, kv_heads, block, 2*head].
        # Rotate through copies totalling >= min_kv_bytes so every call reads cold KV.
        phys = (num_blocks, BLOCK_SIZE, kv_heads, 2 * HEAD_DIM)
        copies = max(1, math.ceil(min_kv_bytes / math.prod(phys)))
        self.kv_caches = []
        for _ in range(copies):
            kv = torch.randn(phys, dtype=bf16, device=dev, generator=gen)
            self.kv_caches.append(kv.to(torch.float8_e4m3fn).view(torch.uint8).permute(0, 2, 1, 3))
        self.layer = 0

        # q/k/v as views of one fused qkv projection output, like the model.
        qkv = torch.randn(self.num_tokens, (heads + 2 * kv_heads) * HEAD_DIM, dtype=bf16,
                          device=dev, generator=gen)
        q_size, kv_size = heads * HEAD_DIM, kv_heads * HEAD_DIM
        self.qkv = qkv
        self.q2d = qkv[:, :q_size]
        self.key = qkv[:, q_size: q_size + kv_size].view(-1, kv_heads, HEAD_DIM)
        self.value = qkv[:, q_size + kv_size:].view(-1, kv_heads, HEAD_DIM)
        self.out = torch.empty(self.num_tokens, heads, HEAD_DIM, dtype=bf16, device=dev)

        i32 = dict(dtype=torch.int32, device=dev)
        self.slot_mapping = torch.tensor(slots, dtype=torch.int64, device=dev)
        self.block_table = torch.tensor(table, **i32)
        self.seq_lens = torch.tensor(seq_lens, **i32)
        self.max_seq_len = max(seq_lens)
        nd = self.num_decodes
        self.decode = self.prefill = None
        if nd:
            self.decode = dict(cu_q=torch.arange(nd + 1, **i32), max_q=1,
                               seq_lens=self.seq_lens[:nd], block_table=self.block_table[:nd], n=nd)
        if nd < len(reqs):
            cu = [0]
            for x in q_lens[nd:]:
                cu.append(cu[-1] + x)
            self.prefill = dict(cu_q=torch.tensor(cu, **i32), max_q=max(q_lens[nd:]),
                                seq_lens=self.seq_lens[nd:], block_table=self.block_table[nd:],
                                n=len(reqs) - nd)
        self.scale = torch.ones(1, dtype=torch.float32, device=dev)
        # for --chain: fused_qk_norm_rope operands
        self.norm_w = torch.ones(HEAD_DIM, dtype=bf16, device=dev)
        self.cos_sin = torch.randn((max_model_len, HEAD_DIM), dtype=bf16, device=dev, generator=gen)
        self.positions = torch.tensor([p for c, n in reqs for p in range(c, c + n)],
                                      dtype=torch.int64, device=dev)


def run_layer(s: StepInputs, ops, xpu_ops, canon, fp8_dtype, order="decode-first", chain=False):
    """One decoder layer's attention, XPU_ATTN backend order.

    chain=False: kv_write -> q quant -> FMHA (the original bench order).
    chain=True:  fused_qk_norm_rope (in place on qkv, like the model) -> q quant
                 -> kv_write -> FMHA, i.e. Attention.forward's order, so the FMHA
                 kernels start from the model's L2 state.
    order: which FMHA call runs first (the backend runs decode-first)."""
    kv_cache = s.kv_caches[s.layer % len(s.kv_caches)]
    s.layer += 1
    key_cache, value_cache = kv_cache.transpose(1, 2).split(HEAD_DIM, dim=-1)
    if chain:
        ops.fused_qk_norm_rope(s.qkv, s.heads, s.kv_heads, s.kv_heads, HEAD_DIM, 1e-6,
                               s.norm_w, s.norm_w, s.cos_sin, True, s.positions)
        q2d, _ = ops.scaled_fp8_quant(s.q2d, s.scale, group_shape=(-1, -1))
        ops.reshape_and_cache_flash(s.key, s.value, key_cache, value_cache, s.slot_mapping,
                                    "fp8", s.scale, s.scale)
    else:
        ops.reshape_and_cache_flash(s.key, s.value, key_cache, value_cache, s.slot_mapping,
                                    "fp8", s.scale, s.scale)
        q2d, _ = ops.scaled_fp8_quant(s.q2d, s.scale, group_shape=(-1, -1))
    query = q2d.view(-1, s.heads, HEAD_DIM)
    key_cache = canon(key_cache.view(fp8_dtype))
    value_cache = canon(value_cache.view(fp8_dtype))
    nd = s.num_decodes
    calls = ((s.decode, slice(0, nd)), (s.prefill, slice(nd, None)))
    if order == "prefill-first":
        calls = calls[::-1]
    for part, sl in calls:
        if part is None:
            continue
        shape = (part["n"], s.kv_heads)
        xpu_ops.flash_attn_varlen_func(
            q=query[sl], k=key_cache, v=value_cache, out=s.out[sl],
            cu_seqlens_q=part["cu_q"], max_seqlen_q=part["max_q"],
            seqused_k=part["seq_lens"], max_seqlen_k=s.max_seq_len,
            softmax_scale=HEAD_DIM ** -0.5, causal=True, window_size=[-1, -1],
            block_table=part["block_table"], softcap=0.0, fa_version=2,
            q_descale=s.scale.expand(shape), k_descale=s.scale.expand(shape),
            v_descale=s.scale.expand(shape), s_aux=None, is_mix_batch=False,
        )


def profile_step(fn, warmup, iters) -> dict[str, float]:
    """Device time per call, grouped by kernel class (us)."""
    for _ in range(warmup):
        fn()
    torch.xpu.synchronize()
    with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
        for _ in range(iters):
            fn()
        torch.xpu.synchronize()
    per = defaultdict(float)
    for ev in prof.key_averages():
        us = getattr(ev, "self_device_time_total", None) or getattr(ev, "self_xpu_time_total", 0.0)
        if us:
            per[classify(ev.key)] += us / iters
    return per


# ------------------------------------------------------------------ metrics --

def kernel_work(reqs, heads, kv_heads):
    """FLOPs / bytes of the decode rows and the prefill rows (fp8 Q/KV, bf16 O)."""
    kv_tok = kv_heads * 2 * HEAD_DIM  # 1 byte each
    out = {}
    for name, rows in (("decode", [(c, n) for c, n in reqs if n == 1]),
                       ("prefill", [(c, n) for c, n in reqs if n > 1])):
        pairs = sum(n * c + n * (n + 1) // 2 for c, n in rows)
        q_tokens = sum(n for _, n in rows)
        kv_tokens = sum(c + n for c, n in rows)
        out[name] = dict(rows=len(rows), q_tokens=q_tokens, kv_tokens=kv_tokens,
                         flops=4 * HEAD_DIM * heads * pairs,
                         bytes=kv_tokens * kv_tok + q_tokens * heads * HEAD_DIM * (1 + 2))
    return out


def metrics(flops, nbytes, us, peak_tflops, peak_gbs):
    if us <= 0:
        return None
    tf, bw = flops / us / 1e6, nbytes / us / 1e3
    return dict(us=us, tflops=tf, gbs=bw, mfu=tf / peak_tflops, mbu=bw / peak_gbs)


def fmt(m):
    if m is None:
        return f"{'-':>8} {'-':>7} {'-':>7} {'-':>6} {'-':>6}"
    return (f"{m['us']:8.1f} {m['tflops']:7.1f} {m['gbs']:7.0f} "
            f"{100 * m['mfu']:5.1f}% {100 * m['mbu']:5.1f}%")


def load_model_times(path) -> dict[int, dict[str, float]]:
    if not path or not Path(path).exists():
        return {}
    with open(path, newline="") as f:
        return {int(r["step"]): {k: float(v) for k, v in r.items() if k not in ("step", "layers")}
                for r in csv.DictReader(f)}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--m", type=int, default=4096, help="tokens per step to replay")
    p.add_argument("--tp", type=int, default=1)
    p.add_argument("--steps-csv", default=str(HERE / "data/steps_kernels.csv"))
    p.add_argument("--model-csv", default=str(HERE / "data/model_attn_per_step.csv"),
                   help="in-model per-step kernel times (extract_model_attn.py)")
    p.add_argument("--num-steps", type=int, default=0, help="first N steps (0 = all)")
    p.add_argument("--peak-tflops", type=float, default=1310.0, help="fp8 XMX peak (SKU1)")
    p.add_argument("--peak-gbs", type=float, default=1536.0, help="memory BW peak (SKU1)")
    p.add_argument("--warmup", type=int, default=3)
    p.add_argument("--iters", type=int, default=10)
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--per-step", action="store_true")
    p.add_argument("--csv-out", default=None)
    p.add_argument("--max-model-len", type=int, default=8192)
    p.add_argument("--order", choices=("decode-first", "prefill-first"), default="decode-first",
                   help="which FMHA call runs first (XPU_ATTN backend: decode-first)")
    p.add_argument("--chain", action="store_true",
                   help="run fused_qk_norm_rope before every layer and use Attention.forward's "
                   "order (q quant -> kv_write -> FMHA), so the kernels see the model's L2 state")
    p.add_argument("--min-kv-gib", type=float, default=2.0)
    args = p.parse_args()

    from vllm import _custom_ops as ops
    from vllm._xpu_ops import xpu_ops
    from vllm.platforms import current_platform
    from vllm.utils.torch_utils import canonicalize_singleton_dim_strides as canon

    heads, kv_heads = NUM_HEADS // args.tp, max(1, NUM_KV_HEADS // args.tp)
    steps = load_steps(args.steps_csv, args.m, args.num_steps)
    tables = replay_block_tables(args.steps_csv, {sid for sid, _ in steps})
    model = load_model_times(args.model_csv)

    torch.xpu.set_device(args.device)
    dev = torch.device("xpu", args.device)
    gen = torch.Generator(device=dev).manual_seed(0)
    print(f"device={args.device} ({torch.xpu.get_device_name(args.device)}) tp={args.tp} "
          f"heads={heads} kv_heads={kv_heads} m={args.m} steps={len(steps)} "
          f"peak={args.peak_tflops:.0f} TFLOPS fp8 / {args.peak_gbs:.0f} GB/s "
          f"order={args.order} chain={args.chain}")
    hdr = f"{'us':>8} {'TFLOPS':>7} {'GB/s':>7} {'MFU':>6} {'MBU':>6}"
    if args.per_step:
        print(f"\n{'step':>5} {'nD':>4} {'nP':>3} {'P_tok':>5} | decode(+splitK) {hdr} {'model':>7}"
              f" | prefill {hdr} {'model':>7}")

    rows = []
    t0 = time.time()
    for sid, rreqs in steps:
        reqs = [(c, n) for c, n, _ in rreqs]
        s = StepInputs(reqs, heads, kv_heads, gen, dev, args.min_kv_gib * 2**30,
                       [tables[sid][rid] for *_, rid in rreqs], 0, args.max_model_len)
        per = profile_step(lambda: run_layer(s, ops, xpu_ops, canon, current_platform.fp8_dtype(),
                                             args.order, args.chain),
                           args.warmup, args.iters)
        w = kernel_work(reqs, heads, kv_heads)
        t_dec = per.get("fmha_decode", 0.0) + per.get("reduce_splitk", 0.0)
        t_pre = per.get("fmha_prefill", 0.0)
        r = dict(step=sid, w=w, per=dict(per), t_dec=t_dec, t_pre=t_pre,
                 md=metrics(w["decode"]["flops"], w["decode"]["bytes"], t_dec, args.peak_tflops, args.peak_gbs),
                 mp=metrics(w["prefill"]["flops"], w["prefill"]["bytes"], t_pre, args.peak_tflops, args.peak_gbs),
                 model=model.get(sid))
        rows.append(r)
        if args.per_step:
            mo = r["model"] or {}
            m_dec = mo.get("fmha_decode", 0) + mo.get("reduce_splitk", 0) if mo else float("nan")
            m_pre = mo.get("fmha_prefill", float("nan"))
            print(f"{sid:5d} {w['decode']['rows']:4d} {w['prefill']['rows']:3d} "
                  f"{w['prefill']['q_tokens']:5d} | {'':15} {fmt(r['md'])} {m_dec:7.1f} | "
                  f"{'':7} {fmt(r['mp'])} {m_pre:7.1f}", flush=True)
        del s
        torch.xpu.empty_cache()

    def agg(kind, key):
        rs = [r for r in rows if r[key] > 0]
        n = len(rs)
        t = sum(r[key] for r in rs) / n
        fl = sum(r["w"][kind]["flops"] for r in rs) / n
        by = sum(r["w"][kind]["bytes"] for r in rs) / n
        return metrics(fl, by, t, args.peak_tflops, args.peak_gbs) | {"flops": fl, "bytes": by}, n

    print(f"\nsummary: {len(rows)} steps, us per layer (mean), TFLOPS/BW = mean FLOPs or bytes / mean time"
          f"  [{time.time() - t0:.0f}s]")
    print(f"{'kernel':22} {'steps':>5} {'GFLOP':>8} {'MB':>8} {hdr}")
    for name, kind, key in (("fmha_decode(+splitK)", "decode", "t_dec"), ("fmha_prefill", "prefill", "t_pre")):
        m, n = agg(kind, key)
        print(f"{name:22} {n:5d} {m['flops'] / 1e9:8.2f} {m['bytes'] / 1e6:8.1f} {fmt(m)}")
    print("other kernels (us/layer): " + ", ".join(
        f"{c}={statistics.fmean(r['per'].get(c, 0.0) for r in rows):.1f}"
        for c in ("qk_norm_rope", "kv_write", "q_fp8_quant", "reduce_splitk")))

    buckets = defaultdict(list)
    for r in rows:
        if r["md"]:
            buckets[min(r["w"]["decode"]["rows"] // 32, 3)].append(r["md"])
    print("\ndecode kernel by number of decode rows:")
    for b in sorted(buckets):
        ms = buckets[b]
        hi = f"{(b + 1) * 32 - 1:<3d}" if b < 3 else "+  "
        print(f"  nD {b * 32:3d}-{hi} steps={len(ms):3d}  GB/s={statistics.fmean(x['gbs'] for x in ms):6.0f}"
              f"  MBU={100 * statistics.fmean(x['mbu'] for x in ms):5.1f}%")

    both = [r for r in rows if r["model"]]
    if both:
        print(f"\nvs in-model ({len(both)} identical steps, us/layer mean):")
        for name, key, comps in (("fmha_decode(+splitK)", "t_dec", ("fmha_decode", "reduce_splitk")),
                                 ("fmha_prefill", "t_pre", ("fmha_prefill",)),
                                 ("kv_write", None, ("kv_write",)),
                                 ("q_fp8_quant", None, ("q_fp8_quant",))):
            b = statistics.fmean((r[key] if key else r["per"].get(comps[0], 0.0)) for r in both)
            mo = statistics.fmean(sum(r["model"][c] for c in comps) for r in both)
            print(f"  {name:22} bench={b:8.1f} model={mo:8.1f} bench/model={100 * b / mo:6.1f}%")

    if args.csv_out:
        Path(args.csv_out).parent.mkdir(parents=True, exist_ok=True)
        with open(args.csv_out, "w", newline="") as f:
            wr = csv.writer(f)
            wr.writerow(["step", "kernel", "rows", "q_tokens", "kv_tokens", "flops", "bytes",
                         "bench_us", "model_us", "tflops", "gb_s", "mfu", "mbu"])
            for r in rows:
                for kind, mk, comps in (("decode", "md", ("fmha_decode", "reduce_splitk")),
                                        ("prefill", "mp", ("fmha_prefill",))):
                    m, w = r[mk], r["w"][kind]
                    if m:
                        mus = f"{sum(r['model'][c] for c in comps):.3f}" if r["model"] else ""
                        wr.writerow([r["step"], kind, w["rows"], w["q_tokens"], w["kv_tokens"],
                                     w["flops"], w["bytes"], f"{m['us']:.3f}", mus, f"{m['tflops']:.2f}",
                                     f"{m['gbs']:.1f}", f"{m['mfu']:.4f}", f"{m['mbu']:.4f}"])
        print(f"\nper-step csv -> {args.csv_out}")


if __name__ == "__main__":
    main()

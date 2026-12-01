#!/usr/bin/env python3
"""Benchmark BF16 TP collectives and compare with LMProj communication projection.

Shapes follow Qwen3-30B-A3B in vLLM:
  * all_reduce  [M, 2048]: per-layer attention / MoE output, M = step tokens
    (decode batch, or 4096 for a full chunked-prefill step).
  * all_gather  [M, vocab/tp] -> [M, vocab]: lm_head logits, M = requests
    sampled in the step (decode batch; a few to ~70 in mixed steps). It never
    sees M = 4096, so that size is not measured.

Run inside the qiming container, for example:
  mpirun --allow-run-as-root -n 2 python bench_collective_projection.py
  mpirun --allow-run-as-root -n 4 python bench_collective_projection.py
"""

import argparse
import csv
import json
import os
import sys
import time
from pathlib import Path

import torch
import torch.distributed as dist

HIDDEN = 2048
VOCAB = 151936
SCRIPT_DIR = Path(__file__).resolve().parent

# Decode batch sizes used by kernel_bench (bf16: 52/62/68, mxfp8: 72/74/72).
DEFAULT_AR_M = "52,62,68,72,74,4096"
DEFAULT_AG_M = "4,16,32,52,62,68,72,74"


def env_int(*names, default=0):
    for name in names:
        if name in os.environ:
            return int(os.environ[name])
    return default


def init_dist(backend):
    rank = env_int("RANK", "OMPI_COMM_WORLD_RANK", "PMI_RANK")
    world = env_int("WORLD_SIZE", "OMPI_COMM_WORLD_SIZE", "PMI_SIZE", default=1)
    local_rank = env_int("LOCAL_RANK", "OMPI_COMM_WORLD_LOCAL_RANK", "MPI_LOCALRANKID", default=rank)
    os.environ.setdefault("MASTER_ADDR", "127.0.0.1")
    os.environ.setdefault("MASTER_PORT", "29511")
    os.environ.setdefault("CCL_LOCAL_RANK", str(local_rank))
    os.environ.setdefault("CCL_LOCAL_SIZE", str(world))
    os.environ.setdefault("CCL_LOG_LEVEL", "error")
    os.environ["RANK"] = str(rank)
    os.environ["WORLD_SIZE"] = str(world)

    if rank != 0:
        devnull = os.open(os.devnull, os.O_WRONLY)
        os.dup2(devnull, 1)
        os.close(devnull)

    torch.xpu.set_device(local_rank)
    dist.init_process_group(backend=backend, rank=rank, world_size=world,
                            device_id=torch.device("xpu", local_rank))
    return rank, world


def profile_device(fn, iters):
    devnull = os.open(os.devnull, os.O_WRONLY)
    saved_out, saved_err = os.dup(1), os.dup(2)
    os.dup2(devnull, 1)
    os.dup2(devnull, 2)
    try:
        with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as prof:
            for _ in range(iters):
                fn()
            torch.xpu.synchronize()
    finally:
        os.dup2(saved_out, 1)
        os.dup2(saved_err, 2)
        os.close(saved_out)
        os.close(saved_err)
        os.close(devnull)

    total_us = 0.0
    for event in prof.key_averages():
        device_us = getattr(event, "self_device_time_total", None)
        if device_us is None:
            device_us = getattr(event, "self_xpu_time_total", 0.0)
        if device_us:
            total_us += device_us
    return total_us / iters


def time_e2e(fn, iters):
    dist.barrier()
    torch.xpu.synchronize()
    start = time.perf_counter()
    for _ in range(iters):
        fn()
    torch.xpu.synchronize()
    return (time.perf_counter() - start) * 1e6 / iters


def bench(fn, warmup, iters):
    for _ in range(warmup):
        fn()
    torch.xpu.synchronize()
    e2e_us = time_e2e(fn, iters)
    dev_us = profile_device(fn, iters)

    stats = torch.tensor([dev_us, e2e_us], dtype=torch.float64, device="xpu")
    gathered = torch.empty((dist.get_world_size(), 2), dtype=torch.float64,
                           device="xpu")
    dist.all_gather_into_tensor(gathered, stats)
    gathered = gathered.cpu()
    return {
        "dev_min_us": float(gathered[:, 0].min()),
        "dev_max_us": float(gathered[:, 0].max()),
        "e2e_max_us": float(gathered[:, 1].max()),
    }


def lmproj_estimates(tp, lmproj_root, ar_ms, ag_ms):
    root = str(lmproj_root)
    if root not in sys.path:
        sys.path.insert(0, root)
    from lmproj.hardware.presets import get_preset
    from lmproj.projection.comm import allgather_latency_s, allreduce_latency_s

    hw = get_preset("cri4")
    estimates = {"all_reduce": {}, "all_gather": {}}
    for m in ar_ms:
        estimates["all_reduce"][m] = allreduce_latency_s(m * HIDDEN * 2, tp, hw) * 1e6
    for m in ag_ms:
        ag_local_bytes = m * (VOCAB // tp) * 2
        estimates["all_gather"][m] = allgather_latency_s(ag_local_bytes, tp, hw) * 1e6
    return estimates, hw.name


def pct(measured, projected):
    if projected <= 0:
        return 0.0
    return 100.0 * measured / projected


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--lmproj-root", default="/mnt/disk1/qiming/LMProj")
    parser.add_argument("--output-dir", default=str(SCRIPT_DIR))
    parser.add_argument("--ar-m", default=DEFAULT_AR_M,
                        help="comma-separated M (tokens) for all_reduce [M, 2048]")
    parser.add_argument("--ag-m", default=DEFAULT_AG_M,
                        help="comma-separated M (sampled rows) for lm_head all_gather")
    parser.add_argument("--backend", default="xccl")
    parser.add_argument("--iters", type=int, default=20)
    parser.add_argument("--warmup", type=int, default=10)
    parser.add_argument("--deepsymm", action="store_true")
    args = parser.parse_args()

    if args.backend == "ccl":
        import oneccl_bindings_for_pytorch  # noqa: F401

    ar_ms = [int(x) for x in args.ar_m.split(",") if x]
    ag_ms = [int(x) for x in args.ag_m.split(",") if x]
    rank, world = init_dist(args.backend)
    dtype = torch.bfloat16
    elem_bytes = 2

    lmproj_rows = {}
    hw_name = "LMProj unavailable"
    if rank == 0:
        lmproj_rows, hw_name = lmproj_estimates(world, args.lmproj_root, ar_ms, ag_ms)

    payload = [lmproj_rows, hw_name]
    dist.broadcast_object_list(payload, src=0)
    lmproj_rows, hw_name = payload

    # Which all_reduce implementation was used; the clone fallback adds a
    # device copy that is included in the measured time.
    if args.deepsymm:
        ar_path = "deep_symm.all_reduce_out_of_place"
    elif hasattr(dist, "all_reduce_out"):
        ar_path = "dist.all_reduce_out"
    else:
        ar_path = "clone + dist.all_reduce"

    def all_reduce_out(x):
        if args.deepsymm:
            from deep_symm.collectives import all_reduce_out_of_place
            out = torch.empty_like(x)
            all_reduce_out_of_place(x, out)
            return out
        if hasattr(dist, "all_reduce_out"):
            out = torch.empty_like(x)
            dist.all_reduce_out(out, x)
            return out
        out = x.clone()
        dist.all_reduce(out)
        return out

    def all_gather(x):
        out = torch.empty((world,) + x.shape, dtype=x.dtype, device=x.device)
        dist.all_gather_into_tensor(out, x)
        return out.movedim(0, -2).reshape(x.shape[:-1] + (world * x.shape[-1],))

    def make_row(op, m, stats, projected, in_shape, out_shape, msg_bytes, path):
        return {
            "tp": world,
            "m": m,
            "op": op,
            "input_shape": in_shape,
            "output_shape": out_shape,
            "measured_dev_min_us": stats["dev_min_us"],
            "measured_dev_max_us": stats["dev_max_us"],
            "measured_e2e_max_us": stats["e2e_max_us"],
            "lmproj_us": projected,
            "measured_to_lmproj_pct": pct(stats["dev_min_us"], projected),
            "lmproj_to_measured_pct": pct(projected, stats["dev_min_us"]),
            "message_mb": msg_bytes / 1e6,
            "lmproj_hardware": hw_name,
            "impl": path,
        }

    rows = []
    for m in ar_ms:
        ar = torch.randn(m, HIDDEN, dtype=dtype, device="xpu")
        stats = bench(lambda: all_reduce_out(ar), args.warmup, args.iters)
        if rank == 0:
            rows.append(make_row(
                "all_reduce", m, stats, lmproj_rows["all_reduce"][m],
                f"[{m},{HIDDEN}]", f"[{m},{HIDDEN}]", m * HIDDEN * elem_bytes, ar_path))
    for m in ag_ms:
        ag = torch.randn(m, VOCAB // world, dtype=dtype, device="xpu")
        stats = bench(lambda: all_gather(ag), args.warmup, args.iters)
        if rank == 0:
            rows.append(make_row(
                "all_gather", m, stats, lmproj_rows["all_gather"][m],
                f"[{m},{VOCAB // world}]", f"[{m},{VOCAB}]", m * VOCAB * elem_bytes,
                "dist.all_gather_into_tensor"))

    if rank == 0:
        output_dir = Path(args.output_dir)
        output_dir.mkdir(parents=True, exist_ok=True)
        csv_path = output_dir / f"collective_tp{world}.csv"
        json_path = output_dir / f"collective_tp{world}.json"
        with csv_path.open("w", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
            writer.writeheader()
            writer.writerows(rows)
        json_path.write_text(json.dumps(rows, indent=2) + "\n")

        print("\n| TP | M | op | shape | measured dev_min us | LMProj us | measured/LMProj % | measured e2e max us |")
        print("|---:|---:|---|---|---:|---:|---:|---:|")
        for row in rows:
            shape = row["input_shape"] + " -> " + row["output_shape"]
            print(f"| {row['tp']} | {row['m']} | {row['op']} | {shape} | "
                  f"{row['measured_dev_min_us']:.2f} | {row['lmproj_us']:.2f} | "
                  f"{row['measured_to_lmproj_pct']:.1f}% | {row['measured_e2e_max_us']:.2f} |")

    dist.destroy_process_group()


if __name__ == "__main__":
    main()

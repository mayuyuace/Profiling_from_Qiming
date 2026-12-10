#!/usr/bin/env python3
"""Does dirty L2 data always get written back to HBM? Micro-experiments.

Consumer C = read-only sum over a clean 256 MB buffer (memory-bound, writes nothing).
Before C, a producer writes W MB (fill_, write-only) into one or more buffers. If C slows
down by ~W / BW, the producer's dirty lines were written back during C.

Cases (each preceded by a 256 MB read of another buffer to start from a clean L2):
  clean           : nothing                      -> C baseline
  dirty W         : fill A (W MB)                -> C          (A is dead afterwards)
  overwrite W xN  : fill A N times (same address) -> C          (in-cache coalescing?)
  distinct W xN   : fill A1..AN (different)      -> C
  stream W        : fill A (W MB) alone          -> producer time vs W / BW
"""
import argparse
from collections import defaultdict

import torch

MB = 1 << 20


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--device", type=int, default=0)
    p.add_argument("--iters", type=int, default=30)
    p.add_argument("--sizes", default="4,8,16,24,32,48,64")
    args = p.parse_args()
    dev = torch.device("xpu", args.device)
    torch.xpu.set_device(dev)
    l2 = torch.xpu.get_device_properties(dev).last_level_cache_size // MB
    big = 256 * MB // 4
    flush = torch.ones(big, dtype=torch.float32, device=dev)
    src = torch.ones(big, dtype=torch.float32, device=dev)
    sink = torch.empty((), dtype=torch.float32, device=dev)
    pool = [torch.empty(64 * MB // 4, dtype=torch.float32, device=dev) for _ in range(4)]

    def timed(pre, fn):
        """device us of each kernel launched by fn (pre untimed but profiled separately)."""
        for _ in range(3):
            pre(); fn()
        torch.xpu.synchronize()
        res = defaultdict(float)
        for _ in range(args.iters):
            pre()
            torch.xpu.synchronize()
            s, e = torch.xpu.Event(enable_timing=True), torch.xpu.Event(enable_timing=True)
            s.record(); fn(); e.record(); e.synchronize()
            res["t"] += s.elapsed_time(e) * 1000 / args.iters
        return res["t"]

    def consumer():
        torch.sum(src, dim=0, out=sink)

    def clean():
        torch.sum(flush, dim=0, out=sink)

    base = timed(clean, consumer)
    bw = 256 * MB / base / 1e3
    print(f"L2={l2} MB  consumer (256 MB read, clean L2) = {base:.1f} us  -> {bw:.0f} GB/s read BW")
    print(f"{'case':22} {'W MB':>5} {'prod us':>8} {'prod GB/s':>9} {'C us':>8} {'C extra':>8} "
          f"{'extra MB @BW':>12}")

    def row(name, w, writers):
        bufs = [pool[i][: w * MB // 4] for i in writers]

        def produce():
            for b in bufs:
                b.fill_(1.0)

        tp = timed(clean, produce)
        tc = timed(lambda: (clean(), produce()), consumer)
        extra = tc - base
        print(f"{name:22} {w:5d} {tp:8.1f} {len(bufs) * w * MB / tp / 1e3:9.0f} {tc:8.1f} "
              f"{extra:8.1f} {extra * bw * 1e3 / MB:12.1f}")

    for w in [int(s) for s in args.sizes.split(",")]:
        row("dirty", w, [0])
    print()
    for w in (8, 16):
        row("overwrite x2 (same)", w, [0, 0])
        row("overwrite x4 (same)", w, [0, 0, 0, 0])
        row("distinct x2", w, [0, 1])
        row("distinct x4", w, [0, 1, 2, 3])


if __name__ == "__main__":
    main()

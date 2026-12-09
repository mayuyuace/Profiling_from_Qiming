#!/usr/bin/env python3
"""Check that every XPU is idle before benchmarking: a bf16 4096^3 GEMM on each
card. An idle SKU1 card gives ~365-372 TFLOPS; a busy or degraded one is far
lower (e.g. ~180) or unstable (large min/max spread).

  python gemm_probe.py
"""

import time

import torch


def main():
    n = 4096
    for d in range(torch.xpu.device_count()):
        dev = torch.device("xpu", d)
        x = torch.randn(n, n, dtype=torch.bfloat16, device=dev)
        for _ in range(5):
            x @ x
        torch.xpu.synchronize(d)
        ts = []
        for _ in range(5):
            t = time.perf_counter()
            for _ in range(50):
                x @ x
            torch.xpu.synchronize(d)
            ts.append((time.perf_counter() - t) / 50)
        tf = [2 * n**3 / t / 1e12 for t in ts]
        print(f"device {d} ({torch.xpu.get_device_name(d)}): bf16 {n}^3 GEMM "
              f"min/max {min(tf):.0f} / {max(tf):.0f} TFLOPS", flush=True)


if __name__ == "__main__":
    main()

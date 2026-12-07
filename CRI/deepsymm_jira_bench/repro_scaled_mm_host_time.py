"""Host (CPU launch) time of the MXFP8 GEMM on XPU: aten._scaled_mm_v2 vs vllm-xpu-kernels fp8_gemm.

Standalone repro: depends only on torch (XPU) and vllm_xpu_kernels (the kernel package that
registers torch.ops._xpu_C; vLLM itself and DeepSymm are not imported). Single device.

Both ops run the same MXFP8 GEMM (e4m3 A/B, one E8M0 scale per 1x32 block along K) and give
bitwise identical results, but the per-call host cost of aten._scaled_mm_v2 is about twice
as high. In eager mode (e.g. vLLM eager sequence-parallel prefill) that host time is on the
critical path when the GEMM itself is short.

Variants
  aten_v2          aten._scaled_mm_v2.out, scale_b [N, K/32] row-major (as checkpoints store
                   it; aten makes it K-major internally on every call)
  aten_v2_kmajor   same, scale_b already K-major ([N, K/32] view of a contiguous [K/32, N])
  aten_v2_alloc    aten_v2_kmajor with the output allocated per call (torch.empty + .out),
                   i.e. what an out-of-place caller pays
  fp8_gemm         torch.ops._xpu_C.fp8_gemm (out-of-place, scale_b contiguous [K/32, N])

Host time: the device is first kept busy with a long chain of matmuls so that every launch
returns without waiting; the CPU wall time of N back-to-back calls is divided by N. The run
is rejected (and retried with a longer busy chain) if the device went idle before the loop
ended. Device time: events around N calls on an idle device.

Usage
  python repro_scaled_mm_host_time.py [--profile]       # table (+ CPU op breakdown)
  pytest -q -s repro_scaled_mm_host_time.py             # same table, asserts aten > fp8_gemm
"""

import argparse
import statistics
import time

import torch

BLOCK = 32
RECIPE_BLOCKWISE_1X32 = 3  # aten ScalingType::BlockWise1x32
SHAPES = [  # (M, N, K): Qwen3-30B-A3B linear layers in eager SP prefill
    (1024, 2048, 4096),  # o_proj, all-to-all + GEMM, TP4
    (4096, 1280, 2048),  # qkv_proj after all-gather, TP4
    (4096, 2048, 1024),  # o_proj before reduce-scatter, TP4
    (4096, 2560, 2048),  # qkv_proj after all-gather, TP2
]


def load_fp8_gemm():
    import vllm_xpu_kernels._xpu_C  # noqa: F401  registers torch.ops._xpu_C

    return torch.ops._xpu_C.fp8_gemm


class Case:
    def __init__(self, m: int, n: int, k: int, dev: torch.device) -> None:
        g = torch.Generator(device=dev).manual_seed(m * 7 + n * 3 + k)
        self.shape = (m, n, k)
        self.a = torch.randn(m, k, device=dev, generator=g).to(torch.float8_e4m3fn)
        w = torch.randn(n, k, device=dev, generator=g).to(torch.float8_e4m3fn)  # [N, K] weight
        self.b = w.t()  # [K, N] operand, K-contiguous
        sa = torch.randint(118, 126, (m, k // BLOCK), device=dev, dtype=torch.uint8, generator=g)
        sb = torch.randint(118, 126, (n, k // BLOCK), device=dev, dtype=torch.uint8, generator=g)
        e8 = torch.float8_e8m0fnu
        self.scale_a = sa.view(e8)  # [M, K/32] contiguous
        self.scale_b_nk = sb.view(e8)  # [N, K/32] contiguous
        self.scale_b_kn = sb.t().contiguous().view(e8)  # [K/32, N] contiguous
        self.scale_b_kmajor = self.scale_b_kn.t()  # [N, K/32] view, K-major
        self.out = torch.empty(m, n, device=dev, dtype=torch.bfloat16)

    def aten(self, scale_b: torch.Tensor, out: torch.Tensor) -> torch.Tensor:
        return torch.ops.aten._scaled_mm_v2.out(
            self.a, self.b,
            [self.scale_a], [RECIPE_BLOCKWISE_1X32], [],
            [scale_b], [RECIPE_BLOCKWISE_1X32], [],
            None, torch.bfloat16, [], False,
            out=out,
        )

    def variants(self, fp8_gemm) -> dict:
        m, n, _ = self.shape
        dev = self.a.device
        return {
            "aten_v2": lambda: self.aten(self.scale_b_nk, self.out),
            "aten_v2_kmajor": lambda: self.aten(self.scale_b_kmajor, self.out),
            "aten_v2_alloc": lambda: self.aten(
                self.scale_b_kmajor, torch.empty(m, n, device=dev, dtype=torch.bfloat16)
            ),
            "fp8_gemm": lambda: fp8_gemm(self.a, self.b, torch.bfloat16, self.scale_a, self.scale_b_kn, None),
        }


def _busy(dev: torch.device, reps: int) -> torch.xpu.Event:
    x = torch.randn(4096, 4096, device=dev, dtype=torch.bfloat16)
    for _ in range(reps):
        x = x @ x
        x.mul_(1e-3)
    done = torch.xpu.Event()
    done.record()
    return done


def host_time_us(fn, dev: torch.device, calls: int = 200, rounds: int = 5) -> float:
    for _ in range(10):
        fn()
    torch.xpu.synchronize()
    reps, samples = 40, []
    while len(samples) < rounds:
        done = _busy(dev, reps)
        t0 = time.perf_counter()
        for _ in range(calls):
            fn()
        t1 = time.perf_counter()
        still_busy = not done.query()
        torch.xpu.synchronize()
        if not still_busy:  # the device caught up: launches may have waited, redo longer
            reps *= 2
            if reps > 5000:
                raise RuntimeError("could not keep the device busy for the whole host loop")
            continue
        samples.append((t1 - t0) / calls * 1e6)
    return statistics.median(samples)


def device_time_us(fn, calls: int = 100, rounds: int = 3) -> float:
    for _ in range(10):
        fn()
    torch.xpu.synchronize()
    samples = []
    for _ in range(rounds):
        s, e = torch.xpu.Event(enable_timing=True), torch.xpu.Event(enable_timing=True)
        s.record()
        for _ in range(calls):
            fn()
        e.record()
        e.synchronize()
        samples.append(s.elapsed_time(e) / calls * 1e3)
    return statistics.median(samples)


def run(profile: bool = False) -> list[dict]:
    dev = torch.device("xpu", 0)
    torch.xpu.set_device(dev)
    fp8_gemm = load_fp8_gemm()
    rows = []
    print(f"torch {torch.__version__}, device {torch.xpu.get_device_name(dev)}")
    print(f"{'M x N x K':>18} {'variant':>15} {'host us':>9} {'device us':>10} {'bitwise==aten':>14}")
    for m, n, k in SHAPES:
        case = Case(m, n, k, dev)
        variants = case.variants(fp8_gemm)
        ref = variants["aten_v2"]().clone()
        for name, fn in variants.items():
            same = torch.equal(fn(), ref)
            row = dict(shape=(m, n, k), variant=name, host=host_time_us(fn, dev), device=device_time_us(fn), same=same)
            rows.append(row)
            print(f"{f'{m}x{n}x{k}':>18} {name:>15} {row['host']:>9.1f} {row['device']:>10.1f} {str(same):>14}")
        if profile:
            for name in ("aten_v2", "fp8_gemm"):
                fn = variants[name]
                torch.xpu.synchronize()
                with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.CPU,
                                                        torch.profiler.ProfilerActivity.XPU]) as prof:
                    for _ in range(20):
                        fn()
                    torch.xpu.synchronize()
                print(f"\n--- {name} {m}x{n}x{k}: 20 calls ---")
                print(prof.key_averages().table(sort_by="cpu_time_total", row_limit=15))
    return rows


def test_aten_scaled_mm_v2_host_time_vs_fp8_gemm():
    rows = run()
    by = {(r["shape"], r["variant"]): r for r in rows}
    for m, n, k in SHAPES:
        assert by[((m, n, k), "fp8_gemm")]["same"], "fp8_gemm differs from aten._scaled_mm_v2"
        aten = by[((m, n, k), "aten_v2_alloc")]["host"]
        xpu = by[((m, n, k), "fp8_gemm")]["host"]
        # The repro: same kernels, same result, but aten's launch path costs clearly more.
        assert aten > 1.3 * xpu, f"{m}x{n}x{k}: aten {aten:.1f} us vs fp8_gemm {xpu:.1f} us"


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--profile", action="store_true", help="print the CPU op breakdown per variant")
    run(p.parse_args().profile)

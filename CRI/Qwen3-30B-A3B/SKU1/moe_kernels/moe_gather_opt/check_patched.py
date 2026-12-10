#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""End-to-end check of dense_launcher.patch: the patched MoeGatherLauncher
(libgather_patched.so, built from patched/moe_gather.cpp) against the installed
op, bit-exact and timed, on the real m=4096 routing (8 layers of step 1555) and
on random dense routing for the bench_shapes.py shapes.

  OUT=libgather_patched.so EXTRA='-DMOE_GATHER_SRC="patched/moe_gather.cpp" -DPROBE_NS=gather_patched' bash build.sh
  python check_patched.py --device 1
"""
from __future__ import annotations

import argparse
import statistics
import sys
from pathlib import Path

import torch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from moe_kernels_bench import DATA, Call, load_routing  # noqa: E402
from bench_shapes import E, prof, setup  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", type=int, default=1)
    ap.add_argument("--layers", type=int, default=8)
    a = ap.parse_args()
    import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
    from vllm_xpu_kernels.moe_utils import mxfp_scale_padded_rows
    torch.ops.load_library(str(HERE / "libgather_patched.so"))
    torch.xpu.set_device(a.device)
    dev = torch.device("xpu", a.device)
    flush = torch.randn(32 << 20, device=dev)
    sink = torch.empty((), device=dev)
    pre = lambda: torch.sum(flush, dim=0, out=sink)  # noqa: E731

    def run(out, inp, w, u2p, p2u):
        inst = lambda: torch.ops._moe_C.moe_gather(out, inp, w, u2p, E, p2u)  # noqa: E731
        pat = lambda: torch.ops.gather_patched.run(out, inp, w, u2p, p2u, 0, 0, 0, 0, 0, 0)  # noqa: E731
        inst(); torch.xpu.synchronize(); ref = out.clone()
        out.zero_(); pat(); torch.xpu.synchronize()
        ok = torch.equal(out, ref)
        return prof(inst, pre), prof(pat, pre), ok

    print(f"device {a.device} {torch.xpu.get_device_name(a.device)}, clean L2")
    gen = torch.Generator(device=dev).manual_seed(0)
    ti, tp, oks = [], [], True
    for i, (_, layer, counts) in enumerate(load_routing(DATA / "rows_per_expert.csv", 4096, {1555}, a.layers)):
        c = Call(counts, "random", seed=i, dev=dev, gen=gen, mxfp_scale_padded_rows=mxfp_scale_padded_rows)
        x, y, ok = run(c.out, c.gemm2_out, c.topk_w, c.u2p, c.p2u)
        ti.append(x); tp.append(y); oks &= ok
        del c
    i_, p_ = statistics.fmean(ti), statistics.fmean(tp)
    print(f"real routing m=4096 h=2048 ({a.layers} layers): installed {i_:.1f}  patched {p_:.1f}  "
          f"{100 * (p_ / i_ - 1):+.1f}%  bit-exact={oks}")
    for h in (2048, 3072, 4096, 7168):
        for m in (256, 1024, 2048, 4096, 8192, 16384):
            d = setup(m, h, dev, torch.Generator(device=dev).manual_seed(0))
            x, y, ok = run(d["out"], d["inp"], d["w"], d["u2p"], d["p2u"])
            print(f"random m={m:5d} h={h}: installed {x:7.1f}  patched {y:7.1f}  {100 * (y / x - 1):+5.1f}%  "
                  f"bit-exact={ok}", flush=True)
            del d
            torch.xpu.empty_cache()


if __name__ == "__main__":
    main()

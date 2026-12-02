#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""LMProj MoE grouped-GEMM projection for the bench's exact routing.

The ``fused_moe`` node in LMProj's csv uses LMProj's own routing: for decode
the csv is generated with ``--active-experts N`` (one rounded mean count, rows
spread evenly over N experts), for prefill a simulated random routing over all
128 experts. The bench replays real per-layer routing (rows per expert), so the
csv value is for a different routing than the one the kernel ran.

LMProj's ``proj_fused_moe_latency_s`` already accepts the per-expert row counts
(``activation=``); its projector just never passes them. This module runs
``lmproj graph`` in-process with the same flags as kernel_bench's
``compare_with_projection.py``, records the arguments the projector passes to
``proj_fused_moe_latency_s`` for this m, and re-calls it with each sample's
rows per expert:

  gemm1 <-> grouped_gemm(up)      gemm2 <-> grouped_gemm(down)

Standalone check (prints csv-routing vs. the given routing):
  python lmproj_moe_split.py --quant mxfp8 --tp 4 \\
      --dist-file ../data/mxfp8/tp4/rows_per_expert/rows_per_expert_m72.txt
"""

from __future__ import annotations

import argparse
import contextlib
import io
import os
import sys
import tempfile

DEFAULT_LMPROJ_SRC = "/mnt/cached_oses/qiming/LMProj"


class LMProjMoE:
    def __init__(self, quant: str, tp: int, m: int, active_experts: int | None = None,
                 model: str = "qwen3-30b-a3b", hardware: str = "cri4",
                 src: str = DEFAULT_LMPROJ_SRC):
        if src and src not in sys.path:
            sys.path.insert(0, src)
        import lmproj.cli as cli
        from lmproj.projection import roofline as rf

        self._orig = rf.proj_fused_moe_latency_s  # resolves the lazy export
        captured = []

        def wrap(*a, **kw):
            captured.append(kw)
            return self._orig(*a, **kw)

        argv = ["graph", model, hardware, "--tp", str(tp),
                "--quant", "mxfp8" if quant == "mxfp8" else "none"]
        if quant == "mxfp8":
            argv += ["--fp8-attention", "--kv-cache-quant", "fp8"]
        # Same shapes as compare_with_projection.py's lmproj_csv/len<m>.csv.
        if m <= 128:
            argv += ["-b", str(m), "-i", "3500", "-o", "1500"]
        else:
            argv += ["-i", str(m), "-b", "1"]
        if active_experts:
            argv += ["--active-experts", str(active_experts)]
        argv += ["--csv", os.path.join(tempfile.mkdtemp(prefix="lmproj_moe_"), "s.csv")]
        rf.proj_fused_moe_latency_s = wrap
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                rc = cli.main(argv)
        finally:
            rf.proj_fused_moe_latency_s = self._orig
        if rc:
            raise RuntimeError(f"lmproj {' '.join(argv)} failed (rc={rc})")
        kws = [k for k in captured if k.get("tokens") == m]
        if not kws:
            raise RuntimeError(f"no fused_moe projection with tokens={m}")
        self.kwargs = kws[0]
        self.default = self._run(None)  # LMProj's own routing (= the csv value)

    def _run(self, activation) -> dict[str, float]:
        kw = dict(self.kwargs)
        if activation is not None:
            kw["activation"] = [int(x) for x in activation]
        _, _, sub = self._orig(**kw)
        d = {s.name: s.latency_ms * 1e3 for s in sub}
        return {"gemm1": d["grouped_gemm(up)"], "gemm2": d["grouped_gemm(down)"]}

    def project(self, rows_per_expert) -> dict[str, float]:
        """us per layer for one MoE call with these rows per expert."""
        return self._run(rows_per_expert)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--quant", choices=("bf16", "mxfp8"), required=True)
    p.add_argument("--tp", type=int, default=1)
    p.add_argument("--dist-file", required=True)
    p.add_argument("--num-dists", type=int, default=48)
    p.add_argument("--active-experts", type=int, default=0,
                   help="as the csv was generated (decode: rounded measured mean)")
    p.add_argument("--lmproj-src", default=DEFAULT_LMPROJ_SRC)
    args = p.parse_args()
    dists = [[int(x) for x in l.split(",")] for l in open(args.dist_file) if l.strip()][: args.num_dists]
    m = sum(dists[0]) // 8
    lm = LMProjMoE(args.quant, args.tp, m, args.active_experts or None, src=args.lmproj_src)
    per = [lm.project(d) for d in dists]
    for k in ("gemm1", "gemm2"):
        mean = sum(x[k] for x in per) / len(per)
        print(f"{k}: LMProj own routing {lm.default[k]:8.2f} us | bench routing {mean:8.2f} us")


if __name__ == "__main__":
    main()

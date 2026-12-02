#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Per-kernel split of LMProj's attention projection for one step.

LMProj's csv has a single ``attention[...]`` node per phase. Inside, it projects
every request separately (``proj_attention_decode_latency_s(context, length)``)
and adds the KV-cache write (and, for an mxfp8 KV cache, the q/k/v quant) on
top. This module runs ``lmproj graph`` in-process with the same arguments as
kernel_bench's ``compare_with_projection.py`` and records those per-request
terms, so the bench can compare kernel by kernel:

  decode_core   sum over requests with length == 1   <-> fmha_decode (+ reduce_splitk)
  prefill_core  sum over requests with length  > 1   <-> fmha_prefill
  kv_write      node total - decode_core - prefill_core  <-> kv_write
                (for Qwen3 there is no score bias / log scaling, and with an
                fp8 KV cache no mxfp8 qkv quant, so the rest is the KV write)
  total         the csv's attention[...] value

Split-KV (ReduceSplitK) is not modeled by LMProj.

Standalone use (prints the split of one step):
  python lmproj_split.py --quant mxfp8 --tp 4 --requests 3500:1,0:2048
"""

from __future__ import annotations

import argparse
import contextlib
import io
import os
import sys
import tempfile

DEFAULT_LMPROJ_SRC = "/mnt/cached_oses/qiming/LMProj"


class LMProjSplitter:
    def __init__(self, quant: str, tp: int, model: str = "qwen3-30b-a3b",
                 hardware: str = "cri4", src: str = DEFAULT_LMPROJ_SRC):
        if src and src not in sys.path:
            sys.path.insert(0, src)
        import lmproj.cli as cli
        import lmproj.projection.projector as P
        from lmproj.projection import roofline as rf

        self._cli = cli
        # Same flags as kernel_bench/<quant>/analysis.sh -> compare_with_projection.py.
        self._base = [
            "graph", model, hardware, "--tp", str(tp),
            "--quant", "mxfp8" if quant == "mxfp8" else "none",
        ]
        if quant == "mxfp8":
            self._base += ["--fp8-attention", "--kv-cache-quant", "fp8"]

        self._stack: list[dict] = []
        self.calls: list[dict] = []
        orig_node = P._project_attention_node
        orig_lat = rf.proj_attention_decode_latency_s  # resolves the lazy export

        def node_wrap(*a, **kw):
            rec = {"phase": a[3] if len(a) > 3 else kw.get("phase"), "core": []}
            self._stack.append(rec)
            try:
                res = orig_node(*a, **kw)
            finally:
                self._stack.pop()
            rec["res"] = res
            self.calls.append(rec)
            return res

        def lat_wrap(*a, **kw):
            res = orig_lat(*a, **kw)
            if self._stack:
                self._stack[-1]["core"].append((kw["context"], kw["length"], res[0] * 1e6))
            return res

        P._project_attention_node = node_wrap
        rf.proj_attention_decode_latency_s = lat_wrap
        self._tmp = tempfile.mkdtemp(prefix="lmproj_split_")

    def split(self, reqs: list[tuple[int, int]], phase: str = "prefill") -> dict[str, float]:
        """us per layer for one step's requests [(context, scheduled), ...].

        phase="prefill" projects the requests as scheduled (what a mixed step's
        prefill.csv holds; decode rows are length-1 requests). phase="decode"
        is decode.csv: every request as one decode token at context+scheduled.
        """
        self.calls.clear()
        argv = self._base + [
            "--requests", ",".join(f"{c}:{n}" for c, n in reqs),
            "--csv", os.path.join(self._tmp, "s.csv"),
        ]
        with contextlib.redirect_stdout(io.StringIO()):
            rc = self._cli.main(argv)
        if rc:
            raise RuntimeError(f"lmproj {' '.join(argv)} failed (rc={rc})")
        recs = [r for r in self.calls if r["phase"] == phase]
        if not recs:
            raise RuntimeError(f"no attention projection for phase {phase}")
        rec = recs[0]  # every layer is identical
        res = rec["res"]
        total = 1e3 * (res.prefill_latency_ms if phase == "prefill" else res.decode_latency_ms)
        dec = sum(us for _, n, us in rec["core"] if n == 1)
        pre = sum(us for _, n, us in rec["core"] if n > 1)
        return {"decode_core": dec, "prefill_core": pre,
                "kv_write": total - dec - pre, "total": total}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--quant", choices=("bf16", "mxfp8"), required=True)
    p.add_argument("--tp", type=int, default=1)
    p.add_argument("--requests", required=True, help="C:L,C:L,...")
    p.add_argument("--phase", choices=("prefill", "decode"), default="prefill")
    p.add_argument("--lmproj-src", default=DEFAULT_LMPROJ_SRC)
    args = p.parse_args()
    reqs = [tuple(int(x) for x in r.split(":")) for r in args.requests.split(",")]
    s = LMProjSplitter(args.quant, args.tp, src=args.lmproj_src)
    for k, v in s.split(reqs, args.phase).items():
        print(f"{k:13} {v:9.3f} us/layer")


if __name__ == "__main__":
    main()

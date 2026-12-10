#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Bit-exact check of the general quad4 kernel (variant 84) against the
installed op for shapes with a tail column block and odd routings."""
import torch

import vllm_xpu_kernels.fused_moe_interface  # noqa: F401
from vllm_xpu_kernels.moe_utils import fused_act_quant_xpu, mxfp_scale_padded_rows
from pathlib import Path

torch.ops.load_library(str(Path(__file__).resolve().parent / "libsilu_opt.so"))
dev = "xpu"
torch.manual_seed(0)
import sys
VARIANT = int(sys.argv[1]) if len(sys.argv) > 1 else 84

ROUTINGS = [[0, 1, 2, 3, 4, 5, 7, 8], [16, 0, 33, 100], [1], [0, 0, 0],
            [64, 32, 96, 33], [1031, 0, 2047, 1, 1022, 0], [5] * 128]
INTERS = [128, 256, 768, 1024, 1408, 2880]
fails = 0
for inter in INTERS:
    for rows_list in ROUTINGS:
        rows = torch.tensor(rows_list, dtype=torch.int32)
        zero = torch.zeros(1, dtype=torch.int32)
        desc = torch.stack([torch.cat([zero, rows.cumsum(0, dtype=torch.int32)]),
                            torch.cat([zero, ((rows + 3) & ~3).cumsum(0, dtype=torch.int32)])]).to(dev)
        n = int(rows.sum())
        buf = n + 5  # unrouted tail rows
        x = torch.randn((buf, 2 * inter), dtype=torch.bfloat16, device=dev) * 3
        padded = mxfp_scale_padded_rows(buf, len(rows_list))
        ref_q, ref_s = fused_act_quant_xpu("silu", x, "mxfp8", desc, padded)
        q = torch.empty((buf, inter), dtype=torch.float8_e4m3fn, device=dev)
        s = torch.full((padded, inter // 32), 0xAB, dtype=torch.uint8, device=dev).view(torch.float8_e8m0fnu)
        torch.ops.silu_opt.run(q, x, s, desc, VARIANT, 16, None)
        blocks = int(desc[1, -1]) * (inter // 32)
        ok_q = torch.equal(q[:n].view(torch.uint8), ref_q[:n].view(torch.uint8))
        ok_s = torch.equal(s.view(torch.uint8).flatten()[:blocks], ref_s.view(torch.uint8).flatten()[:blocks])
        if not (ok_q and ok_s):
            fails += 1
        print(f"inter={inter:5d} experts={len(rows_list):3d} rows={n:5d}  out {'ok' if ok_q else 'MISMATCH'}  "
              f"scales {'ok' if ok_s else 'MISMATCH'}")
print("ALL OK" if fails == 0 else f"{fails} FAILED")

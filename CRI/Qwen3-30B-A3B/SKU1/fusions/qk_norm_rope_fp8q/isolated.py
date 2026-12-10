"""One implementation per process, without importing vllm_xpu_kernels._C (no duplicate SYCL kernel names).
usage: isolated.py {v2|check|noasm|C}"""
import sys
from collections import defaultdict
import torch
which = sys.argv[1]
lib = {"v2": "/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8/_qkfp8.so",
       "check": "/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8_repo_check/_qkcheck.so",
       "noasm": "/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8_repo_check/_qkcheck_noasm.so"}.get(which)
if lib:
    torch.ops.load_library(lib)
else:
    import vllm_xpu_kernels._C  # noqa: F401
dev = "xpu"
HQ, HK, HD, T = 32, 4, 128, 4096
g = torch.Generator(device=dev).manual_seed(0)
qkv = torch.randn(T, (HQ + 2 * HK) * HD, dtype=torch.bfloat16, device=dev, generator=g)
pos = torch.arange(T, device=dev) + 1000
cs = torch.randn(8192, HD, dtype=torch.bfloat16, device=dev, generator=g)
w = torch.ones(HD, dtype=torch.bfloat16, device=dev)
sc = torch.ones(1, dtype=torch.float32, device=dev)
q = torch.empty(T, HQ * HD, dtype=torch.float8_e4m3fn, device=dev)
fn = {"v2": lambda: torch.ops._qkfp8.fused_qk_norm_rope_fp8q_v2(qkv, q, sc, HQ, HK, HK, HD, 1e-6, w, w, cs, True, pos),
      "check": lambda: torch.ops._qkcheck.fused_qk_norm_rope(qkv, HQ, HK, HK, HD, 1e-6, w, w, cs, True, pos, -1, q, sc),
      "noasm": lambda: torch.ops._qkcheck_noasm.fused_qk_norm_rope(qkv, HQ, HK, HK, HD, 1e-6, w, w, cs, True, pos, -1, q, sc),
      "C": lambda: torch.ops._C.fused_qk_norm_rope(qkv, HQ, HK, HK, HD, 1e-6, w, w, cs, True, pos, -1, q, sc)}[which]
flush = torch.ones(64 << 20, dtype=torch.float32, device=dev)
sink = torch.empty((1,), dtype=torch.float32, device=dev)
for _ in range(5):
    torch.sum(flush, dim=0, keepdim=True, out=sink); fn()
torch.xpu.synchronize()
with torch.profiler.profile(activities=[torch.profiler.ProfilerActivity.XPU]) as p:
    for _ in range(50):
        torch.sum(flush, dim=0, keepdim=True, out=sink); fn()
    torch.xpu.synchronize()
for ev in p.key_averages():
    us = getattr(ev, "self_device_time_total", None) or getattr(ev, "self_xpu_time_total", 0.0)
    if us and "Kernel<" in ev.key:
        print(f"{which:6} {us / 50:6.1f} us  {ev.key[:60]}")

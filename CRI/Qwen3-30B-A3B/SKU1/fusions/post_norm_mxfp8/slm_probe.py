# phase-1 time vs extra (unused) SLM per work-group: is phase 1 occupancy (SLM) limited?
import torch, sys
sys.argv = [sys.argv[0]]
import bench_iso as b
from collections import defaultdict
dev = "xpu"; m = 4096; H, E = 2048, 128
g = torch.Generator(device=dev).manual_seed(0)
hidden = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
res = torch.randn((m, H), dtype=torch.bfloat16, device=dev, generator=g)
nw = torch.rand(H, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
gwt = b.pack_gate(torch.randn((E, H), dtype=torch.bfloat16, device=dev, generator=g) * 0.02)
q = torch.empty((m, H), dtype=torch.float8_e4m3fn, device=dev)
s = torch.empty((m, H // 32), dtype=torch.float8_e8m0fnu, device=dev)
lg = torch.empty((m, E), dtype=torch.bfloat16, device=dev)
flush = torch.ones(64 << 20, dtype=torch.float32, device=dev); sink = torch.empty((1,), device=dev)
pre = lambda: torch.sum(flush, dim=0, keepdim=True, out=sink)
for tm in (8, 16):
    base_kb = (tm * (H + 16) * 2 + 2 * tm * E * 4) / 1024
    for extra_kb in (0, 16, 32, 48, 64, 96, 128, 160):
        ph = 1 | ((extra_kb * 1024 // 1024) << 8)  # (phases >> 8) * 256 floats = 1 KB units
        per = b.prof(lambda: torch.ops._pnmx.postnorm_mx_gate(hidden, res, nw, gwt, q, s, lg, 1e-6, 1e-10, tm, ph), pre)
        print(f"tm={tm:2d} slm={base_kb + extra_kb:6.1f} KB  phase1 {sum(per.values()):6.1f} us", flush=True)

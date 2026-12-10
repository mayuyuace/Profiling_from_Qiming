import torch
dev = "xpu"
m, K, N = 4096, 2048, 128
x = torch.randn(m, K, device=dev, dtype=torch.bfloat16)
w = torch.randn(N, K, device=dev, dtype=torch.bfloat16) * 0.02
ref = (x.float() @ w.float().t())


def mxq(t):
    tb = t.float().view(t.shape[0], -1, 32)
    amax = tb.abs().amax(-1, keepdim=True).clamp(min=1e-30)
    e = torch.ceil(torch.log2(amax / 448.0))
    q = (tb / torch.exp2(e)).to(torch.float8_e4m3fn).view(t.shape)
    s = (e.squeeze(-1) + 127).to(torch.uint8).view(torch.float8_e8m0fnu)
    return q, s


xq, xs = mxq(x)
wq, ws = mxq(w)
one = torch.ones((), device=dev)
tries = {
    "per-tensor fp8 x fp8": lambda: torch._scaled_mm(xq, wq.t(), scale_a=one, scale_b=one, out_dtype=torch.bfloat16),
    "mx e8m0 blockwise": lambda: torch._scaled_mm(xq, wq.t(), scale_a=xs, scale_b=ws, out_dtype=torch.bfloat16),
    "mx e8m0 blockwise (flat)": lambda: torch._scaled_mm(xq, wq.t(), scale_a=xs.reshape(-1), scale_b=ws.reshape(-1), out_dtype=torch.bfloat16),
    "fp8 x bf16 mm": lambda: torch.mm(xq, w.t()),
}
for k, f in tries.items():
    try:
        y = f(); torch.xpu.synchronize()
        err = ((y.float() - ref).abs().max() / ref.abs().max()).item()
        print(f"OK   {k}: rel max err {err:.4f}")
    except Exception as e:
        print(f"FAIL {k}: {type(e).__name__}: {str(e).splitlines()[0][:150]}")

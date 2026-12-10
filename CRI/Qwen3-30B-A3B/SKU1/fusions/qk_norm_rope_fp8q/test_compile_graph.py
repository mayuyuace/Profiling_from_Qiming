import torch
torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8/_qkfp8.so")
torch.library.register_fake("_qkfp8::fused_qk_norm_rope_fp8q_v2")(lambda *a, **k: None)
dev = "xpu"; HQ, HK, HD, T = 32, 4, 128, 512
g = torch.Generator(device=dev).manual_seed(0)
qkv0 = torch.randn(T, (HQ + 2 * HK) * HD, dtype=torch.bfloat16, device=dev, generator=g)
w = torch.rand(HD, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
cs = torch.randn(8192, HD, dtype=torch.bfloat16, device=dev, generator=g)
pos = torch.arange(T, device=dev)
sc = torch.tensor(1.0, device=dev)  # 0-dim like Attention._q_scale

def f(qkv):
    q = torch.empty(qkv.shape[0], HQ * HD, dtype=torch.float8_e4m3fn, device=qkv.device)
    torch.ops._qkfp8.fused_qk_norm_rope_fp8q_v2(qkv, q, sc, HQ, HK, HK, HD, 1e-6, w, w, cs, True, pos)
    _, k, v = qkv.split([HQ * HD, HK * HD, HK * HD], dim=-1)
    return q.float().sum(-1), k.float().sum(-1)

ref_in = qkv0.clone(); ref = f(ref_in)
c_in = qkv0.clone(); out = torch.compile(f, dynamic=True)(c_in)
print("compile  q/k equal:", torch.equal(ref[0], out[0]), torch.equal(ref[1], out[1]), "qkv equal:", torch.equal(ref_in, c_in))

static = qkv0.clone()
s = torch.xpu.Stream()
with torch.xpu.stream(s):
    f(static.clone())
torch.xpu.synchronize()
graph = torch.xpu.XPUGraph()
with torch.xpu.graph(graph):
    gout = f(static)
static.copy_(qkv0); graph.replay(); torch.xpu.synchronize()
print("xpugraph q/k equal:", torch.equal(ref[0], gout[0]), torch.equal(ref[1], gout[1]))

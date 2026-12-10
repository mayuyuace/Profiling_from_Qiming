# Bit-exactness of the prototypes vs fused_qk_norm_rope + scaled_fp8_quant.
import torch
from vllm import _custom_ops as ops

torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8/_qkfp8.so")
dev = "xpu"
HD = 128
fails = 0
for (hq, hk, T, neox, rot, scale) in [
    (32, 4, 4096, True, 128, 1.0), (32, 4, 1, True, 128, 1.0), (32, 4, 37, True, 128, 0.37),
    (32, 4, 4096, True, 128, 0.02),  # saturation path
    (32, 4, 300, False, 128, 1.0), (32, 4, 300, True, 64, 1.0),
    (16, 2, 513, True, 128, 1.0), (8, 1, 99, True, 128, 1.0), (4, 4, 64, True, 128, 1.0),
]:
    g = torch.Generator(device=dev).manual_seed(T + hq)
    qkv = torch.randn(T, (hq + 2 * hk) * HD, dtype=torch.bfloat16, device=dev, generator=g) * 3
    qw = torch.rand(HD, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
    kw = torch.rand(HD, dtype=torch.bfloat16, device=dev, generator=g) + 0.5
    cs = torch.randn(8192, rot, dtype=torch.bfloat16, device=dev, generator=g)
    pos = torch.randint(0, 8192, (T,), device=dev, generator=g)
    sc = torch.tensor([scale], dtype=torch.float32, device=dev)

    ref = qkv.clone()
    ops.fused_qk_norm_rope(ref, hq, hk, hk, HD, 1e-6, qw, kw, cs, neox, pos)
    q_ref, _ = ops.scaled_fp8_quant(ref[:, : hq * HD], sc, group_shape=(-1, -1))
    qr = q_ref.view(torch.uint8)

    for ver in ("v1", "v2"):
        out = qkv.clone()
        q_out = torch.empty(T, hq * HD, dtype=torch.float8_e4m3fn, device=dev)
        if ver == "v1":
            torch.ops._qkfp8.fused_qk_norm_rope_fp8q(out, q_out, sc, hq, hk, hk, HD, 1e-6, qw, kw, cs, neox, pos)
        else:
            torch.ops._qkfp8.fused_qk_norm_rope_fp8q_v2(out, q_out, sc, hq, hk, hk, HD, 1e-6, qw, kw, cs, neox, pos)
        torch.xpu.synchronize()
        qo = q_out.view(torch.uint8)
        nd = (qo != qr).sum().item()
        # fp8 codes of the same sign are ordered, so |code diff| = ulps
        ulp = (qo.int() - qr.int()).abs().max().item()
        kd = (out[:, hq * HD:] != ref[:, hq * HD:]).sum().item()
        v_eq = torch.equal(out[:, (hq + hk) * HD:], qkv[:, (hq + hk) * HD:])
        ok = nd == 0 and kd == 0 and v_eq
        fails += not ok
        print(f"{ver} hq={hq:2d} hk={hk} T={T:5d} neox={neox!s:5} rot={rot:3d} scale={scale:<5} "
              f"q diff={nd}/{qo.numel()} (max {ulp} code)  k diff={kd}  v untouched={v_eq}  "
              f"{'OK' if ok else 'DIFF'}")
print("ALL BIT-EXACT" if not fails else f"{fails} cases with differences")

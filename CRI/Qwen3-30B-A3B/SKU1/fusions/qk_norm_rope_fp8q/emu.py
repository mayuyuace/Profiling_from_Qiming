# Emulate fusing the q fp8 quant into fused_qk_norm_rope, without changing any kernel.
#   baseline: qk_norm_rope(q,k in place) -> q quant -> kv_write -> FMHA   (= attn_mfu_bench --chain)
#   emu_hi  : k-only rope (separate buf, 4 "q"+4 k+4 v heads, ~2x real k traffic)
#             -> q quant (stand-in for the fused q part: read bf16 q, write fp8 q) -> kv_write -> FMHA
#   emu_lo  : q quant only -> kv_write -> FMHA   (no k rope traffic at all)
import sys, importlib.util, functools, time
B = "/mnt/cached_oses/qiming/Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/fp8_attn/attn_mfu_bench.py"
spec = importlib.util.spec_from_file_location("amb", B); amb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(amb)
import torch

mode = sys.argv[sys.argv.index("--emu") + 1]; i = sys.argv.index("--emu"); del sys.argv[i:i + 2]
orig = amb.run_layer
HD = amb.HEAD_DIM

def run_layer(s, ops, xpu_ops, canon, fp8_dtype, order="decode-first", chain=False):
    if mode == "baseline":
        return orig(s, ops, xpu_ops, canon, fp8_dtype, order, True)
    kv_cache = s.kv_caches[s.layer % len(s.kv_caches)]; s.layer += 1
    key_cache, value_cache = kv_cache.transpose(1, 2).split(HD, dim=-1)
    if mode.startswith("v2"):
        if not hasattr(s, "q_fp8"):
            s.q_fp8 = torch.empty(s.num_tokens, s.heads * HD, dtype=torch.float8_e4m3fn, device=s.qkv.device)
        hpg = int(mode[5:]) if mode.startswith("v2hpg") else -1
        torch.ops._qkfp8.fused_qk_norm_rope_fp8q_v2(s.qkv, s.q_fp8, s.scale, s.heads, s.kv_heads, s.kv_heads,
                                                    HD, 1e-6, s.norm_w, s.norm_w, s.cos_sin, True, s.positions, hpg)
        q2d = s.q_fp8
    if mode in ("check", "check_noasm"):
        # the repo source built standalone, with / without VLLM_FP8_QUANT_DISABLE_ASM (= the _C flag)
        if not hasattr(s, "q_fp8"):
            s.q_fp8 = torch.empty(s.num_tokens, s.heads * HD, dtype=torch.float8_e4m3fn, device=s.qkv.device)
        op = torch.ops._qkcheck if mode == "check" else torch.ops._qkcheck_noasm
        op.fused_qk_norm_rope(s.qkv, s.heads, s.kv_heads, s.kv_heads, HD, 1e-6, s.norm_w, s.norm_w,
                              s.cos_sin, True, s.positions, -1, s.q_fp8, s.scale)
        q2d = s.q_fp8
    if mode == "repo":
        # installed vllm-xpu-kernels: fused_qk_norm_rope with the q_out / q_scale outputs
        if not hasattr(s, "q_fp8"):
            s.q_fp8 = torch.empty(s.num_tokens, s.heads * HD, dtype=torch.float8_e4m3fn, device=s.qkv.device)
        torch.ops._C.fused_qk_norm_rope(s.qkv, s.heads, s.kv_heads, s.kv_heads, HD, 1e-6, s.norm_w, s.norm_w,
                                        s.cos_sin, True, s.positions, -1, s.q_fp8, s.scale)
        q2d = s.q_fp8
    if mode == "fused":
        if not hasattr(s, "q_fp8"):
            s.q_fp8 = torch.empty(s.num_tokens, s.heads * HD, dtype=torch.float8_e4m3fn, device=s.qkv.device)
        torch.ops._qkfp8.fused_qk_norm_rope_fp8q(s.qkv, s.q_fp8, s.scale, s.heads, s.kv_heads, s.kv_heads,
                                                 HD, 1e-6, s.norm_w, s.norm_w, s.cos_sin, True, s.positions)
        q2d = s.q_fp8
    if mode == "emu_hi":
        if not hasattr(s, "kbuf"):
            s.kbuf = torch.randn(s.num_tokens, 3 * s.kv_heads * HD, dtype=torch.bfloat16, device=s.qkv.device)
        ops.fused_qk_norm_rope(s.kbuf, s.kv_heads, s.kv_heads, s.kv_heads, HD, 1e-6,
                               s.norm_w, s.norm_w, s.cos_sin, True, s.positions)
    if mode not in ("fused", "repo", "check", "check_noasm") and not mode.startswith("v2"):
        q2d, _ = ops.scaled_fp8_quant(s.q2d, s.scale, group_shape=(-1, -1))
    ops.reshape_and_cache_flash(s.key, s.value, key_cache, value_cache, s.slot_mapping, "fp8", s.scale, s.scale)
    query = q2d.view(-1, s.heads, HD)
    key_cache = canon(key_cache.view(fp8_dtype)); value_cache = canon(value_cache.view(fp8_dtype))
    nd = s.num_decodes
    for part, sl in ((s.decode, slice(0, nd)), (s.prefill, slice(nd, None))):
        if part is None: continue
        shape = (part["n"], s.kv_heads)
        xpu_ops.flash_attn_varlen_func(q=query[sl], k=key_cache, v=value_cache, out=s.out[sl],
            cu_seqlens_q=part["cu_q"], max_seqlen_q=part["max_q"], seqused_k=part["seq_lens"],
            max_seqlen_k=s.max_seq_len, softmax_scale=HD ** -0.5, causal=True, window_size=[-1, -1],
            block_table=part["block_table"], softcap=0.0, fa_version=2,
            q_descale=s.scale.expand(shape), k_descale=s.scale.expand(shape),
            v_descale=s.scale.expand(shape), s_aux=None, is_mix_batch=False)

if mode in ("fused", "repo", "check", "check_noasm") or mode.startswith("v2"):
    if mode == "check":
        torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8_repo_check/_qkcheck.so")
    elif mode == "check_noasm":
        torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8_repo_check/_qkcheck_noasm.so")
    elif mode != "repo":
        torch.ops.load_library("/mnt/cached_oses/qiming/tmp_fused_emu/qkfp8/_qkfp8.so")
    _cls = amb.classify
    amb.classify = lambda k: "qk_norm_rope" if ("qk_norm_rope_fp8q" in k or "qkfp8v2" in k) else _cls(k)
amb.run_layer = run_layer
print(f"EMU MODE = {mode}")
amb.main()

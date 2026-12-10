# Attention query fp8 quant (`scaled_fp8_quant`) of Qwen3-30B-A3B, m=4096, CRI SKU1

With fp8 attention (`VLLM_XPU_SUPPORT_FP8_QUERY=1`, fp8 KV cache), the attention layer quantizes
the query before the KV write and the FMHA kernels:

```
qkv = qkv_proj(x)                                   # [4096, 5120] bf16
fused_qk_norm_rope(qkv, ...)                        # q/k RMSNorm + RoPE, in place
q_fp8 = scaled_fp8_quant(qkv[:, :4096], q_scale,    # static per-tensor, strided view
                         group_shape=(-1, -1))      # scaled_fp8_quant_kernel_strided_group_shape_vec<bf16,e4m3,false,8,4>
```

The minimal traffic is 33.6 MB read + 16.8 MB written = 50.3 MB.

## Result: the kernel is fine; the model's time is the previous kernel's writeback

`results/q_quant.log`, µs per call:

| input | before every call | µs | GB/s | MBU | bench/model |
|---|---|---|---|---|---|
| **model** (5280 calls) | qk_norm_rope | **63.3** | 796 | 52% | |
| strided (model) | nothing (warm) | 41.2 | 1222 | 80% | 65% |
| strided (model) | 128 MB read → clean L2 | **34.7** | 1450 | **94%** | 55% |
| strided (model) | **fused_qk_norm_rope (chain)** | **60.5** | 832 | 54% | **96%** |
| contiguous | clean / chain | 33.5 / 61.7 | | 98% / 53% | |

- In isolation the kernel is at **94% MBU**. The strided view costs almost nothing (34.7 vs 33.5 µs).
- `fused_qk_norm_rope` rewrites q and k in place (~37.7 MB) and leaves them dirty in the 32 MB
  L2. The quant then pays ~26 µs of writeback. **This reproduces the model (60.5 vs 63.3 µs).**
- This is the same effect as remap after the post layernorm (`../moe_kernels/README.md`). The
  cost belongs to the producer (`qk_norm_rope`, which looks fast in the model: 59.6 µs ≈ 1.27 TB/s).
- **There is no kernel-level gain to get here.** The fix is fusion: quantize q inside
  `fused_qk_norm_rope`, which would also save the second pass over q. **Done**:
  `fused_qk_norm_rope(..., q_out, q_scale)` removes this kernel, ~62 µs/layer
  ([`../fusions/`](../fusions/README.md)).

## Reproduce

```bash
cd Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/q_fp8_quant
VENV=/path/to/venv DEVICE=3 bash run.sh        # < 1 min
```

`q_quant_bench.py` options:
- `--layout strided,contiguous`
- `--cache warm,clean,chain`

The model reference is `../data/model_kernels_m4096.csv` (op `attn`, kernel `scaled_fp8_quant`).

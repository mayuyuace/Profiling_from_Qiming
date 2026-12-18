## Decode summary (sheet `len_<C>`)

| Config | C | Steps | Active experts | Measured (ms/step) | Roofline (ms/step) | Overall eff | Proj. eff factor | attn | MoE GEMM | allreduce |
|---|---|---|---|---|---|---|---|---|---|---|
| BF16 TP1 | 54 | 70 | 67.2 | 43.08 | 38.47 | 89% | 0.8 | 87% | 97% | - |
| BF16 TP2 | 64 | 61 | 70.1 | 25.45 | 22.20 | 87% | 0.8 | 94% | 93% | 66% |
| BF16 TP4 | 70 | 56 | 74.5 | 16.53 | 13.22 | 80% | 0.7 | 88% | 90% | 77% |
| MXFP8 TP1 | 74 | 53 | 66.4 | 27.06 | 22.86 | 84% | 0.8 | 87% | 94% | - |
| MXFP8 TP2 | 70 | 56 | 62.1 | 15.87 | 11.99 | 76% | 0.7 | 85% | 88% | 65% |
| MXFP8 TP4 | 82 | 46 | 57.9 | 11.76 | 7.80 | 66% | 0.6 | 70% | 86% | 74% |

## Prefill summary (sheet `len_4096`)

| Config | Steps | Measured (ms/step) | Roofline (ms/step) | Overall eff | Overall eff w/o allreduce | attn | MoE GEMM | QKV+O | allreduce | FMHA MFU (3500 tok, ctx 0) |
|---|---|---|---|---|---|---|---|---|---|---|
| BF16 TP1 | 45 | 152.63 | 135.65 | 89% | 89% | 77% | 89% | 95% | - | 86% |
| BF16 TP2 | 54 | 132.80 | 110.05 | 83% | 87% | 74% | 89% | 91% | 73% | 87% |
| BF16 TP4 | 59 | 136.09 | 96.96 | 71% | 81% | 63% | 83% | 88% | 62% | 84% |
| MXFP8 TP1 | 62 | 102.76 | 93.25 | 91% | 91% | 67% | 88% | 90% | - | 70% |
| MXFP8 TP2 | 59 | 105.26 | 87.00 | 83% | 89% | 63% | 86% | 89% | 72% | 69% |
| MXFP8 TP4 | 69 | 118.17 | 84.33 | 71% | 85% | 55% | 83% | 82% | 62% | 65% |

## Per-config detail

### BF16 TP1

#### BF16 TP1 decode (C=54)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 16.00 | 37.1% | 13.95 | 87% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 15.34 | 35.6% | 14.88 | 97% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 7.62 | 17.7% | 7.47 | 98% |
| `qkv_proj` | QKV GEMM | 1.07 | 2.5% | 0.75 | 70% |
| `o_proj` | O GEMM | 0.84 | 2.0% | 0.60 | 71% |
| `compute_logits` | LM head GEMM | 0.53 | 1.2% | 0.47 | 87% |
| others | | 1.68 | 3.9% | 0.36 | 22% |
| **total** | | **43.08** | 100% | **38.47** | **89%** |

#### BF16 TP1 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 42.66 | 27.9% | 37.93 | 89% |
| `attn` | attention (FMHA + split-KV + KV write) | 33.15 | 21.7% | 25.68 | 77% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 23.23 | 15.2% | 20.57 | 89% |
| `qkv_proj` | QKV GEMM | 14.65 | 9.6% | 13.74 | 94% |
| `o_proj` | O GEMM | 11.48 | 7.5% | 11.00 | 96% |
| `remap_hidden_states` | MoE permute | 8.58 | 5.6% | 4.70 | 55% |
| `moe_gather` | MoE unpermute + reduce | 5.62 | 3.7% | 4.70 | 84% |
| `moe_act_func` | SiLU*mul | 5.01 | 3.3% | 5.29 | 106% |
| `qk_norm_rope` | q/k norm + RoPE | 2.82 | 1.8% | 5.33 | 189% |
| `post layernorm` | RMSNorm (+res) | 1.90 | 1.2% | 2.94 | 154% |
| `input_layernorm` | RMSNorm (+res) | 1.85 | 1.2% | 2.88 | 156% |
| others | | 1.68 | 1.1% | 0.89 | 53% |
| **total** | | **152.63** | 100% | **135.65** | **89%** |

### BF16 TP2

#### BF16 TP2 decode (C=64)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 8.80 | 34.6% | 8.27 | 94% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 8.48 | 33.3% | 7.82 | 92% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 4.10 | 16.1% | 3.94 | 96% |
| `comm_attn_all_reduce` | allreduce after attention | 0.56 | 2.2% | 0.37 | 66% |
| `comm_moe_final_all_reduce` | allreduce after MoE | 0.56 | 2.2% | 0.37 | 66% |
| `qkv_proj` | QKV GEMM | 0.51 | 2.0% | 0.38 | 75% |
| `o_proj` | O GEMM | 0.46 | 1.8% | 0.30 | 65% |
| `compute_logits` | LM head GEMM | 0.26 | 1.0% | 0.23 | 91% |
| others | | 1.72 | 6.8% | 0.52 | 30% |
| **total** | | **25.45** | 100% | **22.20** | **87%** |

#### BF16 TP2 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 23.97 | 18.1% | 21.32 | 89% |
| `comm_moe_final_all_reduce` | allreduce after MoE | 21.74 | 16.4% | 14.35 | 66% |
| `attn` | attention (FMHA + split-KV + KV write) | 18.27 | 13.8% | 13.45 | 74% |
| `comm_attn_all_reduce` | allreduce after attention | 17.53 | 13.2% | 14.35 | 82% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 14.28 | 10.7% | 12.64 | 89% |
| `remap_hidden_states` | MoE permute | 8.67 | 6.5% | 4.70 | 54% |
| `qkv_proj` | QKV GEMM | 7.55 | 5.7% | 6.87 | 91% |
| `o_proj` | O GEMM | 5.97 | 4.5% | 5.50 | 92% |
| `moe_gather` | MoE unpermute + reduce | 5.62 | 4.2% | 4.70 | 84% |
| `moe_act_func` | SiLU*mul | 2.35 | 1.8% | 2.65 | 112% |
| `post layernorm` | RMSNorm (+res) | 1.80 | 1.4% | 2.94 | 163% |
| `input_layernorm` | RMSNorm (+res) | 1.78 | 1.3% | 2.88 | 162% |
| others | | 3.26 | 2.5% | 3.71 | 114% |
| **total** | | **132.80** | 100% | **110.05** | **83%** |

### BF16 TP4

#### BF16 TP4 decode (C=70)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 5.15 | 31.2% | 4.52 | 88% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 4.73 | 28.6% | 4.17 | 88% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 2.28 | 13.8% | 2.13 | 93% |
| `comm_moe_final_all_reduce` | allreduce after MoE | 0.85 | 5.1% | 0.65 | 77% |
| `comm_attn_all_reduce` | allreduce after attention | 0.85 | 5.1% | 0.65 | 77% |
| `qkv_proj` | QKV GEMM | 0.37 | 2.3% | 0.19 | 51% |
| `comm_lm_head_all_gather` | LM head all-gather | 0.33 | 2.0% | 0.29 | 88% |
| `remap_hidden_states` | MoE permute | 0.28 | 1.7% | 0.08 | 29% |
| `o_proj` | O GEMM | 0.24 | 1.5% | 0.16 | 64% |
| `moe_gather` | MoE unpermute + reduce | 0.23 | 1.4% | 0.08 | 35% |
| `sample` | sampling (not modeled) | 0.22 | 1.3% | 0.00 | n/a |
| others | | 0.99 | 6.0% | 0.30 | 30% |
| **total** | | **16.53** | 100% | **13.22** | **80%** |

#### BF16 TP4 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `comm_moe_final_all_reduce` | allreduce after MoE | 42.43 | 31.2% | 21.59 | 51% |
| `comm_attn_all_reduce` | allreduce after attention | 27.59 | 20.3% | 21.59 | 78% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 15.84 | 11.6% | 13.01 | 82% |
| `attn` | attention (FMHA + split-KV + KV write) | 10.91 | 8.0% | 6.89 | 63% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 10.30 | 7.6% | 8.67 | 84% |
| `remap_hidden_states` | MoE permute | 8.52 | 6.3% | 4.70 | 55% |
| `moe_gather` | MoE unpermute + reduce | 5.63 | 4.1% | 4.70 | 84% |
| `qkv_proj` | QKV GEMM | 3.84 | 2.8% | 3.44 | 89% |
| `o_proj` | O GEMM | 3.15 | 2.3% | 2.75 | 87% |
| `post layernorm` | RMSNorm (+res) | 1.83 | 1.3% | 2.94 | 161% |
| `input_layernorm` | RMSNorm (+res) | 1.72 | 1.3% | 2.88 | 167% |
| others | | 4.32 | 3.2% | 3.79 | 88% |
| **total** | | **136.09** | 100% | **96.96** | **71%** |

### MXFP8 TP1

#### MXFP8 TP1 decode (C=74)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 11.13 | 41.1% | 9.63 | 87% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 8.10 | 29.9% | 7.62 | 94% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 4.07 | 15.0% | 3.86 | 95% |
| `o_proj` | O GEMM | 0.56 | 2.1% | 0.35 | 61% |
| `qkv_proj` | QKV GEMM | 0.53 | 1.9% | 0.41 | 78% |
| `compute_logits` | LM head GEMM | 0.51 | 1.9% | 0.47 | 92% |
| `remap_hidden_states` | MoE permute | 0.43 | 1.6% | 0.04 | 10% |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 0.30 | 1.1% | 0.14 | 48% |
| others | | 1.42 | 5.3% | 0.34 | 24% |
| **total** | | **27.06** | 100% | **22.86** | **84%** |

#### MXFP8 TP1 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 24.15 | 23.5% | 20.85 | 86% |
| `attn` | attention (FMHA + split-KV + KV write) | 23.73 | 23.1% | 15.79 | 67% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 14.91 | 14.5% | 13.36 | 90% |
| `o_proj` | O GEMM | 8.14 | 7.9% | 7.34 | 90% |
| `qkv_proj` | QKV GEMM | 7.76 | 7.6% | 7.02 | 90% |
| `moe_gather` | MoE unpermute + reduce | 5.63 | 5.5% | 4.70 | 84% |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 4.98 | 4.9% | 7.96 | 160% |
| `remap_hidden_states` | MoE permute | 3.84 | 3.7% | 2.42 | 63% |
| `qk_norm_rope` | q/k norm + RoPE | 3.11 | 3.0% | 5.33 | 172% |
| `post layernorm` | RMSNorm (+res) | 1.98 | 1.9% | 2.94 | 148% |
| `input_layernorm` | RMSNorm (+res) | 1.95 | 1.9% | 3.75 | 192% |
| others | | 2.57 | 2.5% | 1.78 | 69% |
| **total** | | **102.76** | 100% | **93.25** | **91%** |

### MXFP8 TP2

#### MXFP8 TP2 decode (C=70)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 5.34 | 33.6% | 4.56 | 85% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 4.17 | 26.3% | 3.60 | 86% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 2.02 | 12.7% | 1.86 | 92% |
| `comm_attn_all_reduce` | allreduce after attention | 0.61 | 3.8% | 0.39 | 64% |
| `comm_moe_final_all_reduce` | allreduce after MoE | 0.59 | 3.7% | 0.39 | 66% |
| `remap_hidden_states` | MoE permute | 0.39 | 2.5% | 0.04 | 11% |
| `o_proj` | O GEMM | 0.35 | 2.2% | 0.18 | 51% |
| `qkv_proj` | QKV GEMM | 0.34 | 2.2% | 0.20 | 59% |
| `compute_logits` | LM head GEMM | 0.27 | 1.7% | 0.23 | 88% |
| `sample` | sampling (not modeled) | 0.24 | 1.5% | 0.00 | n/a |
| `moe_gather` | MoE unpermute + reduce | 0.23 | 1.4% | 0.08 | 35% |
| `comm_lm_head_all_gather` | LM head all-gather | 0.23 | 1.4% | 0.19 | 84% |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 0.22 | 1.4% | 0.07 | 31% |
| `prepare_inputs` | input prep (not modeled) | 0.17 | 1.1% | 0.00 | n/a |
| others | | 0.71 | 4.5% | 0.20 | 29% |
| **total** | | **15.87** | 100% | **11.99** | **76%** |

#### MXFP8 TP2 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `comm_moe_final_all_reduce` | allreduce after MoE | 22.54 | 21.4% | 14.35 | 64% |
| `comm_attn_all_reduce` | allreduce after attention | 17.25 | 16.4% | 14.35 | 83% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 13.77 | 13.1% | 11.64 | 85% |
| `attn` | attention (FMHA + split-KV + KV write) | 12.35 | 11.7% | 7.79 | 63% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 10.62 | 10.1% | 9.27 | 87% |
| `moe_gather` | MoE unpermute + reduce | 5.61 | 5.3% | 4.70 | 84% |
| `qkv_proj` | QKV GEMM | 4.08 | 3.9% | 3.51 | 86% |
| `o_proj` | O GEMM | 3.98 | 3.8% | 3.70 | 93% |
| `remap_hidden_states` | MoE permute | 3.85 | 3.7% | 2.42 | 63% |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 2.97 | 2.8% | 3.98 | 134% |
| `input_layernorm` | RMSNorm (+res) | 2.27 | 2.2% | 3.75 | 165% |
| `post layernorm` | RMSNorm (+res) | 2.03 | 1.9% | 2.94 | 145% |
| others | | 3.95 | 3.7% | 4.61 | 117% |
| **total** | | **105.26** | 100% | **87.00** | **83%** |

### MXFP8 TP4

#### MXFP8 TP4 decode (C=82)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `attn` | attention (FMHA + split-KV + KV write) | 3.80 | 32.3% | 2.67 | 70% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 2.03 | 17.3% | 1.72 | 84% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 1.06 | 9.0% | 0.93 | 88% |
| `comm_moe_final_all_reduce` | allreduce after MoE | 0.96 | 8.2% | 0.71 | 74% |
| `comm_attn_all_reduce` | allreduce after attention | 0.96 | 8.1% | 0.71 | 75% |
| `remap_hidden_states` | MoE permute | 0.45 | 3.8% | 0.05 | 11% |
| `comm_lm_head_all_gather` | LM head all-gather | 0.40 | 3.4% | 0.34 | 85% |
| `qkv_proj` | QKV GEMM | 0.26 | 2.2% | 0.10 | 39% |
| `o_proj` | O GEMM | 0.25 | 2.2% | 0.10 | 38% |
| `sample` | sampling (not modeled) | 0.24 | 2.0% | 0.00 | n/a |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 0.17 | 1.5% | 0.04 | 23% |
| `prepare_inputs` | input prep (not modeled) | 0.17 | 1.4% | 0.00 | n/a |
| `gate` | router GEMM | 0.15 | 1.3% | 0.02 | 13% |
| `input_layernorm` | RMSNorm (+res) | 0.14 | 1.2% | 0.08 | 53% |
| `compute_logits` | LM head GEMM | 0.14 | 1.2% | 0.12 | 84% |
| `moe_gather` | MoE unpermute + reduce | 0.13 | 1.1% | 0.09 | 71% |
| `post layernorm` | RMSNorm (+res) | 0.12 | 1.0% | 0.06 | 50% |
| others | | 0.31 | 2.6% | 0.06 | 20% |
| **total** | | **11.76** | 100% | **7.80** | **66%** |

#### MXFP8 TP4 prefill (4096-token steps)

| Op | What | Measured (ms/step) | Share | Roofline (ms/step) | Eff |
|---|---|---|---|---|---|
| `comm_moe_final_all_reduce` | allreduce after MoE | 42.42 | 35.9% | 21.59 | 51% |
| `comm_attn_all_reduce` | allreduce after attention | 27.52 | 23.3% | 21.59 | 78% |
| `moe_gemm_1_cutlass_grouped_gemm_interface` | MoE gate+up GEMM | 9.04 | 7.7% | 7.03 | 78% |
| `moe_gemm_2_cutlass_grouped_gemm_interface` | MoE down GEMM | 8.04 | 6.8% | 7.22 | 90% |
| `attn` | attention (FMHA + split-KV + KV write) | 7.37 | 6.2% | 4.07 | 55% |
| `moe_gather` | MoE unpermute + reduce | 5.69 | 4.8% | 4.70 | 83% |
| `remap_hidden_states` | MoE permute | 3.84 | 3.2% | 2.42 | 63% |
| `o_proj` | O GEMM | 2.31 | 2.0% | 1.88 | 81% |
| `input_layernorm` | RMSNorm (+res) | 2.11 | 1.8% | 3.75 | 178% |
| `qkv_proj` | QKV GEMM | 2.10 | 1.8% | 1.75 | 84% |
| `post layernorm` | RMSNorm (+res) | 1.84 | 1.6% | 2.94 | 160% |
| `moe_gemm_2_quant_act_xpu` | SiLU*mul + MXFP8 quant | 1.73 | 1.5% | 1.99 | 115% |
| others | | 4.14 | 3.5% | 3.38 | 82% |
| **total** | | **118.17** | 100% | **84.33** | **71%** |


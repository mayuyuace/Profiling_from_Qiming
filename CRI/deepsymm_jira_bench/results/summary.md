## Linear: three-way (M=4096 global tokens)

b2b = back-to-back GPU time per call (model-like, launch overhead hidden); sync = per-call latency with ranks aligned before each call (includes host launch). Max over ranks. Positive % = faster than the baseline.

| TP | dtype | op | vllm b2b | ds_ref b2b | ds_fused b2b (default) | best ds_fused b2b (cfg) | fused vs vllm | fused vs ref | best vs vllm | vllm sync | ds_ref sync | ds_fused sync |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | AG+GEMM (qkv_proj) | 0.324 | 0.328 | 0.252 | 0.252 (ag_slice_4mb) | +22.2% | +23.2% | +22.3% | 0.496 | 0.539 | 0.561 |
| 2 | bf16 | GEMM+RS (o_proj) | 0.308 | 0.313 | 0.332 | 0.252 (cross_upi_push) | -7.8% | -6.1% | +18.1% | 0.409 | 0.538 | 0.512 |
| 2 | mxfp8 | AG+GEMM (qkv_proj) | 0.279 | 0.412 | 0.286 | 0.272 (ag_slice_4mb) | -2.4% | +30.6% | +2.6% | 0.441 | 0.759 | 0.650 |
| 2 | mxfp8 | GEMM+RS (o_proj) | 0.268 | 0.400 | 0.312 | 0.292 (cross_upi_push) | -16.6% | +22.0% | -9.1% | 0.388 | 0.714 | 0.635 |
| 4 | bf16 | AG+GEMM (qkv_proj) | 0.329 | 0.333 | 0.312 | 0.291 (cross_upi_push) | +5.2% | +6.4% | +11.6% | 0.546 | 0.576 | 0.670 |
| 4 | bf16 | GEMM+RS (o_proj) | 0.326 | 0.332 | 0.412 | 0.298 (cross_upi_push) | -26.5% | -24.2% | +8.5% | 0.466 | 0.552 | 0.635 |
| 4 | mxfp8 | AG+GEMM (qkv_proj) | 0.312 | 0.479 | 0.419 | 0.412 (ag_slice_2mb) | -34.3% | +12.5% | -32.1% | 0.526 | 0.810 | 0.792 |
| 4 | mxfp8 | GEMM+RS (o_proj) | 0.314 | 0.410 | 0.408 | 0.406 (slice_16mb) | -30.0% | +0.6% | -29.5% | 0.488 | 0.725 | 0.788 |

### MXFP8 breakdown (b2b ms): vLLM non-fused with block-major vs row-major A scale, kernel-only DeepSymm (pre-quantized input), quant cost

| TP | op | vllm | vllm_rm | ds_ref_kernel | ds_fused_kernel (default) | quant_only |
|---|---|---|---|---|---|---|
| 2 | ag | 0.279 | 0.278 | 0.349 | 0.243 | 0.017 |
| 2 | rs | 0.268 | 0.268 | 0.320 | 0.266 | 0.019 |
| 4 | ag | 0.312 | 0.312 | 0.410 | 0.369 | 0.016 |
| 4 | rs | 0.314 | 0.313 | 0.335 | 0.372 | 0.016 |

### DeepSymm fused env sweep (ds_fused b2b ms)

| TP | dtype | op | default | ag_slice_1mb | ag_slice_2mb | ag_slice_4mb | cross_upi_pull | cross_upi_push | slice_16mb |
|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | ag | 0.252 | 0.442 | 0.293 | 0.252 | 0.275 | 0.273 | 0.281 |
| 2 | bf16 | rs | 0.332 | 0.743 | 0.434 | 0.282 | 0.336 | 0.252 | 0.333 |
| 2 | mxfp8 | ag | 0.286 | 0.285 | 0.290 | 0.272 | 0.308 | 0.320 | 0.285 |
| 2 | mxfp8 | rs | 0.312 | 0.315 | 0.310 | 0.313 | 0.324 | 0.292 | 0.311 |
| 4 | bf16 | ag | 0.312 | 0.312 | 0.314 | 0.314 | 0.314 | 0.291 | 0.314 |
| 4 | bf16 | rs | 0.412 | 0.434 | 0.412 | 0.430 | 0.348 | 0.298 | 0.416 |
| 4 | mxfp8 | ag | 0.419 | 0.418 | 0.412 | 0.416 | 0.484 | 0.494 | 0.416 |
| 4 | mxfp8 | rs | 0.408 | 0.421 | 0.411 | 0.420 | 0.522 | 0.495 | 0.406 |

### GEMM only (single device, b2b / sync ms)

| TP | dtype | op | M | N | K | kernel | b2b | sync median |
|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | gemm_ag | 2048 | 2560 | 2048 | F.linear(vllm) | 0.0773 | 0.1408 |
| 2 | bf16 | gemm_ag | 2048 | 2560 | 2048 | torch.mm(deepsymm) | 0.0776 | 0.1321 |
| 2 | bf16 | gemm_ag | 4096 | 2560 | 2048 | F.linear(vllm) | 0.1552 | 0.2139 |
| 2 | bf16 | gemm_ag | 4096 | 2560 | 2048 | torch.mm(deepsymm) | 0.1554 | 0.2062 |
| 2 | bf16 | gemm_rs | 2048 | 2048 | 2048 | F.linear(vllm) | 0.0629 | 0.1234 |
| 2 | bf16 | gemm_rs | 2048 | 2048 | 2048 | torch.mm(deepsymm) | 0.0626 | 0.1139 |
| 2 | bf16 | gemm_rs | 4096 | 2048 | 2048 | F.linear(vllm) | 0.1244 | 0.1839 |
| 2 | bf16 | gemm_rs | 4096 | 2048 | 2048 | torch.mm(deepsymm) | 0.1243 | 0.1743 |
| 2 | mxfp8 | gemm_ag | 2048 | 2560 | 2048 | fp8_gemm_rowmajor_scale | 0.0419 | 0.0940 |
| 2 | mxfp8 | gemm_ag | 2048 | 2560 | 2048 | fp8_gemm_blockmajor_scale | 0.0444 | 0.1221 |
| 2 | mxfp8 | gemm_ag | 2048 | 2560 | 2048 | aten_scaled_mm_v2 | 0.0458 | 0.1993 |
| 2 | mxfp8 | gemm_ag | 4096 | 2560 | 2048 | fp8_gemm_rowmajor_scale | 0.0814 | 0.1298 |
| 2 | mxfp8 | gemm_ag | 4096 | 2560 | 2048 | fp8_gemm_blockmajor_scale | 0.0848 | 0.1414 |
| 2 | mxfp8 | gemm_ag | 4096 | 2560 | 2048 | aten_scaled_mm_v2 | 0.0847 | 0.2048 |
| 2 | mxfp8 | gemm_rs | 2048 | 2048 | 2048 | fp8_gemm_rowmajor_scale | 0.0343 | 0.0884 |
| 2 | mxfp8 | gemm_rs | 2048 | 2048 | 2048 | fp8_gemm_blockmajor_scale | 0.0359 | 0.1140 |
| 2 | mxfp8 | gemm_rs | 2048 | 2048 | 2048 | aten_scaled_mm_v2 | 0.0438 | 0.2019 |
| 2 | mxfp8 | gemm_rs | 4096 | 2048 | 2048 | fp8_gemm_rowmajor_scale | 0.0640 | 0.1125 |
| 2 | mxfp8 | gemm_rs | 4096 | 2048 | 2048 | fp8_gemm_blockmajor_scale | 0.0670 | 0.1289 |
| 2 | mxfp8 | gemm_rs | 4096 | 2048 | 2048 | aten_scaled_mm_v2 | 0.0671 | 0.1979 |
| 4 | bf16 | gemm_ag | 1024 | 1280 | 2048 | F.linear(vllm) | 0.0244 | 0.1253 |
| 4 | bf16 | gemm_ag | 1024 | 1280 | 2048 | torch.mm(deepsymm) | 0.0387 | 0.1221 |
| 4 | bf16 | gemm_ag | 4096 | 1280 | 2048 | F.linear(vllm) | 0.0804 | 0.2290 |
| 4 | bf16 | gemm_ag | 4096 | 1280 | 2048 | torch.mm(deepsymm) | 0.0793 | 0.2110 |
| 4 | bf16 | gemm_rs | 1024 | 2048 | 1024 | F.linear(vllm) | 0.0424 | 0.2328 |
| 4 | bf16 | gemm_rs | 1024 | 2048 | 1024 | torch.mm(deepsymm) | 0.0394 | 0.2149 |
| 4 | bf16 | gemm_rs | 4096 | 2048 | 1024 | F.linear(vllm) | 0.0662 | 0.2282 |
| 4 | bf16 | gemm_rs | 4096 | 2048 | 1024 | torch.mm(deepsymm) | 0.0675 | 0.2123 |
| 4 | mxfp8 | gemm_ag | 1024 | 1280 | 2048 | fp8_gemm_rowmajor_scale | 0.0167 | 0.1020 |
| 4 | mxfp8 | gemm_ag | 1024 | 1280 | 2048 | fp8_gemm_blockmajor_scale | 0.0238 | 0.1209 |
| 4 | mxfp8 | gemm_ag | 1024 | 1280 | 2048 | aten_scaled_mm_v2 | 0.0433 | 0.1992 |
| 4 | mxfp8 | gemm_ag | 4096 | 1280 | 2048 | fp8_gemm_rowmajor_scale | 0.0431 | 0.1015 |
| 4 | mxfp8 | gemm_ag | 4096 | 1280 | 2048 | fp8_gemm_blockmajor_scale | 0.0455 | 0.1409 |
| 4 | mxfp8 | gemm_ag | 4096 | 1280 | 2048 | aten_scaled_mm_v2 | 0.0464 | 0.1966 |
| 4 | mxfp8 | gemm_rs | 1024 | 2048 | 1024 | fp8_gemm_rowmajor_scale | 0.0164 | 0.0961 |
| 4 | mxfp8 | gemm_rs | 1024 | 2048 | 1024 | fp8_gemm_blockmajor_scale | 0.0244 | 0.1234 |
| 4 | mxfp8 | gemm_rs | 1024 | 2048 | 1024 | aten_scaled_mm_v2 | 0.0425 | 0.1971 |
| 4 | mxfp8 | gemm_rs | 4096 | 2048 | 1024 | fp8_gemm_rowmajor_scale | 0.0368 | 0.0956 |
| 4 | mxfp8 | gemm_rs | 4096 | 2048 | 1024 | fp8_gemm_blockmajor_scale | 0.0387 | 0.1161 |
| 4 | mxfp8 | gemm_rs | 4096 | 2048 | 1024 | aten_scaled_mm_v2 | 0.0427 | 0.1911 |

## MoE (DeepSymm tests, unmodified; per-iteration max over ranks, median, ms)

ref = XCCL all_gather / reduce_scatter + local (un)permute, which is also the only non-DeepSymm way vLLM could do this step (vLLM has no non-fused eager-SP MoE path).


### dispatch (AG+permute): fused per config (ref / collective-only in first columns)

| TP | dtype | ref | collective only | default | d_pullwg128__c_pullwg96 | d_pullwg16__c_pullwg16 | d_pullwg256__c_pullwg128 | d_pullwg32__c_pullwg32 | d_pullwg96__c_pullwg64 | d_push__c_push | d_pushst__c_pushwg | d_pushwg32__c_pushst | d_staged__c_staged | best |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | 0.354 | 0.160 | 0.300 (+15.4%) | 0.338 (+4.8%) | 0.427 (-20.5%) | 0.389 (-9.7%) | 0.304 (+14.2%) | 0.311 (+12.3%) | 0.257 (+27.5%) | 0.256 (+27.8%) | 0.366 (-3.2%) | 0.238 (+32.9%) | d_staged__c_staged 0.238 |
| 2 | mxfp8 | 0.205 | 0.156 | 0.187 (+8.8%) | 0.184 (+10.2%) | 0.401 (-95.6%) | 0.197 (+3.9%) | 0.224 (-9.3%) | 0.184 (+10.2%) | 0.240 (-17.1%) | 0.240 (-17.1%) | 0.241 (-17.6%) | 0.208 (-1.5%) | d_pullwg128__c_pullwg96 0.184 |
| 4 | bf16 | 0.444 | 0.246 | 0.369 (+16.9%) | 0.438 (+1.4%) | 0.487 (-9.6%) | 0.597 (-34.3%) | 0.394 (+11.3%) | 0.401 (+9.7%) | 0.381 (+14.2%) | 0.382 (+14.1%) | 0.384 (+13.7%) | 0.315 (+29.1%) | d_staged__c_staged 0.315 |
| 4 | mxfp8 | 0.250 | 0.245 | 0.245 (+2.0%) | 0.298 (-19.4%) | 0.447 (-78.8%) | 0.408 (-63.2%) | 0.269 (-7.6%) | 0.268 (-7.0%) | 0.349 (-39.6%) | 0.348 (-39.2%) | 0.348 (-39.2%) | 0.463 (-85.0%) | default 0.245 |

### combine (unpermute+RS, BF16): fused per config (ref / collective-only in first columns)

| TP | dtype | ref | collective only | default | d_pullwg128__c_pullwg96 | d_pullwg16__c_pullwg16 | d_pullwg256__c_pullwg128 | d_pullwg32__c_pullwg32 | d_pullwg96__c_pullwg64 | d_push__c_push | d_pushst__c_pushwg | d_pushwg32__c_pushst | d_staged__c_staged | best |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 2 | bf16 | 0.331 | 0.175 | 0.480 (-45.0%) | 0.292 (+11.8%) | 0.921 (-178.2%) | 0.273 (+17.5%) | 0.480 (-45.0%) | 0.293 (+11.5%) | 0.371 (-12.1%) | 0.369 (-11.5%) | 0.368 (-11.2%) | 0.272 (+17.8%) | d_staged__c_staged 0.272 |
| 2 | mxfp8 | 0.332 | 0.176 | 0.481 (-44.9%) | 0.294 (+11.4%) | 0.920 (-177.1%) | 0.274 (+17.5%) | 0.480 (-44.6%) | 0.293 (+11.7%) | 0.372 (-12.2%) | 0.372 (-12.0%) | 0.371 (-11.7%) | 0.272 (+18.1%) | d_staged__c_staged 0.272 |
| 4 | bf16 | 0.421 | 0.264 | 0.525 (-24.7%) | 0.331 (+21.4%) | 1.006 (-139.0%) | 0.353 (+16.2%) | 0.526 (-24.9%) | 0.331 (+21.4%) | 0.333 (+21.0%) | 0.330 (+21.6%) | 0.332 (+21.1%) | 0.341 (+19.0%) | d_pushst__c_pushwg 0.330 |
| 4 | mxfp8 | 0.422 | 0.264 | 0.524 (-24.2%) | 0.333 (+21.0%) | 1.009 (-139.2%) | 0.354 (+16.1%) | 0.525 (-24.5%) | 0.334 (+20.8%) | 0.345 (+18.1%) | 0.346 (+18.0%) | 0.345 (+18.1%) | 0.366 (+13.1%) | d_pullwg128__c_pullwg96 0.333 |

## MoE three-way, whole routed-MoE layer and stages (bench_moe3.py, b2b ms)

Env columns only affect DeepSymm (bf16 configs also set FUSION_RING_DISPATCH=0 except `default`).


### TP2 bf16

| path | default | c_staged | c_pullwg96 | c_push |
|---|---|---|---|---|
| full/vllm_tp | 1.510 | 1.509 | 1.513 | 1.512 |
| full/vllm_tp_xcclAR | 1.507 | 1.512 | 1.511 | 1.510 |
| full/vllm_sp_bf16ag | 1.520 | 1.532 | 1.534 | 1.528 |
| full/vllm_sp_q8ag | 1.523 | 1.532 | 1.530 | 1.526 |
| full/ds_ref | 1.564 | 1.564 | 1.565 | 1.564 |
| full/ds_fused | 1.677 | 1.408 | 1.431 | 1.506 |
| dispatch/vllm_tp(quant+remap, no comm) | 0.176 | 0.177 | 0.176 | 0.176 |
| dispatch/vllm_sp_bf16ag(AG+quant+remap) | 0.388 | 0.409 | 0.405 | 0.389 |
| dispatch/vllm_sp_q8ag(quant+AG+remap) | 0.386 | 0.408 | 0.406 | 0.389 |
| dispatch/ds_ref(quant+AG+permute) | 0.354 | 0.367 | 0.360 | 0.365 |
| dispatch/ds_fused(quant+fused) | 0.300 | 0.239 | 0.239 | 0.240 |
| experts/XpuFusedMoe(incl remap+gather) | 1.138 | 1.139 | 1.139 | 1.138 |
| experts/grouped_gemm(ds layout) | 0.865 | 0.865 | 0.864 | 0.865 |
| combine/vllm_tp(gather+AR) | 0.498 | 0.497 | 0.500 | 0.498 |
| combine/vllm_tp(gather+xcclAR) | 0.499 | 0.497 | 0.501 | 0.499 |
| combine/vllm_sp(gather+RS) | 0.328 | 0.327 | 0.330 | 0.328 |
| combine/ds_ref(unpermute+RS) | 0.326 | 0.328 | 0.327 | 0.326 |
| combine/ds_fused | 0.476 | 0.269 | 0.292 | 0.368 |
| piece/AR_only | 0.350 | 0.357 | 0.350 | 0.350 |
| piece/xcclAR_only | 0.351 | 0.351 | 0.350 | 0.350 |
| piece/RS_only | 0.174 | 0.173 | 0.174 | 0.174 |
| piece/AG_bf16_only | 0.161 | 0.162 | 0.162 | 0.162 |
| piece/remap_only | 0.176 | 0.176 | 0.176 | 0.176 |
| piece/moe_gather_only | 0.133 | 0.132 | 0.133 | 0.133 |
| piece/quant_full | 0.001 | 0.001 | 0.001 | 0.002 |
| piece/quant_local | 0.001 | 0.002 | 0.002 | 0.001 |

### TP2 mxfp8

| path | default | c_staged | c_pullwg96 | c_push |
|---|---|---|---|---|
| full/vllm_tp | 1.158 | 1.155 | 1.157 | 1.156 |
| full/vllm_tp_xcclAR | 1.158 | 1.156 | 1.156 | 1.156 |
| full/vllm_sp_bf16ag | 1.153 | 1.161 | 1.155 | 1.159 |
| full/vllm_sp_q8ag | 1.070 | 1.066 | 1.068 | 1.066 |
| full/ds_ref | 1.173 | 1.172 | 1.173 | 1.173 |
| full/ds_fused | 1.314 | 1.110 | 1.128 | 1.203 |
| dispatch/vllm_tp(quant+remap, no comm) | 0.132 | 0.132 | 0.132 | 0.133 |
| dispatch/vllm_sp_bf16ag(AG+quant+remap) | 0.352 | 0.365 | 0.349 | 0.363 |
| dispatch/vllm_sp_q8ag(quant+AG+remap) | 0.253 | 0.267 | 0.260 | 0.263 |
| dispatch/ds_ref(quant+AG+permute) | 0.233 | 0.245 | 0.243 | 0.246 |
| dispatch/ds_fused(quant+fused) | 0.201 | 0.201 | 0.201 | 0.201 |
| experts/XpuFusedMoe(incl remap+gather) | 0.760 | 0.761 | 0.760 | 0.760 |
| experts/grouped_gemm(ds layout) | 0.613 | 0.612 | 0.613 | 0.613 |
| combine/vllm_tp(gather+AR) | 0.498 | 0.499 | 0.496 | 0.498 |
| combine/vllm_tp(gather+xcclAR) | 0.498 | 0.499 | 0.497 | 0.499 |
| combine/vllm_sp(gather+RS) | 0.327 | 0.328 | 0.327 | 0.330 |
| combine/ds_ref(unpermute+RS) | 0.324 | 0.327 | 0.327 | 0.326 |
| combine/ds_fused | 0.476 | 0.269 | 0.291 | 0.366 |
| piece/AR_only | 0.352 | 0.355 | 0.351 | 0.352 |
| piece/xcclAR_only | 0.351 | 0.350 | 0.352 | 0.351 |
| piece/RS_only | 0.174 | 0.174 | 0.174 | 0.174 |
| piece/AG_bf16_only | 0.161 | 0.162 | 0.162 | 0.162 |
| piece/remap_only | 0.104 | 0.104 | 0.104 | 0.104 |
| piece/moe_gather_only | 0.133 | 0.133 | 0.133 | 0.133 |
| piece/quant_full | 0.019 | 0.019 | 0.019 | 0.019 |
| piece/quant_local | 0.017 | 0.017 | 0.018 | 0.016 |

### TP4 bf16

| path | default | c_staged | c_pullwg96 | c_push |
|---|---|---|---|---|
| full/vllm_tp | 1.424 | 1.424 | 1.426 | 1.427 |
| full/vllm_tp_xcclAR | 1.424 | 1.423 | 1.428 | 1.427 |
| full/vllm_sp_bf16ag | 1.456 | 1.456 | 1.455 | 1.454 |
| full/vllm_sp_q8ag | 1.453 | 1.454 | 1.456 | 1.454 |
| full/ds_ref | 1.465 | 1.466 | 1.466 | 1.470 |
| full/ds_fused | 1.510 | 1.291 | 1.277 | 1.272 |
| dispatch/vllm_tp(quant+remap, no comm) | 0.177 | 0.178 | 0.177 | 0.177 |
| dispatch/vllm_sp_bf16ag(AG+quant+remap) | 0.477 | 0.477 | 0.479 | 0.478 |
| dispatch/vllm_sp_q8ag(quant+AG+remap) | 0.477 | 0.476 | 0.477 | 0.479 |
| dispatch/ds_ref(quant+AG+permute) | 0.445 | 0.448 | 0.449 | 0.454 |
| dispatch/ds_fused(quant+fused) | 0.364 | 0.331 | 0.320 | 0.323 |
| experts/XpuFusedMoe(incl remap+gather) | 0.897 | 0.896 | 0.896 | 0.895 |
| experts/grouped_gemm(ds layout) | 0.582 | 0.582 | 0.582 | 0.582 |
| combine/vllm_tp(gather+AR) | 0.664 | 0.662 | 0.665 | 0.664 |
| combine/vllm_tp(gather+xcclAR) | 0.663 | 0.662 | 0.664 | 0.663 |
| combine/vllm_sp(gather+RS) | 0.416 | 0.416 | 0.417 | 0.417 |
| combine/ds_ref(unpermute+RS) | 0.416 | 0.418 | 0.417 | 0.417 |
| combine/ds_fused | 0.522 | 0.338 | 0.332 | 0.327 |
| piece/AR_only | 0.513 | 0.515 | 0.514 | 0.516 |
| piece/xcclAR_only | 0.514 | 0.512 | 0.514 | 0.513 |
| piece/RS_only | 0.262 | 0.261 | 0.261 | 0.262 |
| piece/AG_bf16_only | 0.249 | 0.248 | 0.249 | 0.250 |
| piece/remap_only | 0.176 | 0.178 | 0.177 | 0.177 |
| piece/moe_gather_only | 0.133 | 0.133 | 0.133 | 0.134 |
| piece/quant_full | 0.002 | 0.002 | 0.002 | 0.002 |
| piece/quant_local | 0.002 | 0.002 | 0.002 | 0.002 |

### TP4 mxfp8

| path | default | c_staged | c_pullwg96 | c_push |
|---|---|---|---|---|
| full/vllm_tp | 1.172 | 1.166 | 1.166 | 1.167 |
| full/vllm_tp_xcclAR | 1.169 | 1.168 | 1.169 | 1.170 |
| full/vllm_sp_bf16ag | 1.187 | 1.187 | 1.188 | 1.186 |
| full/vllm_sp_q8ag | 1.055 | 1.060 | 1.057 | 1.062 |
| full/ds_ref | 1.123 | 1.116 | 1.117 | 1.116 |
| full/ds_fused | 1.226 | 1.049 | 1.036 | 1.034 |
| dispatch/vllm_tp(quant+remap, no comm) | 0.132 | 0.133 | 0.132 | 0.133 |
| dispatch/vllm_sp_bf16ag(AG+quant+remap) | 0.429 | 0.401 | 0.433 | 0.426 |
| dispatch/vllm_sp_q8ag(quant+AG+remap) | 0.291 | 0.284 | 0.286 | 0.302 |
| dispatch/ds_ref(quant+AG+permute) | 0.260 | 0.264 | 0.260 | 0.261 |
| dispatch/ds_fused(quant+fused) | 0.247 | 0.251 | 0.249 | 0.248 |
| experts/XpuFusedMoe(incl remap+gather) | 0.619 | 0.620 | 0.619 | 0.617 |
| experts/grouped_gemm(ds layout) | 0.425 | 0.425 | 0.425 | 0.425 |
| combine/vllm_tp(gather+AR) | 0.663 | 0.662 | 0.662 | 0.663 |
| combine/vllm_tp(gather+xcclAR) | 0.663 | 0.663 | 0.663 | 0.663 |
| combine/vllm_sp(gather+RS) | 0.417 | 0.417 | 0.416 | 0.416 |
| combine/ds_ref(unpermute+RS) | 0.417 | 0.418 | 0.416 | 0.415 |
| combine/ds_fused | 0.521 | 0.336 | 0.331 | 0.323 |
| piece/AR_only | 0.513 | 0.518 | 0.513 | 0.512 |
| piece/xcclAR_only | 0.512 | 0.511 | 0.512 | 0.511 |
| piece/RS_only | 0.262 | 0.261 | 0.261 | 0.261 |
| piece/AG_bf16_only | 0.249 | 0.248 | 0.248 | 0.248 |
| piece/remap_only | 0.104 | 0.105 | 0.105 | 0.104 |
| piece/moe_gather_only | 0.133 | 0.133 | 0.133 | 0.133 |
| piece/quant_full | 0.019 | 0.019 | 0.019 | 0.019 |
| piece/quant_local | 0.017 | 0.017 | 0.017 | 0.017 |

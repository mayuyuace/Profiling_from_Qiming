# Dense mxfp8 GEMMs (qkv_proj, o_proj) of Qwen3-30B-A3B on CRI SKU1 — oneDNN repro

Two dense GEMMs of the model run at only **55–65% of the fp8 peak** at m=4096. Every call goes to
oneDNN `jit:gemm:any`. The same problem reproduces in **benchdnn**, so it can be handed to the
oneDNN team as is.

## Environment

| | |
|---|---|
| GPU | CRI SKU1 `0x674c`, 2500 MHz, L2 32 MB; peak fp8 1310 TFLOPS, bf16 655 TFLOPS, HBM 1536 GB/s (LMProj `CRI_160G`) |
| driver | Level-Zero `1.18.41070`, intel-cri-gpu-drivers 2675-ac3-2026-10-20 |
| oneDNN | `ab72ddd7d29a3fc71b8e008fefaa374827deefa4` ("xe: gemm: jit: fix narrowing in cache_fill kernel", 2026-11-27), the commit vllm-xpu-kernels builds for CRI |
| caller | vllm-xpu-kernels `0.1.dev779+g6405e5642` → `torch.ops._xpu_C.fp8_gemm` ← vllm `XPUMxFp8LinearKernel.apply_weights` |

## The call (ONEDNN_VERBOSE from the served model and from `gemm_bench.py`)

```
matmul,jit:gemm:any,undef,src:f8_e4m3::blocked:ab::f0 wei:f8_e4m3::blocked:ba::f0 dst:bf16::blocked:ab::f0,
  attr-scratchpad:user attr-scales:src0:3:e8m0:1x32+wei:3:e8m0:32x1,,4096x2048:2048x5120     # qkv_proj
  ...                                                              ,,4096x4096:4096x2048     # o_proj
```

benchdnn equivalent:
```bash
benchdnn --mode=P --matmul --engine=gpu --dt=f8_e4m3:f8_e4m3:bf16 --stag=ab --wtag=ba --dtag=ab \
  --attr-scales=src:per_ocic:e8m0:1x32+wei:per_ocic:e8m0:32x1 4096x2048:2048x5120   # qkv_proj
benchdnn --mode=P --matmul --engine=gpu --dt=f8_e4m3:f8_e4m3:bf16 --stag=ab --wtag=ba --dtag=ab \
  --attr-scales=src:per_ocic:e8m0:1x32+wei:per_ocic:e8m0:32x1 4096x4096:4096x2048   # o_proj
```

## Results (device 3, idle; `results/benchdnn.log`, `results/gemm_bench.log`)

MFU is computed against the 1310 TFLOPS fp8 peak; TFLOPS is computed from the avg time.

| | qkv_proj 4096×2048×5120 (85.9 GFLOP) | o_proj 4096×4096×2048 (68.7 GFLOP) |
|---|---|---|
| **in model** (5328 calls) | **111.8 µs, 768 TF, 59%** | **87.7 µs, 783 TF, 60%** |
| torch `fp8_gemm`, warm / clean L2 | 110.5 / 111.5 µs, 59% | 72.7 / 82.3 µs, 72% / 64% |
| benchdnn mxfp8 (model call) | 119.8 µs, 717 TF, **55%** | 81.8 µs, 841 TF, **64%** |
| benchdnn mxfp8 `--cold-cache=all` | 122.0 µs, 704 TF | 83.7 µs, 821 TF |
| benchdnn fp8 **without** mx scales | 119.1 µs, 721 TF | 79.7 µs, 862 TF |
| benchdnn mxfp8, **`--wtag=ab`** | **479.9 µs, 179 TF (4.0× slower)** | **300.8 µs, 228 TF (3.7× slower)** |
| benchdnn bf16 (`--wtag=ba`) | 188.3 µs, 456 TF, 70% of bf16 peak | 145.3 µs, 473 TF, 72% of bf16 peak |

M sweep (benchdnn mxfp8, `--wtag=ba`, avg TFLOPS / MFU):

| M | 1024 | 2048 | **4096** | 8192 | 16384 |
|---|---|---|---|---|---|
| K=2048, N=5120 (qkv) | 600 / 46% | 740 / 56% | **716 / 55%** | 767 / 59% | 814 / 62% |
| K=4096, N=2048 (o_proj) | 655 / 50% | 818 / 62% | **852 / 65%** | 869 / 66% | 853 / 65% |
| large: 8192×4096×8192 / 16384×8192×8192 | | | | 857 / 65% | 836 / 64% |

`gemm_bench.py` (torch, warm) also shows qkv at **M=2048 846 TF vs M=4096 777 TF**. Doubling M
makes the kernel 2.2× slower.

## Observations to report to oneDNN

1. **The fp8 (e4m3) `jit:gemm` peaks at ~65% of the fp8 XMX peak, even on large shapes**
   (836–869 TF on 8192×4096×8192 and 16384×8192×8192). bf16 on the same shapes and layout reaches
   70–72% of the bf16 peak. fp8 is therefore only 1.6–1.8× faster than bf16 instead of ~2×.
2. **qkv_proj (K=2048, N=5120) is lower still: 55% at M=4096.** It dips below M=2048 in the torch
   run and stays below o_proj at every M. A small K (2048, i.e. 64 mx blocks) seems to be a weak
   spot.
3. **The mx (e8m0, 1×32 / 32×1) scales cost almost nothing** (0–3% vs plain fp8), so the gap is
   in the fp8 GEMM itself.
4. **`wtag=ab` (N-contiguous weights) is a 3.7–4.0× performance cliff** for mxfp8. vLLM avoids it
   by keeping `ba` (the default). However, `VLLM_XPU_FORCE_AB_LAYOUT_WEIGHT=1` /
   `VLLM_XPU_USE_PREFERRED_WEIGHT_LAYOUT` would hit it.
5. Cache state matters only a little for these shapes: benchdnn cold vs warm differs by 2–3%. In
   the model, o_proj (87.7 µs) is slower than isolated (73–82 µs) because its input quant kernel
   runs right before it and leaves dirty lines in L2 (see `../q_fp8_quant/README.md` for the
   same effect).

What would help the model: qkv_proj and o_proj at 75% MFU would save ~2.1 ms per 103 ms m=4096
step (~2%).

## Reproduce

```bash
cd Profiling_from_Qiming/CRI/Qwen3-30B-A3B/SKU1/mxfp8_gemm
VENV=/path/to/venv BENCHDNN=/path/to/benchdnn DEVICE=3 bash run.sh
```

- `gemm_bench.py`: the model's call through torch (`fp8_gemm`, row-major A scales, `ba`
  weights), warm or clean L2, an M sweep, and a comparison with the in-model per-call times.
  Run with `ONEDNN_VERBOSE=1` to see the primitive.
- `run_benchdnn.sh`: every benchdnn line above. benchdnn is built from the same oneDNN commit:
  ```bash
  git clone https://github.com/uxlfoundation/oneDNN && cd oneDNN && git checkout ab72ddd7d29a3fc71b8e008fefaa374827deefa4
  pip install --prefix /opt/tbb tbb tbb-devel          # GPU-only tests still need TBB
  cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=icx -DCMAKE_CXX_COMPILER=icpx \
        -DONEDNN_CPU_RUNTIME=NONE -DONEDNN_GPU_RUNTIME=DPCPP -DONEDNN_BUILD_TESTS=ON -DONEDNN_BUILD_GRAPH=OFF \
        -DTBB_DIR=/opt/tbb/lib/cmake/tbb
  ninja -C build benchdnn                              # build/tests/benchdnn/benchdnn
  export LD_LIBRARY_PATH=/opt/tbb/lib:$LD_LIBRARY_PATH
  ```
- Make sure the card is idle (`../tools/gemm_probe.py`, ~365–375 TFLOPS bf16 on an idle SKU1).

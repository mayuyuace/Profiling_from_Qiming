#!/bin/bash
# Reproduce the two dense mxfp8 GEMMs of Qwen3-30B-A3B (m=4096) with benchdnn,
# exactly as vllm-xpu-kernels calls oneDNN (ONEDNN_VERBOSE of the served model):
#   matmul jit:gemm:any  src f8_e4m3 ab  wei f8_e4m3 ba  dst bf16 ab
#   scales src0:per_ocic:e8m0:1x32 + wei:per_ocic:e8m0:32x1
# plus the controls used in README.md (no scales, wei ab, bf16, cold cache, M sweep).
#
#   BENCHDNN=/path/to/benchdnn DEVICE=3 bash run_benchdnn.sh
#
# benchdnn: oneDNN ab72ddd7d29a3fc71b8e008fefaa374827deefa4 (the commit
# vllm-xpu-kernels builds for CRI), built with
#   cmake -DONEDNN_CPU_RUNTIME=NONE -DONEDNN_GPU_RUNTIME=DPCPP -DONEDNN_BUILD_TESTS=ON \
#         -DONEDNN_BUILD_GRAPH=OFF -DTBB_DIR=<tbb>/lib/cmake/tbb   (GPU-only tests need TBB)
#   ninja benchdnn
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCHDNN=${BENCHDNN:?set BENCHDNN to the benchdnn binary}
DEVICE=${DEVICE:-0}
OUT=${OUT:-$HERE/results/benchdnn.log}
mkdir -p "$(dirname "$OUT")"

MX="--attr-scales=src:per_ocic:e8m0:1x32+wei:per_ocic:e8m0:32x1"
F8="--dt=f8_e4m3:f8_e4m3:bf16 --stag=ab --wtag=ba --dtag=ab"
QKV=4096x2048:2048x5120
OPROJ=4096x4096:4096x2048

run() {
  # prints: problem | min us | min TFLOPS | avg us | avg TFLOPS
  ZE_AFFINITY_MASK=$DEVICE "$BENCHDNN" --mode=P --matmul --engine=gpu "$@" 2>&1 \
    | awk -F, '/^perf,gpu,/ {printf "%-120s min %8.1f us %5.0f TF | avg %8.1f us %5.0f TF\n", $5, $8*1000, $9/1000, $10*1000, $11/1000}'
}

{
echo "# model call (mxfp8, wei ba)"
run $F8 $MX $QKV
run $F8 $MX $OPROJ
echo "# same, cold cache"
run --cold-cache=all $F8 $MX $QKV
run --cold-cache=all $F8 $MX $OPROJ
echo "# no mx scales (plain fp8)"
run $F8 $QKV
run $F8 $OPROJ
echo "# weights N-contiguous (wtag=ab)"
run --dt=f8_e4m3:f8_e4m3:bf16 --stag=ab --wtag=ab --dtag=ab $MX $QKV
run --dt=f8_e4m3:f8_e4m3:bf16 --stag=ab --wtag=ab --dtag=ab $MX $OPROJ
echo "# bf16 reference"
run --dt=bf16:bf16:bf16 --stag=ab --wtag=ba --dtag=ab $QKV
run --dt=bf16:bf16:bf16 --stag=ab --wtag=ba --dtag=ab $OPROJ
echo "# M sweep (mxfp8, wei ba)"
for m in 1024 2048 4096 8192 16384; do
  run $F8 $MX ${m}x2048:2048x5120
  run $F8 $MX ${m}x4096:4096x2048
done
echo "# large square-ish shapes (upper bound of jit:gemm fp8)"
run $F8 $MX 8192x4096:4096x8192
run $F8 $MX 16384x8192:8192x8192
} | tee "$OUT"

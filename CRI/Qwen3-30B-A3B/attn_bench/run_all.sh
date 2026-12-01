#!/bin/bash
# Replay the attention of all six configs (bf16 / mxfp8 x TP 1/2/4) on ONE XPU,
# at the decode batch and at m=4096, and compare with LMProj's per-step
# projection of the same requests (plus the in-model kernels for reference).
# Run inside the qiming container (login shell so oneAPI/oneCCL are set up):
#   docker exec qiming bash -lc 'bash <this dir>/run_all.sh'
# Inputs (steps.csv, kernel_vs_projection.xlsx) come from vllm-xpu
# tools/profiler/kernel_bench/<quant>/tp<N>/ (run_all.sh there).

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KB=${KB:-/mnt/disk1/qiming/vllm-xpu/tools/profiler/kernel_bench}
OUT=${OUT:-$HERE/logs}
DEVICE=${DEVICE:-0}
source /mnt/disk1/qiming/my_envs/qiming_2969/bin/activate
mkdir -p "$OUT"

# quant tp decode_batch (= max_concurrency in kernel_bench client.sh)
for cfg in "bf16 1 52" "bf16 2 62" "bf16 4 68" "mxfp8 1 72" "mxfp8 2 74" "mxfp8 4 72"; do
  set -- $cfg; q=$1; tp=$2; dm=$3
  # Prefer the profiled run's own per-step requests (server_kernels TRACE).
  steps="$KB/$q/tp$tp/steps_kernels.csv"
  [ -s "$steps" ] || steps="$KB/$q/tp$tp/steps.csv"
  for m in $dm 4096; do
    ZE_AFFINITY_MASK=$DEVICE python "$HERE/attn_bench.py" --quant $q --tp $tp --m $m \
      --steps-csv "$steps" \
      --lmproj-csv-dir "$KB/$q/tp$tp/lmproj_csv" \
      --compare-xlsx "$KB/$q/tp$tp/kernel_vs_projection.xlsx" --per-step \
      > "$OUT/${q}_tp${tp}_m${m}.log" 2>&1
    echo "$q tp$tp m$m rc=$?"
  done
done

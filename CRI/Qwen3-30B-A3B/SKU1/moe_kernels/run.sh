#!/bin/bash
# MoE remap / silu_and_mul_mxfp8_quant / moe_gather repro (real routing, step 1555).
#   VENV=/path/to/venv DEVICE=3 bash run.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVICE=${DEVICE:-0}
if [ -n "${VENV:-}" ]; then source "$VENV/bin/activate"; fi
mkdir -p "$HERE/results"
python "$HERE/../tools/gemm_probe.py" | tee "$HERE/results/gemm_probe.log"
python "$HERE/moe_kernels_bench.py" --device "$DEVICE" --csv-out "$HERE/results/moe_kernels.csv" 2>&1 \
  | grep -v "USDT\|^W12" | tee "$HERE/results/moe_kernels.log"
# remap: which model-vs-bench difference matters (output alloc / idle gaps / memory held)
for o in "--fresh-alloc" "--gap-ms 2" "--hold-gib 130"; do
  echo "### remap $o"
  python "$HERE/moe_kernels_bench.py" --device "$DEVICE" --parts remap --assign random \
      --cache warm,clean,chain $o 2>&1 | grep -E "^(==|assign|model|random)"
done 2>&1 | tee "$HERE/results/remap_ablation.log"

#!/bin/bash
# mxfp8 GEMM repro: torch (same call as the model) + benchdnn (for oneDNN).
#   VENV=/path/to/venv BENCHDNN=/path/to/benchdnn DEVICE=3 bash run.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVICE=${DEVICE:-0}
if [ -n "${VENV:-}" ]; then source "$VENV/bin/activate"; fi
mkdir -p "$HERE/results"
python "$HERE/../tools/gemm_probe.py" | tee "$HERE/results/gemm_probe.log"
python "$HERE/gemm_bench.py" --device "$DEVICE" --m 1024,2048,4096,8192 2>&1 \
  | grep -v "USDT\|^W12" | tee "$HERE/results/gemm_bench.log"
if [ -n "${BENCHDNN:-}" ]; then
  DEVICE=$DEVICE bash "$HERE/run_benchdnn.sh"
else
  echo "BENCHDNN not set: skipping run_benchdnn.sh"
fi

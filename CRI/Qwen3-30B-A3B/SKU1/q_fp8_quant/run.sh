#!/bin/bash
# Attention query fp8 quant repro.   VENV=/path/to/venv DEVICE=3 bash run.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVICE=${DEVICE:-0}
if [ -n "${VENV:-}" ]; then source "$VENV/bin/activate"; fi
mkdir -p "$HERE/results"
python "$HERE/../tools/gemm_probe.py" | tee "$HERE/results/gemm_probe.log"
python "$HERE/q_quant_bench.py" --device "$DEVICE" 2>&1 | grep -v "USDT\|^W12" | tee "$HERE/results/q_quant.log"

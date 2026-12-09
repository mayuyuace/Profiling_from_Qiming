#!/bin/bash
# Reproduce the m=4096 fp8 attention numbers (Qwen3-30B-A3B, mxfp8, TP=1, SKU1).
# Needs a python env with torch-xpu, vllm and vllm_xpu_kernels; in a container
# run under `bash -l` (oneAPI runtime). Set VENV to activate one.
#
#   DEVICE=3 bash run.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVICE=${DEVICE:-0}
if [ -n "${VENV:-}" ]; then source "$VENV/bin/activate"; fi
mkdir -p "$HERE/results"

# 1. the card must be idle (~365+ TFLOPS, stable) -- pick DEVICE accordingly
python "$HERE/gemm_probe.py" | tee "$HERE/results/gemm_probe_before.log"

# 2. replay all 110 m=4096 steps, per-kernel TFLOPS / BW / MFU / MBU
python "$HERE/attn_mfu_bench.py" --device "$DEVICE" --per-step \
    --csv-out "$HERE/results/m4096_mfu.csv" 2>&1 \
    | grep -v "USDT\|^W12" | tee "$HERE/results/m4096_mfu.log"

# 3. the card stayed idle during the run
python "$HERE/gemm_probe.py" | tee "$HERE/results/gemm_probe_after.log"

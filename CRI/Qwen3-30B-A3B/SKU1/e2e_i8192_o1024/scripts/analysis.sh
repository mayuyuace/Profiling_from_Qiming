#!/bin/bash
# Same pipeline as ../mxfp8/analysis.sh, for one concurrency of this task (TP=1).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

logs="${OUT_DIR}"
# vllm-xpu checkout with patches/vllm-xpu_kernels_profiling_v3.patch applied.
VLLM_XPU=${VLLM_XPU:?set VLLM_XPU to the patched vllm-xpu checkout}
profiler_path="${VLLM_XPU}/tools/profiler"

python3 ${profiler_path}/parse_step_trace.py ${logs}/run_step.log -o ${logs}/steps.csv
python3 ${profiler_path}/parse_step_trace.py ${logs}/run_kernels.log \
    -o ${logs}/steps_kernels.csv || true
python3 ${profiler_path}/parse_rows_per_expert.py ${logs}/run_kernels.log \
    --out-dir ${logs}/rows_per_expert || true
step_csv=${logs}/steps.csv
if [ -s ${logs}/steps_kernels.csv ] && [ "$(wc -l < ${logs}/steps_kernels.csv)" -gt 1 ]; then
    step_csv=${logs}/steps_kernels.csv
fi
python3 ${profiler_path}/parse_per_kernel_profiling.py ${logs}/run_kernels.log
# Only count lines after the measure gate opened (skip startup dummy runs and
# the client warmup requests); zeros are skipped as well.
awk '/^\[Profile\] gate opened/ { gated = 1 }
     !gated { next }
     $1 == "activated_experts" && $2 > 0 {
        n++; s += $2; if (n == 1 || $2 < lo) lo = $2; if ($2 > hi) hi = $2 }
     $1 == "activated_experts" && $2 == 0 { z++ }
     END { if (!n) { print "No nonzero activated_experts entries found."; exit }
           printf "count: %d\nskipped_zero: %d\nmin: %.1f\nmax: %.1f\naverage: %.4f\n", n, z, lo, hi, s / n }' \
    ${logs}/run_kernels.log > ${logs}/avg_activated_experts.log || true
act_flag=()
if grep -q "^average:" ${logs}/avg_activated_experts.log; then
    act_flag=(--measured-activated-experts-log ${logs}/avg_activated_experts.log
              --measured-activated-experts-len "${CONC}")
fi

python3 ${profiler_path}/compare_with_projection.py \
    ${logs}/kernel_stats/run_kernels.xlsx \
    --lmproj-csv-dir ${logs}/lmproj_csv \
    --step-csv ${step_csv} \
    --generate-lmproj-csv --force-lmproj-csv \
    --lmproj-tp 1 \
    "${act_flag[@]}" \
    --lmproj-quant mxfp8 --lmproj-fp8-attention --lmproj-kv-cache-quant fp8 \
    -o ${logs}/kernel_vs_projection.xlsx

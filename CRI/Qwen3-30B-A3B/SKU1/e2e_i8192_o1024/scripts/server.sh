#!/bin/bash
# MODE=perf    : graph mode, the exact server from question.txt (aiperf numbers).
# MODE=step    : same + --enforce-eager + TRACE (per-step timing/scheduler trace).
# MODE=kernels : same + --enforce-eager + per-kernel profiling.
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
rm -f "${GATE_FILE}"
MODE=${MODE:?MODE (perf|step|kernels) not set}

case "${MODE}" in
    perf)
        exec env "${SERVER_ENV[@]}" python3 -m vllm.entrypoints.openai.api_server \
            "${SERVER_ARGS[@]}" > "${OUT_DIR}/run_perf.log" 2>&1
        ;;
    step)
        exec env "${SERVER_ENV[@]}" \
            TRACE=1 TRACE_SYNC=0 VLLM_XPU_KERNEL_PROFILE_GATE_FILE="${GATE_FILE}" \
            python3 -m vllm.entrypoints.openai.api_server \
            "${SERVER_ARGS[@]}" --enforce-eager > "${OUT_DIR}/run_step.log" 2>&1
        ;;
    kernels)
        # TRACE logs this run's own steps; DUMP_ROWS_PER_EXPERT logs MoE routing;
        # activated experts are printed at decode batch size == CONC.
        exec env "${SERVER_ENV[@]}" \
            TRACE=1 TRACE_SYNC=0 VLLM_XPU_FUSED_MOE_DUMP_ROWS_PER_EXPERT=1 \
            VLLM_XPU_KERNEL_PROFILE=1 VLLM_XPU_KERNEL_PROFILE_GATE_FILE="${GATE_FILE}" \
            VLLM_XPU_KERNEL_PROFILE_SKIP_STEPS=${KERNEL_PROFILE_SKIP_STEPS:-0} \
            VLLM_XPU_KERNEL_PROFILE_MAX_STEPS=${KERNEL_PROFILE_MAX_STEPS:-240} \
            VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=${CONC} \
            python3 -m vllm.entrypoints.openai.api_server \
            "${SERVER_ARGS[@]}" --enforce-eager > "${OUT_DIR}/run_kernels.log" 2>&1
        ;;
    *) echo "unknown MODE=${MODE}" >&2; exit 1 ;;
esac

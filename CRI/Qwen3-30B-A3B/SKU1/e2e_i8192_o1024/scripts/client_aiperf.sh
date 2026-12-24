#!/bin/bash
# aiperf command from question.txt. Artifacts go to $OUT_DIR/aiperf_<MODE>/.
#
# perf: the command as-is (aiperf runs its own 2 warmup requests).
# step/kernels: the same 2 warmup requests are sent as a separate aiperf run,
# (2 in flight, as aiperf's warmup does), then $GATE_FILE is created so the
# server only traces/profiles the measured requests, run with no warmup phase.
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
MODE=${MODE:-perf}

run_aiperf() {
    local conc=$1 request_count=$2 out=$3
    shift 3
    aiperf profile \
      --model "${MODEL}" \
      --tokenizer "${MODEL}" --tokenizer-trust-remote-code \
      --url "http://127.0.0.1:${PORT}" --endpoint-type completions --streaming --use-server-token-count \
      --prompt-corpus coding --isl "${ISL}" --isl-stddev 0 --osl "${OSL}" --osl-stddev 0 \
      --extra-inputs 'ignore_eos:true' "min_tokens:${OSL}" 'temperature:0' \
      --concurrency "${conc}" --prefill-concurrency 1 --request-count "${request_count}" \
      "$@" \
      --random-seed 42 --no-gpu-telemetry --ui none \
      --output-artifact-dir "${out}"
}

if [ "${MODE}" = "perf" ]; then
    run_aiperf "${CONC}" "${REQ}" "${OUT_DIR}/aiperf_${MODE}/${RUN_NAME}" \
        --warmup-request-count 2 --warmup-concurrency "${CONC}" --warmup-prefill-concurrency 1
else
    rm -f "${GATE_FILE}"
    run_aiperf 2 2 "${OUT_DIR}/aiperf_${MODE}/warmup"
    touch "${GATE_FILE}"
    run_aiperf "${CONC}" "${REQ}" "${OUT_DIR}/aiperf_${MODE}/${RUN_NAME}"
fi

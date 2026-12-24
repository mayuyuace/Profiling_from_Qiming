#!/bin/bash
# Qwen3-30B-A3B MXFP8, TP1, ISL 8192 / OSL 1024, concurrency 2/8/32/128.
# For every (concurrency, mode) the server is restarted:
#   perf    : graph-mode server + aiperf            -> end-to-end perf
#   step    : eager + TRACE server + aiperf         -> per-step timing
#   kernels : eager + kernel-profile server + aiperf -> per-kernel breakdown
# then analysis.sh per concurrency. Results: results/c<N>/.
#
# Usage (inside the qiming container, venv activated):
#   bash run.sh
#   CONCS="2 8" MODES="perf" bash run.sh
#   SKIP_ANALYSIS=1 bash run.sh

set -u
BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT=${PORT:-8231}
read -r -a CONCS <<< "${CONCS:-2 8 32 128}"
read -r -a MODES <<< "${MODES:-perf step kernels}"
SERVER_START_TIMEOUT=${SERVER_START_TIMEOUT:-3600}
PORT_FREE_TIMEOUT=${PORT_FREE_TIMEOUT:-300}
SERVER_PID=""

port_in_use() {
    (exec 3<>"/dev/tcp/127.0.0.1/${PORT}") 2>/dev/null
}

wait_for_port_free() {
    local waited=0
    while port_in_use; do
        if [ "${waited}" -ge "${PORT_FREE_TIMEOUT}" ]; then
            echo "[run] port ${PORT} still busy after ${PORT_FREE_TIMEOUT}s:"
            pgrep -af "api_server.*--port ${PORT}" || true
            return 1
        fi
        sleep 3
        waited=$((waited + 3))
    done
}

wait_for_server_ready() {
    local waited=0
    while true; do
        kill -0 "${SERVER_PID}" 2>/dev/null || { echo "[run] server exited"; return 1; }
        curl -s -o /dev/null "http://127.0.0.1:${PORT}/health" && return 0
        if [ "${waited}" -ge "${SERVER_START_TIMEOUT}" ]; then
            echo "[run] server start timeout"
            return 1
        fi
        sleep 5
        waited=$((waited + 5))
    done
}

stop_server() {
    [ -n "${SERVER_PID}" ] || return 0
    kill -TERM -- "-${SERVER_PID}" 2>/dev/null
    for _ in $(seq 1 10); do
        kill -0 "${SERVER_PID}" 2>/dev/null || break
        sleep 2
    done
    kill -0 "${SERVER_PID}" 2>/dev/null && kill -KILL -- "-${SERVER_PID}" 2>/dev/null
    SERVER_PID=""
}

trap 'echo "[run] interrupted"; stop_server; exit 130' INT TERM

run_one() {
    export CONC="$1" MODE="$2"
    local out="${BASE_DIR}/results/c${CONC}"
    mkdir -p "${out}"
    echo "=============================================================="
    echo "[run] c=${CONC} mode=${MODE} -> ${out}"
    echo "=============================================================="
    wait_for_port_free || exit 1

    setsid bash "${BASE_DIR}/server.sh" &
    SERVER_PID=$!
    if wait_for_server_ready; then
        bash "${BASE_DIR}/client_aiperf.sh" 2>&1 | tee "${out}/client_${MODE}.log"
    else
        echo "[run] skip client for c=${CONC} mode=${MODE}"
    fi
    stop_server
    wait_for_port_free || exit 1
}

for c in "${CONCS[@]}"; do
    for m in "${MODES[@]}"; do
        run_one "${c}" "${m}"
    done
done

if [ "${SKIP_ANALYSIS:-0}" != "1" ]; then
    for c in "${CONCS[@]}"; do
        echo "[run] analysis c=${c}"
        CONC="${c}" bash "${BASE_DIR}/analysis.sh" || echo "[run] analysis failed: c=${c}"
    done
fi
echo "[run] done"

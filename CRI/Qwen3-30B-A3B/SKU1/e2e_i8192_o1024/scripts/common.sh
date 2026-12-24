#!/bin/bash
# Shared config (SKU1): Qwen3-30B-A3B MXFP8, single card, ISL 8192 / OSL 1024.
# Source this from server.sh / client_aiperf.sh / analysis.sh.

TASK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODEL=${MODEL:-intel-ai/Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound}
PORT=${PORT:-8231}
ISL=${ISL:-8192}
OSL=${OSL:-1024}

# CONC must be set by the caller (2 / 8 / 32 / 128); requests = 5 x concurrency.
CONC=${CONC:?CONC (concurrency) not set}
REQ=${REQ:-$((CONC * 5))}

RUN_NAME="sku1_qwen3_30b_a3b_mxfp8_tp1_i${ISL}_o${OSL}_c${CONC}_n${REQ}"
OUT_DIR=${OUT_DIR:-"${TASK_DIR}/results/c${CONC}"}
mkdir -p "${OUT_DIR}"
# Created by client_aiperf.sh after the warmup requests; step/kernels servers
# only trace/profile once it exists.
GATE_FILE="${OUT_DIR}/.measure_gate"

export ZE_AFFINITY_MASK=${ZE_AFFINITY_MASK:-6}
export no_proxy=${no_proxy:-.intel.com,intel.com,localhost,127.0.0.1,0.0.0.0}

# Exactly the server flags from question.txt (graph mode).
SERVER_ARGS=(
    --model "${MODEL}"
    --host 0.0.0.0 --port "${PORT}" --trust-remote-code
    --gpu-memory-utilization 0.85 --max-model-len 10240
    --max-num-batched-tokens 10240 --max-num-seqs 128
    --attention-backend XPU_ATTN
    --kv-cache-dtype fp8
    --block-size 64 --no-enable-prefix-caching --no-enable-log-requests
)
SERVER_ENV=(
    VLLM_PLUGINS=""
    VLLM_USE_V2_MODEL_RUNNER=1
    VLLM_XPU_SUPPORT_FP8_QUERY=1
    VLLM_USE_BREAKABLE_CUDAGRAPH=1 VLLM_XPU_ENABLE_XPU_GRAPH=1
    VLLM_XPU_USE_CUSTOM_MODEL=1
)

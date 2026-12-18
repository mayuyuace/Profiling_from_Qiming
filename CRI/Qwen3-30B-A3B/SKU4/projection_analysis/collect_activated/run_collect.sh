#!/bin/bash
# Collect decode-phase activated experts for Qwen3-30B-A3B (proj_vs.md concurrencies).
# Run inside the container:
#   docker exec -it qiming bash -l
#   cd /mnt/disk1/qiming/ && source uv_envs/qiming_3484/bin/activate && export *_proxy ...
#   bash <this dir>/run_collect.sh
# Only MoE calls with num_rows == concurrency (full pure-decode steps) are printed.
# Subset: CASES="bf16:1:54 mxfp8:4:82" bash run_collect.sh

set -u
OUT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/logs
mkdir -p "$OUT"
PORT=${PORT:-8311}
export ZE_AFFINITY_MASK=${ZE_AFFINITY_MASK:-0,1,2,3}
read -r -a CASES <<< "${CASES:-bf16:1:54 bf16:2:64 bf16:4:70 mxfp8:1:74 mxfp8:2:70 mxfp8:4:82}"
SERVER_PID=""

stop_server() {
    [ -n "$SERVER_PID" ] || return 0
    kill -TERM -- "-$SERVER_PID" 2>/dev/null
    for _ in $(seq 1 15); do kill -0 "$SERVER_PID" 2>/dev/null || break; sleep 2; done
    kill -KILL -- "-$SERVER_PID" 2>/dev/null
    SERVER_PID=""
    while (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; do sleep 3; done
}
trap 'stop_server; exit 130' INT TERM

start_server() {  # quant tp conc log
    local quant=$1 tp=$2 conc=$3 log=$4 model
    local args=(--port "$PORT" --host 0.0.0.0 --trust-remote-code --gpu-memory-util=${GPU_UTIL:-0.9}
        --no-enable-prefix-caching --max-num-batched-tokens=4096 --max-model-len=8192
        --block-size 64 --max-num-seqs 128 --attention-backend XPU_ATTN --enforce-eager)
    local envs=(VLLM_XPU_USE_CUSTOM_MODEL=1 VLLM_USE_V2_MODEL_RUNNER=1 VLLM_ALLOW_LONG_MAX_MODEL_LEN=1
        VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS_NUM_ROWS=$conc)
    if [ "$quant" = mxfp8 ]; then
        model=intel-ai/Qwen3-30B-A3B-Instruct-2507-MXFP8-FP8ATTN-CT-AutoRound
        args+=(--kv-cache-dtype fp8); envs+=(VLLM_XPU_SUPPORT_FP8_QUERY=1)
    else
        model=Qwen/Qwen3-30B-A3B
    fi
    if [ "$tp" -gt 1 ]; then
        args+=(-tp "$tp" --enable-eager-sp --eager-sp-threshold 512)
        # model_run.txt: fuse-gemm-comms everywhere except MXFP8 TP4
        if ! { [ "$quant" = mxfp8 ] && [ "$tp" = 4 ]; }; then args+=(--enable-eager-sp-fuse-gemm-comms); fi
    fi
    [ "$tp" = 4 ] && envs+=(FUSION_RING_COMBINE=push)
    setsid env "${envs[@]}" python3 -m vllm.entrypoints.openai.api_server --model "$model" "${args[@]}" > "$log" 2>&1 &
    SERVER_PID=$!
    MODEL=$model
}

for c in "${CASES[@]}"; do
    IFS=: read -r quant tp conc <<< "$c"
    tag=${quant}_tp${tp}_c${conc}
    log=$OUT/$tag.server.log
    echo "[collect] $tag"
    start_server "$quant" "$tp" "$conc" "$log"
    ok=0
    for _ in $(seq 1 720); do
        kill -0 "$SERVER_PID" 2>/dev/null || break
        curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && { ok=1; break; }
        sleep 5
    done
    if [ $ok = 1 ]; then
        python3 -m vllm.entrypoints.cli.main bench serve --model "$MODEL" --ready-check-timeout-sec 1 \
            --temperature=0 --num-warmups 0 --dataset-name random --random-input-len=3500 \
            --random-output-len=1500 --ignore-eos --port=$PORT --host 0.0.0.0 --request-rate inf \
            --backend vllm --trust-remote-code --max-concurrency "$conc" --num-prompts $((2 * conc)) \
            > "$OUT/$tag.client.log" 2>&1
    else
        echo "[collect] $tag server failed, see $log"
    fi
    stop_server
    bash "$(dirname "${BASH_SOURCE[0]}")/summarize.sh" "$log" | tee "$OUT/$tag.avg_activated_experts.log"
done

#!/bin/bash
# Linear AG+GEMM (qkv_proj) / GEMM+RS (o_proj): vllm vs deepsymm ref vs deepsymm fused,
# M=4096 global tokens, TP2/TP4, BF16/MXFP8, sweeping DeepSymm async-TP env vars.
# Usage (inside container): bash run_linear.sh
source "$(dirname "$0")/env.sh"
cd "$BENCH_DIR"
mkdir -p logs results
OUT=results/linear.jsonl
: > "$OUT"

# name|env assignments (space separated). Only the DeepSymm fused path reads these;
# vllm / ds_ref are re-measured every run and double as repeat samples.
CONFIGS=(
  "default|"
  "ag_slice_1mb|ASYNC_TP_AG_SLICE_MB=1 ASYNC_TP_RS_SLICE_MB=1"
  "ag_slice_2mb|ASYNC_TP_AG_SLICE_MB=2 ASYNC_TP_RS_SLICE_MB=2"
  "ag_slice_4mb|ASYNC_TP_AG_SLICE_MB=4 ASYNC_TP_RS_SLICE_MB=4"
  "slice_16mb|ASYNC_TP_AG_SLICE_MB=16 ASYNC_TP_RS_SLICE_MB=16"
  "cross_upi_push|ASYNC_TP_CROSS_UPI_AG=1 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push"
  "cross_upi_pull|ASYNC_TP_CROSS_UPI_AG=1 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=pull"
  "native|ASYNC_TP_IMPL=native"
)

port=29900
for tp in 2 4; do
  for dtype in bf16 mxfp8; do
    for cfg in "${CONFIGS[@]}"; do
      name=${cfg%%|*}; envs=${cfg#*|}
      # ASYNC_TP_IMPL=native only has non-scaled (BF16) native ops.
      if [[ $name == native && $dtype == mxfp8 ]]; then continue; fi
      extra=""
      [[ $name == default ]] && extra="--gemm-only"
      port=$((port + 1))
      log=logs/linear_${dtype}_tp${tp}_${name}.log
      echo "=== tp=$tp dtype=$dtype cfg=$name env=[$envs] ==="
      env $envs MASTER_PORT=$port timeout 900 mpirun --allow-run-as-root -n $tp \
        -x MASTER_PORT $(for e in $envs; do echo -n "-x ${e%%=*} "; done) \
        python -u bench_linear.py --dtype $dtype --tag $name --out $OUT $extra \
        > "$log" 2>&1
      echo "rc=$? -> $log"
    done
  done
done

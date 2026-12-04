#!/bin/bash
# Re-measure default vs. the best linear env combination found by run_linear.sh,
# 3 independent process launches each, plus one profiled run for the Jira.
source "$(dirname "$0")/env.sh"
cd "$BENCH_DIR"
mkdir -p logs results
OUT=results/linear_validate.jsonl
: > "$OUT"

BEST_TP2="ASYNC_TP_AG_SLICE_MB=4 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push"
BEST_TP4_BF16="ASYNC_TP_CROSS_UPI_AG=1 ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push"
BEST_TP4_RS_ONLY="ASYNC_TP_CROSS_UPI_RS=1 ASYNC_TP_CROSS_UPI_RING_MODE=push"

port=29950
run() {  # tp dtype name envs [extra]
  local tp=$1 dtype=$2 name=$3 envs=$4 extra=$5
  port=$((port + 1))
  env $envs MASTER_PORT=$port timeout 900 mpirun --allow-run-as-root -n $tp -x MASTER_PORT \
    $(for e in $envs; do echo -n "-x ${e%%=*} "; done) \
    python -u bench_linear.py --dtype $dtype --tag $name --out $OUT $extra \
    > logs/validate_${dtype}_tp${tp}_${name}.log 2>&1
  echo "tp=$tp $dtype $name rc=$?"
}

for rep in 1 2 3; do
  for dtype in bf16 mxfp8; do
    run 2 $dtype default "" ""
    run 2 $dtype best_tp2 "$BEST_TP2" ""
    run 4 $dtype default "" ""
    run 4 $dtype cross_upi_push "$BEST_TP4_BF16" ""
    run 4 $dtype cross_upi_rs_push "$BEST_TP4_RS_ONLY" ""
  done
done

# Kineto traces for the Jira (vllm / ds_ref / ds_fused, default env).
OUT=results/profile_runs.jsonl
for tp in 2 4; do
  for dtype in bf16 mxfp8; do
    run $tp $dtype profile "" "--profile --rounds 1"
  done
done

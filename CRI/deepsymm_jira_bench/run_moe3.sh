#!/bin/bash
# Full routed-MoE layer: vllm TP / vllm SP (built from vLLM kernels) / DeepSymm ref / DeepSymm fused.
source "$(dirname "$0")/env.sh"
cd "$BENCH_DIR"
mkdir -p logs results
OUT=results/moe3.jsonl
: > "$OUT"

port=30100
run() {  # tp dtype name envs
  local tp=$1 dtype=$2 name=$3 envs=$4
  port=$((port + 1))
  env $envs MASTER_PORT=$port timeout 1500 mpirun --allow-run-as-root -n $tp -x MASTER_PORT \
    $(for e in $envs; do echo -n "-x ${e%%=*} "; done) \
    python -u bench_moe3.py --dtype $dtype --tag $name --out $OUT --rounds 3 \
    > logs/moe3_${dtype}_tp${tp}_${name}.log 2>&1
  echo "tp=$tp $dtype $name rc=$?"
}

for tp in 2 4; do
  for dtype in bf16 mxfp8; do
    d=""
    [[ $dtype == bf16 ]] && d="FUSION_RING_DISPATCH=0"
    run $tp $dtype default ""
    run $tp $dtype c_staged "$d FUSION_RING_COMBINE=0"
    run $tp $dtype c_pullwg96 "$d RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96"
    run $tp $dtype c_push "$d FUSION_RING_COMBINE=push"
  done
done

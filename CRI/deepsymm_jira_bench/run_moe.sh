#!/bin/bash
# MoE dispatch (AG+permute) / combine (unpermute+RS) for Qwen3-30B-A3B, 4096 global tokens.
# Runs the UNMODIFIED DeepSymm tests with env sweeps:
#   mxfp8: tests/test_symm_buffer_with_scale.py --scheme mxfp8 (MXFP8+E8M0 dispatch, BF16 combine)
#   bf16 : tests/test_symm_buffer_fusion_perf.py SYMM_DTYPE=bfloat16
# Usage (inside container): bash run_moe.sh
source "$(dirname "$0")/env.sh"
cd "$BENCH_DIR"
mkdir -p logs results

# Each config varies the dispatch knob and the combine knob at the same time;
# dispatch and combine are separate kernels, so they are read independently.
# CRI defaults: dispatch pull, AGP pull max WG 56; combine pull, RSU pull max WG 48.
CONFIGS=(
  "default|"
  "d_push__c_push|FUSION_RING_DISPATCH=push FUSION_RING_COMBINE=push"
  "d_staged__c_staged|FUSION_RING_DISPATCH=0 FUSION_RING_COMBINE=0"
  "d_pullwg16__c_pullwg16|RING_ALLGATHER_PERMUTE_PULL_MAX_WG=16 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=16"
  "d_pullwg32__c_pullwg32|RING_ALLGATHER_PERMUTE_PULL_MAX_WG=32 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=32"
  "d_pullwg96__c_pullwg64|RING_ALLGATHER_PERMUTE_PULL_MAX_WG=96 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=64"
  "d_pullwg128__c_pullwg96|RING_ALLGATHER_PERMUTE_PULL_MAX_WG=128 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=96"
  "d_pullwg256__c_pullwg128|RING_ALLGATHER_PERMUTE_PULL_MAX_WG=256 RING_REDUCE_SCATTER_UNPERMUTE_PULL_MAX_WG=128"
  "d_pushwg32__c_pushst|FUSION_RING_DISPATCH=push RING_ALLGATHER_PERMUTE_PUSH_MAX_WG=32 FUSION_RING_COMBINE=push MOE_TP_PUSH_STORE=st"
  "d_pushst__c_pushwg|FUSION_RING_DISPATCH=push MOE_TP_PUSH_STORE=st FUSION_RING_COMBINE=push RING_REDUCE_SCATTER_UNPERMUTE_PUSH_NUM_WG=32"
)

TESTS=$DEEPSYMM_DIR/tests
for tp in 2 4; do
  tok=$((4096 / tp))
  for dtype in mxfp8 bf16; do
    for cfg in "${CONFIGS[@]}"; do
      name=${cfg%%|*}; envs=${cfg#*|}
      log=logs/moe_${dtype}_tp${tp}_${name}.log
      common="SYMM_TOKENS_PER_RANK=$tok SYMM_HIDDEN_SIZE=2048 SYMM_TOPK=8 SYMM_NUM_EXPERTS=128 SYMM_LOOP=60 SYMM_WARMUP=20"
      echo "=== tp=$tp dtype=$dtype cfg=$name env=[$envs] ==="
      if [[ $dtype == mxfp8 ]]; then
        cmd="python -u $TESTS/test_symm_buffer_with_scale.py --scheme mxfp8"
      else
        cmd="python -u $TESTS/test_symm_buffer_fusion_perf.py"
        common="$common SYMM_DTYPE=bfloat16"
      fi
      (cd "$TESTS" && echo "ENV: $envs" > "$BENCH_DIR/$log" && \
        timeout 1200 mpirun --allow-run-as-root -n $tp env $common $envs $cmd >> "$BENCH_DIR/$log" 2>&1)
      echo "rc=$? -> $log"
    done
  done
done

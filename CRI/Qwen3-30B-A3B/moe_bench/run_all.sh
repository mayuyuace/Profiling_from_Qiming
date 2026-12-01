#!/bin/bash
# Replay the MoE routed-experts layer of all six configs (bf16 / mxfp8 x TP 1/2/4)
# on ONE XPU, at the decode batch (synthetic skewed routing fitted to the measured
# active-expert count) and at m=4096 (real rows_per_expert captures), and compare
# with LMProj (plus the in-model kernels for reference).
# Run inside the qiming container (login shell so oneAPI is set up):
#   docker exec qiming bash -lc 'bash <this dir>/run_all.sh'

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KB=${KB:-/mnt/disk1/qiming/vllm-xpu/tools/profiler/kernel_bench}
TD=${TD:-$HERE/../token_distribution}
OUT=${OUT:-$HERE/logs}
DEVICE=${DEVICE:-0}
source /mnt/disk1/qiming/my_envs/qiming_2969/bin/activate
mkdir -p "$OUT"
export ZE_AFFINITY_MASK=$DEVICE

# quant tp decode_batch prefill_dist_file
for cfg in "bf16 1 52 bf16_tp1" "bf16 2 62 bf16_tp1" "bf16 4 68 bf16_tp1" \
           "mxfp8 1 72 mxfp8_tp4" "mxfp8 2 74 mxfp8_tp4" "mxfp8 4 72 mxfp8_tp4"; do
  set -- $cfg; q=$1; tp=$2; dm=$3; df=$4
  common=(--quant $q --tp $tp --lmproj-csv-dir "$KB/$q/tp$tp/lmproj_csv"
          --compare-xlsx "$KB/$q/tp$tp/kernel_vs_projection.xlsx" --per-dist)
  # decode: fit routing to the measured mean active experts of that run
  act=$(sed -n 's/^average: *//p' "$KB/$q/tp$tp/avg_activated_experts.log")
  python "$HERE/moe_bench.py" "${common[@]}" --m $dm --active-experts "$act" \
    > "$OUT/${q}_tp${tp}_m${dm}.log" 2>&1
  echo "$q tp$tp m$dm (active $act) rc=$?"
  python "$HERE/moe_bench.py" "${common[@]}" --dist-file "$TD/${df}_rows_per_expert.txt" \
    > "$OUT/${q}_tp${tp}_m4096.log" 2>&1
  echo "$q tp$tp m4096 rc=$?"
done

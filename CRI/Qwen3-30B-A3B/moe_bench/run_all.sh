#!/bin/bash
# Replay the MoE routed-experts layer of all six configs (bf16 / mxfp8 x TP 1/2/4)
# on ONE XPU, at the decode batch and at m=4096, using the profiled run's real
# routing (fallbacks: synthetic decode routing, ../token_distribution for 4096),
# and compare with LMProj (plus the in-model kernels for reference).
# Needs the oneAPI runtime (in a container, run under bash -l).

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Inputs live in this repo (../data, refreshed with ../data/collect.sh); point KB
# at a kernel_bench results tree to read it directly instead.
KB=${KB:-$HERE/../data}
TD=${TD:-$HERE/../token_distribution}
OUT=${OUT:-$HERE/logs}
DEVICE=${DEVICE:-0}
# Python env with torch-xpu, vllm and vllm_xpu_kernels: activate $VENV if
# given, else use the python already on PATH.
if [ -n "${VENV:-}" ]; then source "$VENV/bin/activate"; fi
mkdir -p "$OUT"
export ZE_AFFINITY_MASK=$DEVICE

# quant tp decode_batch prefill_dist_file
for cfg in "bf16 1 52 bf16_tp1" "bf16 2 62 bf16_tp1" "bf16 4 68 bf16_tp1" \
           "mxfp8 1 72 mxfp8_tp4" "mxfp8 2 74 mxfp8_tp4" "mxfp8 4 72 mxfp8_tp4"; do
  set -- $cfg; q=$1; tp=$2; dm=$3; df=$4
  common=(--quant $q --tp $tp --lmproj-csv-dir "$KB/$q/tp$tp/lmproj_csv"
          --compare-xlsx "$KB/$q/tp$tp/kernel_vs_projection.xlsx" --lmproj-routing --per-dist)
  # Real routing of the profiled run (server_kernels with
  # VLLM_XPU_FUSED_MOE_DUMP_ROWS_PER_EXPERT=1), when it was captured.
  RD="$KB/$q/tp$tp/rows_per_expert"
  # decode: real routing if captured, else fit synthetic routing to the
  # measured mean active experts of that run
  if [ -s "$RD/rows_per_expert_m$dm.txt" ]; then
    dec=(--dist-file "$RD/rows_per_expert_m$dm.txt"); src="real"
  else
    act=$(sed -n 's/^average: *//p' "$KB/$q/tp$tp/avg_activated_experts.log")
    dec=(--m $dm --active-experts "$act"); src="synthetic, active $act"
  fi
  python "$HERE/moe_bench.py" "${common[@]}" "${dec[@]}" > "$OUT/${q}_tp${tp}_m${dm}.log" 2>&1
  echo "$q tp$tp m$dm ($src) rc=$?"
  pf="$RD/rows_per_expert_m4096.txt"
  [ -s "$pf" ] || pf="$TD/${df}_rows_per_expert.txt"
  python "$HERE/moe_bench.py" "${common[@]}" --dist-file "$pf" > "$OUT/${q}_tp${tp}_m4096.log" 2>&1
  echo "$q tp$tp m4096 ($pf) rc=$?"
done

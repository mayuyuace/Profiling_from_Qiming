#!/bin/bash
# Copy the inputs attn_bench / moe_bench need from a kernel_bench results tree
# (vllm-xpu tools/profiler/kernel_bench, after its run_all.sh + analysis.sh)
# into this directory, so the benches run from this repo alone.
#
#   bash collect.sh /path/to/vllm-xpu/tools/profiler/kernel_bench
#
# Per config (<quant>/tp<N>/) it keeps only what the benches read:
#   steps_kernels.csv          per-step requests of the profiled run (TRACE)
#   lmproj_csv/len<m>*         LMProj projection for the decode m and 4096
#   rows_per_expert/rows_per_expert_m<m>.txt  real MoE routing, decode m and 4096
#   avg_activated_experts.log  fallback for synthetic decode routing
#   kernel_vs_projection.xlsx  in-model kernels (reference column)

set -uo pipefail
SRC=${1:?usage: collect.sh <kernel_bench dir>}
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# quant tp decode_batch (= max_concurrency in kernel_bench client.sh)
for cfg in "bf16 1 52" "bf16 2 62" "bf16 4 68" "mxfp8 1 72" "mxfp8 2 74" "mxfp8 4 72"; do
  set -- $cfg; q=$1; tp=$2; dm=$3
  src="$SRC/$q/tp$tp"; dst="$HERE/$q/tp$tp"
  if [ ! -d "$src" ]; then
    echo "skip $q tp$tp: $src not found"
    continue
  fi
  rm -rf "$dst"
  mkdir -p "$dst/lmproj_csv" "$dst/rows_per_expert"
  for f in steps_kernels.csv avg_activated_experts.log kernel_vs_projection.xlsx; do
    [ -f "$src/$f" ] && cp "$src/$f" "$dst/"
  done
  for m in $dm 4096; do
    cp "$src"/lmproj_csv/len$m.*csv "$dst/lmproj_csv/" 2>/dev/null
    [ -f "$src/rows_per_expert/rows_per_expert_m$m.txt" ] && \
      cp "$src/rows_per_expert/rows_per_expert_m$m.txt" "$dst/rows_per_expert/"
  done
  echo "$q tp$tp: $(du -sh "$dst" | cut -f1)"
done

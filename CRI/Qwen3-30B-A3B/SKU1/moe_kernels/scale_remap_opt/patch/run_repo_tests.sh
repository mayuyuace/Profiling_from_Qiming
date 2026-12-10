#!/bin/bash
# Runs the (patched) repo test_remap_hidden_states.py against libremap_patched.so.
#   bash run_repo_tests.sh [pytest args]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=${REPO:-/mnt/cached_oses/qiming/vllm-xpu-kernels}
OUT="$HERE/_test_patched/test_remap_hidden_states_patched.py"
mkdir -p "$(dirname "$OUT")"
{
  echo "import torch; torch.ops.load_library('$HERE/libremap_patched.so')"
  sed 's/torch\.ops\._moe_C\.remap_hidden_states/torch.ops.srq_patched.remap_hidden_states/g' \
    "$HERE/test_remap_hidden_states.py"
} > "$OUT"
# Only the repo's tests package goes on the path (via a link), so that
# vllm_xpu_kernels still resolves to the installed build, not the source tree.
ROOT="$HERE/_test_patched/root"
mkdir -p "$ROOT"
ln -sfn "$REPO/tests" "$ROOT/tests"
cd "$HERE/_test_patched"
PYTHONPATH="$ROOT:${PYTHONPATH:-}" python -m pytest -q -p no:cacheprovider "$OUT" "$@"

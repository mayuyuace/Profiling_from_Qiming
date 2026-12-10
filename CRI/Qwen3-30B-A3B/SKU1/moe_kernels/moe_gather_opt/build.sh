#!/bin/bash
# Builds libgather_probe.so (AOT for CRI) next to this script. Does not touch the
# vllm-xpu-kernels repo: csrc/moe/moe_gather.cpp is #included read-only.
#   REPO=/mnt/cached_oses/qiming/vllm-xpu-kernels bash build.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=${REPO:-/mnt/cached_oses/qiming/vllm-xpu-kernels}
TARGETS=${TARGETS:-intel_gpu_cri}

read -r TORCH_DIR ABI < <(python -c "import torch,os;print(os.path.dirname(torch.__file__), int(torch._C._GLIBCXX_USE_CXX11_ABI))")

set -x
icpx -fsycl -fsycl-targets="$TARGETS" -O3 -DNDEBUG -fPIC -shared -std=c++20 \
  -Wno-unused-command-line-argument -Wno-sycl-target \
  -DVLLM_XPU_ENABLE_XE3=1 -D_GLIBCXX_USE_CXX11_ABI="$ABI" \
  -include "$REPO/csrc/sycl_first.h" \
  -I "$REPO" -I "$REPO/csrc" -I "$REPO/csrc/moe" -I "$TORCH_DIR/include" -I "$TORCH_DIR/include/torch/csrc/api/include" \
  "$HERE/gather_probe.cpp" -o "$HERE/${OUT:-libgather_probe.so}" \
  -L "$TORCH_DIR/lib" -ltorch -ltorch_cpu -ltorch_xpu -lc10 -lc10_xpu -lze_loader \
  -Wl,-rpath,"$TORCH_DIR/lib" \
  -Xspirv-translator -spirv-ext=+SPV_INTEL_split_barrier,+SPV_INTEL_2d_block_io,+SPV_INTEL_subgroup_matrix_multiply_accumulate ${EXTRA:-}

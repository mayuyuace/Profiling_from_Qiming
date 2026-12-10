#!/bin/bash
# Builds libscale_remap_probe.so (probes.cpp) (AOT for CRI) next to this script. Does not touch the
# vllm-xpu-kernels repo: its csrc/ is only used as a read-only include path.
#   REPO=/mnt/cached_oses/qiming/vllm-xpu-kernels bash build.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=${REPO:-/mnt/cached_oses/qiming/vllm-xpu-kernels}
TARGETS=${TARGETS:-intel_gpu_cri}

read -r TORCH_DIR ABI < <(python -c "import torch,os;print(os.path.dirname(torch.__file__), int(torch._C._GLIBCXX_USE_CXX11_ABI))")

set -x
icpx -fsycl -fsycl-targets="$TARGETS" -O3 -DNDEBUG -fPIC -shared -std=c++20 \
  -Wno-unused-command-line-argument -Wno-sycl-target -Werror \
  -DVLLM_XPU_ENABLE_XE3=1 -D_GLIBCXX_USE_CXX11_ABI="$ABI" \
  -include "$REPO/csrc/sycl_first.h" \
  -I "$REPO/csrc" -I "$TORCH_DIR/include" -I "$TORCH_DIR/include/torch/csrc/api/include" \
  "$HERE/probes.cpp" -o "$HERE/libscale_remap_probe.so" \
  -L "$TORCH_DIR/lib" -ltorch -ltorch_cpu -ltorch_xpu -lc10 -lc10_xpu -lze_loader \
  -Wl,-rpath,"$TORCH_DIR/lib" \
  -Xspirv-translator -spirv-ext=+SPV_INTEL_split_barrier,+SPV_INTEL_2d_block_io,+SPV_INTEL_subgroup_matrix_multiply_accumulate

#!/bin/bash
# Builds libremap_patched.so from the patched remap_hidden_states.cpp (this
# folder) against the repo's headers (read-only), and a copy of the repo test
# that calls torch.ops.srq_patched.remap_hidden_states instead of _moe_C's.
#   bash build_patched.sh && bash run_repo_tests.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=${REPO:-/mnt/cached_oses/qiming/vllm-xpu-kernels}
TARGETS=${TARGETS:-intel_gpu_cri}

read -r TORCH_DIR ABI < <(python -c "import torch,os;print(os.path.dirname(torch.__file__), int(torch._C._GLIBCXX_USE_CXX11_ABI))")

set -x
icpx -fsycl -fsycl-targets="$TARGETS" -O3 -DNDEBUG -fPIC -shared -std=c++20 \
  -Wno-unused-command-line-argument -Wno-sycl-target -Werror \
  -DVLLM_XPU_ENABLE_XE3=1 -D_GLIBCXX_USE_CXX11_ABI="$ABI" \
  -Dvllm=vllm_srqp -Dremap_hidden_states=remap_hidden_states_srqp \
  -include "$REPO/csrc/sycl_first.h" \
  -I "$HERE" -I "$REPO/csrc/moe" -I "$REPO/csrc" -I "$TORCH_DIR/include" -I "$TORCH_DIR/include/torch/csrc/api/include" \
  "$HERE/bind_patched.cpp" $( [ -f "$REPO/csrc/moe/remap_row_blocks.cpp" ] && echo "$REPO/csrc/moe/remap_row_blocks.cpp" ) \
  -o "$HERE/libremap_patched.so" \
  -L "$TORCH_DIR/lib" -ltorch -ltorch_cpu -ltorch_xpu -lc10 -lc10_xpu -lze_loader \
  -Wl,-rpath,"$TORCH_DIR/lib" \
  -Xspirv-translator -spirv-ext=+SPV_INTEL_split_barrier,+SPV_INTEL_2d_block_io,+SPV_INTEL_subgroup_matrix_multiply_accumulate

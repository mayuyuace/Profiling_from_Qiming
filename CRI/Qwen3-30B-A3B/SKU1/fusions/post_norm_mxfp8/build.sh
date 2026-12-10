#!/bin/bash
# Build the standalone prototype .so with the same SYCL flags the kernels repo
# uses for _C on CRI (CMakeLists.txt: -fsycl -O3 -DNDEBUG -include sycl_first.h,
# AOT intel_gpu_cri on DPC++ >= 2026.2, per-kernel device code split).
#   docker exec qiming bash -lc "bash /mnt/cached_oses/qiming/tmp_fused_emu/postnorm/build.sh"
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KREPO=/mnt/cached_oses/qiming/vllm-xpu-kernels
source /mnt/cached_oses/qiming/uv_envs/qiming_2969/bin/activate

read -r TORCH_DIR ABI < <(python -c "import torch,os;print(os.path.dirname(torch.__file__), int(torch._C._GLIBCXX_USE_CXX11_ABI))")
PYINC=$(python -c "import sysconfig;print(sysconfig.get_paths()['include'])")

time icpx -fsycl -fsycl-targets=intel_gpu_cri -O3 -DNDEBUG -std=c++20 -fPIC -shared \
  -D_GLIBCXX_USE_CXX11_ABI=$ABI -DTORCH_EXTENSION_NAME=_pnmx -DVLLM_XPU_ENABLE_XE3=1 \
  -include "$KREPO/csrc/sycl_first.h" \
  -I "$KREPO/csrc" -I "$TORCH_DIR/include" -I "$TORCH_DIR/include/torch/csrc/api/include" -I "$PYINC" \
  -fsycl-device-code-split=per_kernel \
  -Xspirv-translator -spirv-ext=+SPV_INTEL_split_barrier,+SPV_INTEL_2d_block_io,+SPV_INTEL_subgroup_matrix_multiply_accumulate \
  -Wno-unused-command-line-argument -DPNMX_B=4 \
  "$HERE/postnorm_mx_gate.cpp" \
  -L "$TORCH_DIR/lib" -ltorch -ltorch_cpu -ltorch_xpu -lc10 -lc10_xpu -lze_loader \
  -Wl,-rpath,"$TORCH_DIR/lib" \
  -o "$HERE/_pnmx.so"
ls -la "$HERE/_pnmx.so"

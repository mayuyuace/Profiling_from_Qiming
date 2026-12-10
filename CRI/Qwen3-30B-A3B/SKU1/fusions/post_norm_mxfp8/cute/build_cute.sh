#!/bin/bash
# Build a cute (sycl-tla) prototype .so: bash build_cute.sh <name.cpp> [extra flags]
# Same SYCL flags as postnorm/build.sh plus the sycl-tla headers / CRI defines
# (SYCL_INTEL_TARGET=35, as sycl-tla's CMake sets for intel_gpu_cri).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT=/mnt/cached_oses/qiming
KREPO=$ROOT/vllm-xpu-kernels
TLA=$ROOT/libraries.ai.cutlass.internal
source $ROOT/uv_envs/qiming_2969/bin/activate
SRC="$HERE/$1"; shift
OUT="$HERE/_$(basename "${SRC%.cpp}").so"

read -r TORCH_DIR ABI < <(python -c "import torch,os;print(os.path.dirname(torch.__file__), int(torch._C._GLIBCXX_USE_CXX11_ABI))")
PYINC=$(python -c "import sysconfig;print(sysconfig.get_paths()['include'])")

time icpx -fsycl -fsycl-targets=intel_gpu_cri -O3 -DNDEBUG -std=c++20 -fPIC -shared \
  -D_GLIBCXX_USE_CXX11_ABI=$ABI -DVLLM_XPU_ENABLE_XE3=1 \
  -DCUTLASS_ENABLE_SYCL -DCUTLASS_ENABLE_HEADERS_ONLY -DSYCL_INTEL_TARGET=35 -D__SYCL_TARGET_INTEL_GPU_CRI__ \
  -include "$KREPO/csrc/sycl_first.h" \
  -I "$TLA/include" -I "$TLA/tools/util/include" \
  -I "$KREPO/csrc" -I "$TORCH_DIR/include" -I "$TORCH_DIR/include/torch/csrc/api/include" -I "$PYINC" \
  -fsycl-device-code-split=per_kernel \
  -Xspirv-translator -spirv-ext=+SPV_INTEL_split_barrier,+SPV_INTEL_2d_block_io,+SPV_INTEL_subgroup_matrix_multiply_accumulate \
  -Wno-unused-command-line-argument -Wno-deprecated-declarations -Wno-pass-failed "$@" \
  "$SRC" \
  -L "$TORCH_DIR/lib" -ltorch -ltorch_cpu -ltorch_xpu -lc10 -lc10_xpu -lze_loader \
  -Wl,-rpath,"$TORCH_DIR/lib" \
  -o "$OUT"
ls -la "$OUT"

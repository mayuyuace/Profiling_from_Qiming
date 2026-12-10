// SPDX-License-Identifier: Apache-2.0
// The pre-PR silu_and_mul_per_block_quant (git HEAD copy), as a baseline op.
#define VLLM_QUANT_NS silu_old_ref
#define VLLM_QUANT_ASM_BUILD 1
#include "fused_silu_mul_block_quant_old.cpp"

#include <torch/library.h>

namespace {
void run_old(torch::Tensor& out, const torch::Tensor& input,
             torch::Tensor& scales, const torch::Tensor& desc) {
  const at::DeviceGuard guard(input.device());
  silu_old_ref::silu_and_mul_per_block_quant(
      out, input, scales, 32, std::nullopt, false, true, desc, std::nullopt,
      std::nullopt);
}
}  // namespace

TORCH_LIBRARY(silu_old, m) {
  m.def("run(Tensor! out, Tensor input, Tensor! scales, Tensor desc) -> ()");
}
TORCH_LIBRARY_IMPL(silu_old, XPU, m) { m.impl("run", &run_old); }

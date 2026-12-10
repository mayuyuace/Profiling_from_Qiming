// SPDX-License-Identifier: Apache-2.0
// Builds the patched csrc/moe/remap_hidden_states.cpp as its own op,
// torch.ops.srq_patched.remap_hidden_states, so that the repo's tests can run
// against it without rebuilding vllm-xpu-kernels. build_patched.sh renames the
// `vllm` namespace and the entry symbol, so no SYCL kernel name or symbol
// collides with the installed _moe_C.
#include "remap_hidden_states.cpp"

#include <torch/library.h>

TORCH_LIBRARY(srq_patched, m) {
  m.def(
      "remap_hidden_states(Tensor hidden_states, Tensor? hidden_states_scales, "
      "Tensor remapped_hidden_states,"
      "Tensor? remapped_hidden_states_scales,"
      "Tensor? expert_map, Tensor rows_per_expert,"
      "Tensor unpermuted_row_to_permuted_row, Tensor topk_ids,"
      "int total_experts_num, int "
      "local_experts_num, Tensor? expert_scale_desc=None, "
      "Tensor(a!)? expert_plan=None, "
      "Tensor(b!)? permuted_to_unpermuted_row=None) -> ()");
  m.impl("remap_hidden_states", torch::kXPU, &remap_hidden_states);
}

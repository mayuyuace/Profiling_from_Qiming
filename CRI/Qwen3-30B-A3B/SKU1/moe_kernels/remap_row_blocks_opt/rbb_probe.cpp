// SPDX-License-Identifier: Apache-2.0
// Probes for main's RemapByteRowBlocks (csrc/moe/remap_row_blocks.cpp, #718):
// what limits it, and how fast uncached stores can go. Variant 0 is the repo
// kernel verbatim (inline-asm 512-byte block load, uncached block stores).
//
//   mode 0  repo kernel: 1 token a work-group, 1 block load + TopK uncached stores
//   mode 1  same, cached stores (lsc_store.ugm default)
//   mode 2  same addresses, stores only (no load: a constant block)
//   mode 3  contiguous destination (row = token * TopK + i), uncached
//   mode 4  TPW tokens a work-group (loop), uncached
//   mode 5  other cache controls on the stores (CC template)
#include <sycl/sycl.hpp>
#include <torch/library.h>
#include <torch/all.h>

#include "utils.h"
#include "sycl_launch.h"

namespace rbb_probe {

using RowBlock = uint32_t __attribute__((ext_vector_type(4)));
constexpr int kBlock = 512;
constexpr int kWarp = 32;

__attribute__((always_inline)) inline void load512(uint64_t addr, RowBlock& block) {
#if defined(__SYCL_DEVICE_ONLY__)
  asm volatile(
      "{\n"
      ".decl RBA v_type=G type=UQ num_elts=1 alias=<%1,0>\n"
      "lsc_load.ugm (M1_NM, 1) %0:d64x64t flat[RBA]:a64\n"
      "}\n"
      : "=rw"(block)
      : "rw"(addr));
#endif
}

#define RBB_STORE(NAME, CC)                                                   \
  __attribute__((always_inline)) inline void NAME(uint64_t addr, const RowBlock& block) { \
    asm volatile(                                                             \
        "{\n"                                                                 \
        ".decl RBA v_type=G type=UQ num_elts=1 alias=<%0,0>\n"                \
        "lsc_store.ugm" CC " (M1_NM, 1) flat[RBA]:a64 %1:d64x64t\n"           \
        "}\n"                                                                 \
        :                                                                     \
        : "rw"(addr), "rw"(block)                                             \
        : "memory");                                                          \
  }
#if defined(__SYCL_DEVICE_ONLY__)
RBB_STORE(store_uc, ".uc.uc.uc")
RBB_STORE(store_df, "")
RBB_STORE(store_st, ".st.st.st")
RBB_STORE(store_ucst, ".uc.st.st")
RBB_STORE(store_ucwb, ".uc.uc.wb")
#else
inline void store_uc(uint64_t, const RowBlock&) {}
inline void store_df(uint64_t, const RowBlock&) {}
inline void store_st(uint64_t, const RowBlock&) {}
inline void store_ucst(uint64_t, const RowBlock&) {}
inline void store_ucwb(uint64_t, const RowBlock&) {}
#endif

template <int CC>
__attribute__((always_inline)) inline void store512(uint64_t addr, const RowBlock& b) {
  if constexpr (CC == 0) store_uc(addr, b);
  else if constexpr (CC == 1) store_df(addr, b);
  else if constexpr (CC == 2) store_st(addr, b);
  else if constexpr (CC == 3) store_ucst(addr, b);
  else store_ucwb(addr, b);
}

// Mode: 0 scatter, 2 store-only scatter, 3 contiguous; CC: store cache control;
// TPW tokens a work-group (one after the other).
template <int TopK, int Mode, int CC, int TPW>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<kWarp>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void Probe(const uint8_t* hidden_states, uint8_t* remapped, const int* u2p,
           const int hidden_size, const int num_rows) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int first = static_cast<int>(item.get_local_id(0)) / kWarp;
  const int stride = static_cast<int>(item.get_local_range(0)) / kWarp;
  const uint64_t dst = reinterpret_cast<uint64_t>(remapped);
  for (int t = 0; t < TPW; ++t) {
    const int64_t token = static_cast<int64_t>(item.get_group(0)) * TPW + t;
    if (token >= num_rows) return;
    int rows[TopK];
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      rows[i] = Mode == 3 ? static_cast<int>(token * TopK + i) : u2p[token * TopK + i];
    }
    const uint64_t src = reinterpret_cast<uint64_t>(hidden_states) + token * hidden_size;
    for (int start = first * kBlock; start < hidden_size; start += stride * kBlock) {
      RowBlock block;
      if constexpr (Mode == 2) {
        block = RowBlock{uint32_t(token), 1u, 2u, 3u};
      } else {
        load512(src + start, block);
      }
#pragma unroll
      for (int i = 0; i < TopK; ++i) {
        if (rows[i] < 0) continue;
        store512<CC>(dst + static_cast<int64_t>(rows[i]) * hidden_size + start, block);
      }
    }
  }
}

void run(torch::Tensor& out, const torch::Tensor& in, const torch::Tensor& u2p, int64_t variant) {
  auto& q = vllm::xpu::vllmGetQueue();
  const int H = in.size(1);
  const int m = in.size(0);
  TORCH_CHECK(H % kBlock == 0 && u2p.size(1) == 8);
  const int blocks = H / kBlock;
  const auto* s = reinterpret_cast<const uint8_t*>(in.data_ptr());
  auto* d = reinterpret_cast<uint8_t*>(out.data_ptr());
  const int* r = u2p.data_ptr<int>();
  auto go = [&](auto kfn_tag, int tpw) {
    constexpr auto kfn = decltype(kfn_tag)::value;
    const size_t local = static_cast<size_t>(std::min(blocks, 8)) * kWarp;
    const size_t groups = (m + tpw - 1) / tpw;
    vllm::xpu::sycl_kernel_submit<kfn>(q, sycl::nd_range<1>(groups * local, local), 0, s, d, r, H, m);
  };
#define V(N, MODE, CC, TPW) \
  case N: return go(std::integral_constant<decltype(&Probe<8, MODE, CC, TPW>), &Probe<8, MODE, CC, TPW>>{}, TPW);
  switch (variant) {
    V(0, 0, 0, 1)    // repo kernel
    V(1, 0, 1, 1)    // cached stores
    V(2, 2, 0, 1)    // store only, uncached
    V(3, 3, 0, 1)    // contiguous destination, uncached
    V(4, 0, 0, 2)    // 2 tokens a work-group
    V(5, 0, 0, 4)    // 4 tokens a work-group
    V(6, 0, 0, 8)    // 8 tokens a work-group
#ifdef RBB_CC7
    V(7, 0, 2, 1)    // .st.st.st
#endif
#ifdef RBB_CC8
    V(8, 0, 3, 1)    // .uc.st.st
#endif
#ifdef RBB_CC9
    V(9, 0, 4, 1)    // .uc.uc.wb
#endif
    V(10, 2, 1, 1)   // store only, cached
    V(11, 3, 1, 1)   // contiguous, cached
    default: TORCH_CHECK(false, "variant");
  }
#undef V
}

}  // namespace rbb_probe

TORCH_LIBRARY(rbb_probe, m) { m.def("run(Tensor! out, Tensor inp, Tensor u2p, int variant) -> ()"); }
TORCH_LIBRARY_IMPL(rbb_probe, XPU, m) { m.impl("run", &rbb_probe::run); }

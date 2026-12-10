// SPDX-License-Identifier: Apache-2.0
// ScaleRemapQuad: drop-in replacement for vllm::moe::ScaleRemap<uint8_t>
// (csrc/moe/remap_hidden_states.cpp), written so that it can be pasted into
// the repo as is. The study wraps it in its own namespace (SCALE_REMAP_QUAD_NS)
// so its SYCL kernel names never collide with the installed _moe_C ones.
#pragma once

#include <sycl/sycl.hpp>
#include <type_traits>

#include "sycl_launch.h"

#ifndef SCALE_REMAP_QUAD_NS
  #define SCALE_REMAP_QUAD_NS scale_remap_quad
#endif

namespace SCALE_REMAP_QUAD_NS {

// Scatters row-major e8m0 scales [num_rows, scale_k] into the per-expert
// MN-major, M-padded-to-4 surface: element (m, k) of expert e lives at
//   pad_prefix[e] * scale_k + k * round_up_4(rows[e]) + m.
//
// The work runs in the padded row space. Every expert starts at a multiple of
// 4 padded rows, so 4 consecutive padded rows (a quad) belong to one expert,
// and the quad's 4 scales of a column are one aligned uint32. A work-item
// takes one quad and a chunk of KC columns: it loads the 4 source rows'
// KC-byte slices (row indices from permuted_to_unpermuted_row), transposes
// them in registers and writes KC dwords; padding rows write 0, so the
// surface needs no zero fill. Consecutive lanes take consecutive quads of the
// same chunk, so every column store is a coalesced run of dwords. A quad finds
// its expert by a binary search over the padded prefix, staged in SLM.
//
// The previous kernel (one work-group per (expert, 4-column block), 16 rows
// per work-item) left most work-items idle at ~256 rows per expert and issued
// 16 dependent 4-byte gathers per work-item: 15.8 -> 5.2 us at m = 4096,
// 128 experts, top-8, scale_k 64 on Xe3p.
//
// A: load width in bytes. 4 when scale_k % KC == 0 (one vector load per row);
// 2 or 1 when scale_k % 4 != 0 (rows not dword aligned): KC / A narrow loads
// per row and the last chunk is masked.
struct ScaleRemapQuadConfig {
  static constexpr int GroupWorkItem = 256;
  static constexpr int WARP_SIZE = 16;
  static constexpr int MaxExperts = 1024;

  static inline int quads_bound(const int64_t num_routes, const int experts) {
    // Padded rows <= routes + 3 per expert.
    return static_cast<int>((num_routes + 3 * int64_t(experts) + 3) / 4);
  }
  static inline size_t scratch_bytes(const int experts) {
    return 2 * static_cast<size_t>(experts + 1) * sizeof(int);
  }
};

template <int KC, int A>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        ScaleRemapQuadConfig::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapQuad(
    const uint8_t* __restrict__ hidden_states_scales,
    uint8_t* __restrict__ remapped_hidden_states_scales,
    const int* __restrict__ permuted_to_unpermuted_row,
    const int* __restrict__ expert_scale_desc,
    const int scale_k,
    const int local_experts_num,
    const int quads_bound,
    const int k_chunks) {
  static_assert(KC % 4 == 0 && (A == 1 || A == 2 || A == 4));
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int desc_len = local_experts_num + 1;
  int* pad = vllm::xpu::scratch_ptr<int>();
  int* raw = pad + desc_len;
  for (int i = item.get_local_id(0); i < desc_len;
       i += item.get_local_range(0)) {
    raw[i] = expert_scale_desc[i];
    pad[i] = expert_scale_desc[desc_len + i];
  }
  sycl::group_barrier(item.get_group());

  const int64_t gid = item.get_global_id(0);
  const int kc = static_cast<int>(gid / quads_bound);
  const int p = static_cast<int>(gid - int64_t(kc) * quads_bound) * 4;
  if (kc >= k_chunks || p >= pad[local_experts_num]) return;

  // Largest e with pad[e] <= p; empty experts (pad[e] == pad[e + 1]) are
  // skipped because the search goes to the last equal entry.
  int lo = 0, hi = local_experts_num - 1;
  while (lo < hi) {
    const int mid = (lo + hi + 1) >> 1;
    if (pad[mid] <= p) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  const int e = lo;
  const int m = p - pad[e];
  const int rows_e = raw[e + 1] - raw[e];
  const int ld = pad[e + 1] - pad[e];
  const int k0 = kc * KC;

  constexpr int W = KC / 4;
  using word_vec = sycl::vec<uint32_t, W>;
  word_vec r[4];
#pragma unroll
  for (int i = 0; i < 4; ++i) {
    r[i] = word_vec(0u);
    if (m + i < rows_e) {
      const int row = permuted_to_unpermuted_row[raw[e] + m + i];
      const uint8_t* s =
          hidden_states_scales + static_cast<int64_t>(row) * scale_k + k0;
      if constexpr (A < 4) {
        using load_t = std::conditional_t<A == 2, uint16_t, uint8_t>;
        const auto* sa = reinterpret_cast<const load_t*>(s);
#pragma unroll
        for (int j = 0; j < KC / A; ++j) {
          if (k0 + j * A < scale_k) {
            r[i][j * A / 4] |= uint32_t(sa[j]) << (8 * ((j * A) % 4));
          }
        }
      } else {
        r[i] = *reinterpret_cast<const word_vec*>(s);
      }
    }
  }
  // pad[e] * scale_k, k * ld and m are multiples of 4: dword aligned.
  uint32_t* out = reinterpret_cast<uint32_t*>(
      remapped_hidden_states_scales + static_cast<int64_t>(pad[e]) * scale_k +
      static_cast<int64_t>(k0) * ld + m);
  const int ldw = ld >> 2;
#pragma unroll
  for (int w = 0; w < W; ++w) {
#pragma unroll
    for (int b = 0; b < 4; ++b) {
      if constexpr (A < 4) {
        if (k0 + 4 * w + b >= scale_k) break;
      }
      const int sh = 8 * b;
      out[(4 * w + b) * ldw] = ((r[0][w] >> sh) & 0xFFu) |
                               (((r[1][w] >> sh) & 0xFFu) << 8) |
                               (((r[2][w] >> sh) & 0xFFu) << 16) |
                               (((r[3][w] >> sh) & 0xFFu) << 24);
    }
  }
}

// True when ScaleRemapQuad can serve the launch; otherwise keep ScaleRemap.
inline bool scale_remap_quad_supported(
    const void* remapped_hidden_states_scales, const int local_experts_num) {
  return reinterpret_cast<uintptr_t>(remapped_hidden_states_scales) % 4 == 0 &&
         local_experts_num <= ScaleRemapQuadConfig::MaxExperts;
}

template <int N>
using template_int = std::integral_constant<int, N>;

#ifndef SCALE_REMAP_QUAD_KC_UNALIGNED
  #define SCALE_REMAP_QUAD_KC_UNALIGNED 16
#endif
// Columns per work-item when scale_k % 4 != 0.
constexpr int KCUnaligned = SCALE_REMAP_QUAD_KC_UNALIGNED;

inline void ScaleRemapQuadLauncher(
    const uint8_t* hidden_states_scales,
    uint8_t* remapped_hidden_states_scales,
    const int* permuted_to_unpermuted_row,
    const int* expert_scale_desc,
    const int64_t num_routes,
    const int scale_k,
    const int local_experts_num,
    sycl::queue& queue) {
  using Cfg = ScaleRemapQuadConfig;
  const int quads_bound = Cfg::quads_bound(num_routes, local_experts_num);
  const auto submit = [&](auto kc_tag, auto width_tag) {
    constexpr int KC = decltype(kc_tag)::value;
    constexpr int A = decltype(width_tag)::value;
    const int k_chunks = (scale_k + KC - 1) / KC;
    const int64_t items = int64_t(quads_bound) * k_chunks;
    const int64_t groups =
        (items + Cfg::GroupWorkItem - 1) / Cfg::GroupWorkItem;
    constexpr auto kfn = ScaleRemapQuad<KC, A>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        sycl::nd_range<1>(groups * Cfg::GroupWorkItem, Cfg::GroupWorkItem),
        Cfg::scratch_bytes(local_experts_num),
        hidden_states_scales,
        remapped_hidden_states_scales,
        permuted_to_unpermuted_row,
        expert_scale_desc,
        scale_k,
        local_experts_num,
        quads_bound,
        k_chunks);
  };
  template_int<4> w4;
  if (scale_k % 32 == 0) {
    submit(template_int<32>{}, w4);
  } else if (scale_k % 16 == 0) {
    submit(template_int<16>{}, w4);
  } else if (scale_k % 8 == 0) {
    submit(template_int<8>{}, w4);
  } else if (scale_k % 4 == 0) {
    submit(template_int<4>{}, w4);
  } else if (scale_k % 2 == 0) {
    submit(template_int<KCUnaligned>{}, template_int<2>{});
  } else {
    submit(template_int<KCUnaligned>{}, template_int<1>{});
  }
}

}  // namespace SCALE_REMAP_QUAD_NS

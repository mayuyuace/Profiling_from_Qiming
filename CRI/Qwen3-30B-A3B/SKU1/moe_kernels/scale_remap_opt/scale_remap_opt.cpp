// SPDX-License-Identifier: Apache-2.0
// Standalone build of remap_hidden_states' ScaleRemap (mxfp8 e8m0 scales into
// the per-expert MN-major, M-padded-to-4 surface) plus optimized variants, for
// benchmarking outside the vllm-xpu-kernels build.
//
// Variant 0 is a verbatim copy of vllm::moe::ScaleRemap<uint8_t>
// (csrc/moe/remap_hidden_states.cpp), launched with the same nd_range.
#include <sycl/sycl.hpp>
#include <torch/library.h>
#include <torch/all.h>

#include "utils.h"
#include "sycl_launch.h"
#include "scale_remap_quad.h"

namespace scale_remap_opt {

using TS = uint8_t;

// ---------------------------------------------------------------- variant 0 --
struct ScaleRemapConfig {
  static constexpr int GroupWorkItem = 64;
  static constexpr int WARP_SIZE = 16;
  static constexpr int ScaleElemsPerItem = sizeof(float) * 4 / sizeof(TS);
  static constexpr int KBlock = 4;

  static inline sycl::nd_range<1>
  get_nd_range(const int64_t scaled_hidden_size, const int local_experts_num) {
    int64_t k_blocks = (scaled_hidden_size + KBlock - 1) / KBlock;
    sycl::range<1> local(GroupWorkItem);
    sycl::range<1> group(static_cast<size_t>(k_blocks) * local_experts_num);
    return sycl::nd_range<1>(local * group, local);
  }
};

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        ScaleRemapConfig::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapRef(
    TS* hidden_states_scales,
    TS* remapped_hidden_states_scales,
    int* permuted_to_unpermuted_row,
    int* rows_per_expert,
    int* expert_scale_desc,
    const int64_t scaled_hidden_size,
    const int local_experts_num) {
  constexpr int ScaleElemsPerItem = ScaleRemapConfig::ScaleElemsPerItem;
  constexpr int KBlock = ScaleRemapConfig::KBlock;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  auto local_id = item.get_local_id(0);
  auto local_range = item.get_local_range(0);
  int64_t group_id = static_cast<int64_t>(item.get_group(0));

  int64_t k_blocks = (scaled_hidden_size + KBlock - 1) / KBlock;
  int kb = static_cast<int>(group_id % k_blocks);
  int e = static_cast<int>(group_id / k_blocks);
  int k0 = kb * KBlock;
  int k_cnt = KBlock;
  if (scaled_hidden_size - k0 < KBlock) {
    k_cnt = static_cast<int>(scaled_hidden_size - k0);
  }

  const int desc_len = local_experts_num + 1;
  int raw_base = expert_scale_desc[e];
  int pad_base = expert_scale_desc[desc_len + e];
  int rows_e = rows_per_expert[e];
  int ld = (rows_e + 3) & ~3;

  if (rows_e == 0) return;

  int64_t pad_col_base = static_cast<int64_t>(pad_base) * scaled_hidden_size;
  const bool row_stride_aligned = (scaled_hidden_size % KBlock == 0);

  int m_stride = local_range * ScaleElemsPerItem;
  for (int m_start = local_id * ScaleElemsPerItem; m_start < rows_e;
       m_start += m_stride) {
    int remained = rows_e - m_start;
    int m_cnt = remained >= ScaleElemsPerItem ? ScaleElemsPerItem : remained;

    int orig_row[ScaleElemsPerItem];
#pragma unroll
    for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
      if (mi < m_cnt) {
        orig_row[mi] = permuted_to_unpermuted_row[raw_base + m_start + mi];
      }
    }

    if (m_cnt == ScaleElemsPerItem && k_cnt == KBlock) {
      using read_type = sycl::vec<TS, KBlock>;
      using write_type = sycl::vec<TS, ScaleElemsPerItem>;
      read_type rows[ScaleElemsPerItem];
      if (row_stride_aligned) {
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          rows[mi] = *(reinterpret_cast<read_type*>(
              hidden_states_scales +
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0));
        }
      } else {
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          int64_t src =
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0;
#pragma unroll
          for (int kk = 0; kk < KBlock; ++kk) {
            rows[mi][kk] = hidden_states_scales[src + kk];
          }
        }
      }
#pragma unroll
      for (int kk = 0; kk < KBlock; ++kk) {
        write_type w;
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          w[mi] = rows[mi][kk];
        }
        *(reinterpret_cast<write_type*>(
            remapped_hidden_states_scales + pad_col_base +
            static_cast<int64_t>(k0 + kk) * ld + m_start)) = w;
      }
    } else {
      for (int kk = 0; kk < k_cnt; ++kk) {
        int64_t dst_col_base =
            pad_col_base + static_cast<int64_t>(k0 + kk) * ld;
        for (int mi = 0; mi < m_cnt; ++mi) {
          remapped_hidden_states_scales[dst_col_base + m_start + mi] =
              hidden_states_scales
                  [static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size +
                   k0 + kk];
        }
        if (m_start + m_cnt == rows_e) {
          for (int m = rows_e; m < ld; ++m) {
            remapped_hidden_states_scales[dst_col_base + m] = TS(0);
          }
        }
      }
    }
  }
}

// ------------------- variant 21: main's ScaleRemapWide (#718), verbatim --
// ScaleRemap for 1-byte scales whose column count is a multiple of 16: a
// work-group transposes 16 columns instead of 4 and moves 4 bytes an access
// (ScaleRemap's 16-byte column stores are emitted a byte at a time).
struct ScaleRemapWideConfig {
  static constexpr int GroupWorkItem = 64;
  static constexpr int Rows = 16;
  static constexpr int KBlock = 16;
  // ScaleRemap's finer grid is ahead until its work-group count binds it
  // (experts x columns) or the launch moves this many scale bytes.
  static constexpr int64_t MinExpertColumns = 16384;
  static constexpr int64_t MinScaleBytes = int64_t(4) << 20;

  static constexpr bool covers(
      const int64_t scaled_hidden_size,
      const int64_t local_experts_num,
      const int64_t routes) {
    return scaled_hidden_size % KBlock == 0 &&
           (local_experts_num * scaled_hidden_size >= MinExpertColumns ||
            routes * scaled_hidden_size >= MinScaleBytes);
  }

  static inline sycl::nd_range<1>
  get_nd_range(const int64_t scaled_hidden_size, const int local_experts_num) {
    sycl::range<1> local(GroupWorkItem);
    sycl::range<1> group(
        static_cast<size_t>(scaled_hidden_size / KBlock) * local_experts_num);
    return sycl::nd_range<1>(local * group, local);
  }
};

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<16>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapWide(
    uint8_t* hidden_states_scales,
    uint8_t* remapped_hidden_states_scales,
    int* permuted_to_unpermuted_row,
    int* rows_per_expert,
    int* expert_scale_desc,
    const int64_t scaled_hidden_size,
    const int local_experts_num) {
  constexpr int Rows = ScaleRemapWideConfig::Rows;
  constexpr int KBlock = ScaleRemapWideConfig::KBlock;
  using quad = sycl::vec<uint8_t, 4>;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int local_id = static_cast<int>(item.get_local_id(0));
  const int local_range = static_cast<int>(item.get_local_range(0));
  const int64_t group_id = static_cast<int64_t>(item.get_group(0));

  const int64_t k_blocks = scaled_hidden_size / KBlock;
  const int k0 = static_cast<int>(group_id % k_blocks) * KBlock;
  const int e = static_cast<int>(group_id / k_blocks);

  const int desc_len = local_experts_num + 1;
  const int raw_base = expert_scale_desc[e];
  const int pad_base = expert_scale_desc[desc_len + e];
  const int rows_e = rows_per_expert[e];
  const int ld = (rows_e + 3) & ~3;
  if (rows_e == 0) return;

  const int64_t pad_col_base =
      static_cast<int64_t>(pad_base) * scaled_hidden_size;

  for (int m_start = local_id * Rows; m_start < rows_e;
       m_start += local_range * Rows) {
    const int m_cnt = rows_e - m_start >= Rows ? Rows : rows_e - m_start;
    int orig_row[Rows];
#pragma unroll
    for (int mi = 0; mi < Rows; ++mi) {
      if (mi < m_cnt) {
        orig_row[mi] = permuted_to_unpermuted_row[raw_base + m_start + mi];
      }
    }

    if (m_cnt == Rows) {
      quad rows[Rows][KBlock / 4];
#pragma unroll
      for (int mi = 0; mi < Rows; ++mi) {
#pragma unroll
        for (int j = 0; j < KBlock / 4; ++j) {
          rows[mi][j] = *(reinterpret_cast<const quad*>(
              hidden_states_scales +
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0 +
              4 * j));
        }
      }
      const int64_t dst0 =
          pad_col_base + static_cast<int64_t>(k0) * ld + m_start;
#pragma unroll
      for (int kk = 0; kk < KBlock; ++kk) {
#pragma unroll
        for (int q = 0; q < Rows / 4; ++q) {
          quad w;
#pragma unroll
          for (int b = 0; b < 4; ++b)
            w[b] = rows[4 * q + b][kk / 4][kk % 4];
          *(reinterpret_cast<quad*>(
              remapped_hidden_states_scales + dst0 +
              static_cast<int64_t>(kk) * ld + 4 * q)) = w;
        }
      }
    } else {
      // The expert's last, partial tile; the padding after it is zeroed here.
      for (int kk = 0; kk < KBlock; ++kk) {
        const int64_t dst_col_base =
            pad_col_base + static_cast<int64_t>(k0 + kk) * ld;
        for (int mi = 0; mi < m_cnt; ++mi) {
          remapped_hidden_states_scales[dst_col_base + m_start + mi] =
              hidden_states_scales
                  [static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size +
                   k0 + kk];
        }
        for (int m = rows_e; m < ld; ++m) {
          remapped_hidden_states_scales[dst_col_base + m] = 0;
        }
      }
    }
  }
}


// ------------------------------------------------------- quad variants (1+) --
// One work-item per (padded quad of 4 rows, chunk of KC scale columns). The
// padded surface rounds every expert up to a multiple of 4 rows, so a quad lies
// inside one expert and its 4 scales of column k form one aligned uint32 at
//   pad_base[e] * scale_k + k * ld[e] + 4 * quad_in_expert.
// Lanes of a sub-group take consecutive quads of the same column chunk, so
// each column store is a coalesced run of dwords. Padding rows store 0 (this
// replaces the tail zero fill). The expert of a quad comes from a binary search
// over the padded prefix, staged in SLM once per work-group.
constexpr int kQuadWG = 256;
constexpr int kMaxExperts = 1024;

// One quad work-item: gid indexes (column chunk, padded quad); s_pad / s_raw
// are the padded and raw row prefixes (num_experts + 1 entries each).
template <int KC>
inline void quad_body(
    const int gid,
    const int* s_pad,
    const int* s_raw,
    const TS* __restrict__ src,
    TS* __restrict__ dst,
    const int* __restrict__ p2u,
    const int scale_k,
    const int num_experts,
    const int quads_bound) {
  const int kc = gid / quads_bound;
  const int quad = gid - kc * quads_bound;
  const int p = quad * 4;
  if (kc * KC >= scale_k || p >= s_pad[num_experts]) return;

  // Largest e with s_pad[e] <= p (empty experts have s_pad[e] == s_pad[e+1]).
  int lo = 0, hi = num_experts - 1;
  while (lo < hi) {
    const int mid = (lo + hi + 1) >> 1;
    if (s_pad[mid] <= p) lo = mid; else hi = mid - 1;
  }
  const int e = lo;
  const int m = p - s_pad[e];
  const int rows_e = s_raw[e + 1] - s_raw[e];
  const int ld = s_pad[e + 1] - s_pad[e];
  const int k0 = kc * KC;

  using vec_t = sycl::vec<uint32_t, KC / 4>;
  vec_t r[4];
#pragma unroll
  for (int i = 0; i < 4; ++i) {
    if (m + i < rows_e) {
      const int row = p2u[s_raw[e] + m + i];
      r[i] = *reinterpret_cast<const vec_t*>(
          src + static_cast<int64_t>(row) * scale_k + k0);
    } else {
      r[i] = vec_t(0u);
    }
  }
  uint32_t* out = reinterpret_cast<uint32_t*>(
      dst + static_cast<int64_t>(s_pad[e]) * scale_k +
      static_cast<int64_t>(k0) * ld + m);
  const int ldw = ld >> 2;
#pragma unroll
  for (int w = 0; w < KC / 4; ++w) {
#pragma unroll
    for (int b = 0; b < 4; ++b) {
      const int sh = 8 * b;
      const uint32_t v = ((r[0][w] >> sh) & 0xFFu) |
                         (((r[1][w] >> sh) & 0xFFu) << 8) |
                         (((r[2][w] >> sh) & 0xFFu) << 16) |
                         (((r[3][w] >> sh) & 0xFFu) << 24);
      out[(4 * w + b) * ldw] = v;
    }
  }
}

inline void stage_desc(const sycl::nd_item<1>& item, const int* desc,
                       const int num_experts, int* s_pad, int* s_raw) {
  const int desc_len = num_experts + 1;
  for (int i = item.get_local_id(0); i < desc_len;
       i += item.get_local_range(0)) {
    s_raw[i] = desc[i];
    s_pad[i] = desc[desc_len + i];
  }
  sycl::group_barrier(item.get_group());
}

template <int KC, int SG, int WG>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<SG>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapQuad(
    const TS* __restrict__ src,
    TS* __restrict__ dst,
    const int* __restrict__ p2u,
    const int* __restrict__ desc,
    const int scale_k,
    const int num_experts,
    const int quads_bound) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  int* s_pad = vllm::xpu::scratch_ptr<int>();
  int* s_raw = s_pad + num_experts + 1;
  stage_desc(item, desc, num_experts, s_pad, s_raw);
  quad_body<KC>(item.get_global_id(0), s_pad, s_raw, src, dst, p2u, scale_k,
                num_experts, quads_bound);
}

// ----------------------------------------- RemapHiddenStates copy (+ scales) --
// The repo's fp8 copy path (TopK fan-out, token order, hidden a multiple of
// 32 * 16 bytes): one 128-wide work-group per token. Fused = true prepends
// scale_groups work-groups that do the quad scale scatter, so that latency
// bound work overlaps the bandwidth-bound copy instead of running after it.
constexpr int kTopK = 8;
constexpr int kCopyWG = 128;
constexpr int kCopySG = 32;
constexpr int kCopyWords = 4;

template <int KC, bool Fused>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<kCopySG>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void RemapCopy(
    const uint8_t* __restrict__ hidden,
    uint8_t* __restrict__ remapped,
    const int* __restrict__ u2p,
    const int hidden_size,
    const TS* __restrict__ src,
    TS* __restrict__ dst,
    const int* __restrict__ p2u,
    const int* __restrict__ desc,
    const int scale_k,
    const int num_experts,
    const int quads_bound,
    const int scale_groups) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  int group_id = item.get_group(0);
  if constexpr (Fused) {
    if (group_id < scale_groups) {
      int* s_pad = vllm::xpu::scratch_ptr<int>();
      int* s_raw = s_pad + num_experts + 1;
      stage_desc(item, desc, num_experts, s_pad, s_raw);
      quad_body<KC>(item.get_global_id(0), s_pad, s_raw, src, dst, p2u,
                    scale_k, num_experts, quads_bound);
      return;
    }
    group_id -= scale_groups;
  }
  const int local_id = item.get_local_id(0);
  auto sg = item.get_sub_group();
  const int row = group_id;
  int output_row[kTopK];
  int owner = -1;
#pragma unroll
  for (int i = 0; i < kTopK; ++i) {
    output_row[i] = u2p[row * kTopK + i];
    if (owner < 0 && output_row[i] >= 0) owner = output_row[i];
  }
  if (owner < 0) return;
  constexpr int kElems = kCopyWords * 4;
  const int copy_stride = kCopyWG * kElems;
  namespace syclex = sycl::ext::oneapi::experimental;
  using CopyVector = sycl::vec<uint32_t, kCopyWords>;
  constexpr auto props = syclex::properties{
      syclex::contiguous_memory, syclex::alignment<sizeof(CopyVector)>};
  for (int start = 0; start < hidden_size; start += copy_stride) {
    const int sg_start = start + (local_id / kCopySG) * kCopySG * kElems;
    CopyVector values;
    syclex::group_load(
        sg,
        reinterpret_cast<const uint32_t*>(
            hidden + row * static_cast<int64_t>(hidden_size) + sg_start),
        values, props);
#pragma unroll
    for (int i = 0; i < kTopK; ++i) {
      if (output_row[i] < 0) continue;
      syclex::group_store(
          sg, values,
          reinterpret_cast<uint32_t*>(
              remapped + output_row[i] * static_cast<int64_t>(hidden_size) +
              sg_start),
          props);
    }
  }
}

template <int KC, int SG, int WG = kQuadWG>
void launch_quad(const TS* src, TS* dst, const int* p2u, const int* desc,
                 int scale_k, int num_experts, int routes, sycl::queue& q) {
  TORCH_CHECK(scale_k % KC == 0, "scale_k must be a multiple of KC");
  TORCH_CHECK(num_experts < kMaxExperts);
  const int quads_bound = (routes + 3 * num_experts + 3) / 4;
  const int64_t items = static_cast<int64_t>(quads_bound) * (scale_k / KC);
  const int64_t groups = (items + WG - 1) / WG;
  constexpr auto kfn = ScaleRemapQuad<KC, SG, WG>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      q, sycl::nd_range<1>(groups * WG, WG),
      2 * (num_experts + 1) * sizeof(int), src, dst, p2u, desc, scale_k,
      num_experts, quads_bound);
}

void run(torch::Tensor& dst, const torch::Tensor& src, const torch::Tensor& p2u,
         const torch::Tensor& rows_per_expert, const torch::Tensor& desc,
         int64_t variant) {
  auto& q = vllm::xpu::vllmGetQueue();
  const int scale_k = src.size(1);
  const int ne = rows_per_expert.size(0);
  const int routes = p2u.numel();
  auto* s = reinterpret_cast<TS*>(src.data_ptr());
  auto* d = reinterpret_cast<TS*>(dst.data_ptr());
  auto* pu = p2u.data_ptr<int>();
  auto* ds = desc.data_ptr<int>();
  switch (variant) {
    case 0: {
      constexpr auto kfn = ScaleRemapRef;
      vllm::xpu::sycl_kernel_submit<kfn>(
          q, ScaleRemapConfig::get_nd_range(scale_k, ne), 0, s, d, pu,
          rows_per_expert.data_ptr<int>(), ds, int64_t(scale_k), ne);
      return;
    }
    case 1: return launch_quad<16, 16>(s, d, pu, ds, scale_k, ne, routes, q);
    case 2: return launch_quad<16, 32>(s, d, pu, ds, scale_k, ne, routes, q);
    case 3: return launch_quad<8, 16>(s, d, pu, ds, scale_k, ne, routes, q);
    case 4: return launch_quad<32, 16>(s, d, pu, ds, scale_k, ne, routes, q);
    case 5: return launch_quad<4, 16>(s, d, pu, ds, scale_k, ne, routes, q);
    case 6: return launch_quad<8, 32>(s, d, pu, ds, scale_k, ne, routes, q);
    case 7: return launch_quad<32, 32>(s, d, pu, ds, scale_k, ne, routes, q);
    case 8: return launch_quad<64, 16>(s, d, pu, ds, scale_k, ne, routes, q);
    case 9: return launch_quad<64, 32>(s, d, pu, ds, scale_k, ne, routes, q);
    case 10: return launch_quad<32, 16, 64>(s, d, pu, ds, scale_k, ne, routes, q);
    case 11: return launch_quad<32, 32, 64>(s, d, pu, ds, scale_k, ne, routes, q);
    case 12: return launch_quad<16, 32, 64>(s, d, pu, ds, scale_k, ne, routes, q);
    case 13: return launch_quad<64, 16, 64>(s, d, pu, ds, scale_k, ne, routes, q);
    case 14: return launch_quad<32, 16, 128>(s, d, pu, ds, scale_k, ne, routes, q);
    case 21: {  // main's ScaleRemapWide, launched regardless of covers()
      TORCH_CHECK(scale_k % ScaleRemapWideConfig::KBlock == 0);
      constexpr auto kfn = ScaleRemapWide;
      vllm::xpu::sycl_kernel_submit<kfn>(
          q, ScaleRemapWideConfig::get_nd_range(scale_k, ne), 0, s, d, pu,
          rows_per_expert.data_ptr<int>(), ds, int64_t(scale_k), ne);
      return;
    }
    case 20:  // the repo-ready kernel (scale_remap_quad.h), general scale_k
      TORCH_CHECK(scale_remap_quad::scale_remap_quad_supported(d, ne));
      return scale_remap_quad::ScaleRemapQuadLauncher(s, d, pu, ds, routes, scale_k, ne, q);
    default: TORCH_CHECK(false, "unknown variant ", variant);
  }
}

// variant 0: copy + repo ScaleRemap; 1: copy + quad (v4); 2/3: fused copy
// with the quad scale work-groups (KC 32 / 16).
void run_pair(torch::Tensor& remapped, const torch::Tensor& hidden,
              torch::Tensor& dst, const torch::Tensor& src,
              const torch::Tensor& p2u, const torch::Tensor& u2p,
              const torch::Tensor& rows_per_expert, const torch::Tensor& desc,
              int64_t variant) {
  auto& q = vllm::xpu::vllmGetQueue();
  const int H = hidden.size(1);
  const int num_rows = hidden.size(0);
  TORCH_CHECK(H % (kCopySG * kCopyWords * 4) == 0 && u2p.size(1) == kTopK);
  const int scale_k = src.size(1);
  const int ne = rows_per_expert.size(0);
  const int routes = p2u.numel();
  auto* hs = reinterpret_cast<const uint8_t*>(hidden.data_ptr());
  auto* rh = reinterpret_cast<uint8_t*>(remapped.data_ptr());
  auto* s = reinterpret_cast<TS*>(src.data_ptr());
  auto* d = reinterpret_cast<TS*>(dst.data_ptr());
  auto* pu = p2u.data_ptr<int>();
  auto* up = u2p.data_ptr<int>();
  auto* ds = desc.data_ptr<int>();
  const int quads_bound = (routes + 3 * ne + 3) / 4;
  auto fused = [&](auto kc_tag) {
    constexpr int KC = decltype(kc_tag)::value;
    const int64_t items = int64_t(quads_bound) * (scale_k / KC);
    const int scale_groups = (items + kCopyWG - 1) / kCopyWG;
    constexpr auto kfn = RemapCopy<KC, true>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        q, sycl::nd_range<1>(int64_t(scale_groups + num_rows) * kCopyWG, kCopyWG),
        2 * (ne + 1) * sizeof(int), hs, rh, up, H, s, d, pu, ds, scale_k, ne,
        quads_bound, scale_groups);
  };
  if (variant == 2) return fused(std::integral_constant<int, 32>{});
  if (variant == 3) return fused(std::integral_constant<int, 16>{});
  {
    constexpr auto kfn = RemapCopy<32, false>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        q, sycl::nd_range<1>(int64_t(num_rows) * kCopyWG, kCopyWG), 0, hs, rh,
        up, H, s, d, pu, ds, scale_k, ne, quads_bound, 0);
  }
  run(dst, src, p2u, rows_per_expert, desc, variant == 0 ? 0 : 4);
}

}  // namespace scale_remap_opt

TORCH_LIBRARY(scale_remap_opt, m) {
  m.def(
      "run(Tensor! dst, Tensor src, Tensor p2u, Tensor rows_per_expert, "
      "Tensor desc, int variant) -> ()");
  m.def(
      "run_pair(Tensor! remapped, Tensor hidden, Tensor! dst, Tensor src, "
      "Tensor p2u, Tensor u2p, Tensor rows_per_expert, Tensor desc, "
      "int variant) -> ()");
}
TORCH_LIBRARY_IMPL(scale_remap_opt, XPU, m) {
  m.impl("run", &scale_remap_opt::run);
  m.impl("run_pair", &scale_remap_opt::run_pair);
}

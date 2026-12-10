// SPDX-License-Identifier: Apache-2.0
// Probes for the floor of ScaleRemapQuad (KC = 32, SG 16, WG 256, m = 4096,
// scale_k 64). Each probe removes one part of the real kernel:
//
//   0 store only      : no loads at all; quad address from a host table
//   1 fixed src       : host table + src loads with rows that need no p2u
//   2 table           : host table + p2u + src (no desc / SLM / search)  exact
//   3 global search   : binary search on the global desc (no SLM/barrier) exact
//   4 persistent      : SLM desc once per WG, grid-stride loop           exact
//   5 read only       : the real kernel's loads, stores only if impossible
//   6 real kernel     : = variant 4 of scale_remap_opt (reference)        exact
//   7 aligned stores  : store only, same dword count, but one expert of
//                       quads_bound * 4 rows: every column run 64 B aligned
//   8 aligned, no table: like 7 without the qinfo load
//
// The host table (qinfo, int4 per padded quad) holds what desc + search give:
// {dst byte offset of column 0, ld, p2u index of the first row, live rows}.
#include <sycl/sycl.hpp>
#include <torch/library.h>
#include <torch/all.h>

#include "utils.h"
#include "sycl_launch.h"

namespace scale_remap_probe {

constexpr int KC = 32;
constexpr int W = KC / 4;
constexpr int WG = 256;
using vec_t = sycl::vec<uint32_t, W>;

inline void store_quad(uint8_t* dst, int64_t off, int ld, int k0,
                       const vec_t (&r)[4]) {
  uint32_t* out = reinterpret_cast<uint32_t*>(dst + off + int64_t(k0) * ld);
  const int ldw = ld >> 2;
#pragma unroll
  for (int w = 0; w < W; ++w) {
#pragma unroll
    for (int b = 0; b < 4; ++b) {
      const int sh = 8 * b;
      out[(4 * w + b) * ldw] = ((r[0][w] >> sh) & 0xFFu) |
                               (((r[1][w] >> sh) & 0xFFu) << 8) |
                               (((r[2][w] >> sh) & 0xFFu) << 16) |
                               (((r[3][w] >> sh) & 0xFFu) << 24);
    }
  }
}

inline int search(const int* pad, int n, int p) {
  int lo = 0, hi = n - 1;
  while (lo < hi) {
    const int mid = (lo + hi + 1) >> 1;
    if (pad[mid] <= p) lo = mid; else hi = mid - 1;
  }
  return lo;
}

// One item of the real kernel with prefixes `pad` / `raw` (SLM or global).
// ReadOnly: loads everything but only stores when a loaded word is a value
// that cannot occur (keeps the loads alive).
template <bool ReadOnly>
inline void item_body(int64_t gid, const int* pad, const int* raw,
                      const uint8_t* src, uint8_t* dst, const int* p2u,
                      int scale_k, int ne, int quads_bound, int k_chunks) {
  const int kc = int(gid / quads_bound);
  const int p = int(gid - int64_t(kc) * quads_bound) * 4;
  if (kc >= k_chunks || p >= pad[ne]) return;
  const int e = search(pad, ne, p);
  const int m = p - pad[e];
  const int rows_e = raw[e + 1] - raw[e];
  const int ld = pad[e + 1] - pad[e];
  const int k0 = kc * KC;
  vec_t r[4];
#pragma unroll
  for (int i = 0; i < 4; ++i) {
    r[i] = vec_t(0u);
    if (m + i < rows_e) {
      const int row = p2u[raw[e] + m + i];
      r[i] = *reinterpret_cast<const vec_t*>(src + int64_t(row) * scale_k + k0);
    }
  }
  if constexpr (ReadOnly) {
    uint32_t x = 0;
#pragma unroll
    for (int i = 0; i < 4; ++i)
#pragma unroll
      for (int w = 0; w < W; ++w) x ^= r[i][w];
    if (x == 0x9E3779B9u && ld == 12345) store_quad(dst, 0, 4, 0, r);
  } else {
    store_quad(dst, int64_t(pad[e]) * scale_k + m, ld, k0, r);
  }
}

template <int Mode>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<16>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void Probe(const uint8_t* __restrict__ src, uint8_t* __restrict__ dst,
           const int* __restrict__ p2u, const int* __restrict__ desc,
           const sycl::int4* __restrict__ qinfo, const int scale_k,
           const int ne, const int quads_bound, const int k_chunks,
           const int tokens) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int64_t gid = item.get_global_id(0);
  if constexpr (Mode == 7 || Mode == 8) {
    const int kc = int(gid / quads_bound);
    const int quad = int(gid - int64_t(kc) * quads_bound);
    if (kc >= k_chunks) return;
    int salt = 0;
    if constexpr (Mode == 7) {
      if (qinfo[quad].w() < 0) return;
      salt = qinfo[quad].y();
    }
    vec_t r[4];
#pragma unroll
    for (int i = 0; i < 4; ++i) r[i] = vec_t(uint32_t(quad + i + salt));
    store_quad(dst, int64_t(quad) * 4, quads_bound * 4, kc * KC, r);
  } else if constexpr (Mode <= 2) {
    const int kc = int(gid / quads_bound);
    const int quad = int(gid - int64_t(kc) * quads_bound);
    if (kc >= k_chunks) return;
    const sycl::int4 qi = qinfo[quad];
    if (qi.w() < 0) return;
    const int k0 = kc * KC;
    vec_t r[4];
#pragma unroll
    for (int i = 0; i < 4; ++i) {
      r[i] = vec_t(0u);
      if constexpr (Mode == 0) {
        r[i] = vec_t(uint32_t(quad + i));
      } else if (i < qi.w()) {
        const int row = Mode == 1 ? (quad * 4 + i) % tokens : p2u[qi.z() + i];
        r[i] = *reinterpret_cast<const vec_t*>(src + int64_t(row) * scale_k + k0);
      }
    }
    store_quad(dst, qi.x(), qi.y(), k0, r);
  } else if constexpr (Mode == 3) {
    item_body<false>(gid, desc + ne + 1, desc, src, dst, p2u, scale_k, ne,
                     quads_bound, k_chunks);
  } else {
    int* pad = vllm::xpu::scratch_ptr<int>();
    int* raw = pad + ne + 1;
    for (int i = item.get_local_id(0); i <= ne; i += WG) {
      raw[i] = desc[i];
      pad[i] = desc[ne + 1 + i];
    }
    sycl::group_barrier(item.get_group());
    if constexpr (Mode == 4) {
      const int64_t n = int64_t(quads_bound) * k_chunks;
      for (int64_t g = gid; g < n; g += item.get_global_range(0)) {
        item_body<false>(g, pad, raw, src, dst, p2u, scale_k, ne, quads_bound,
                         k_chunks);
      }
    } else {
      item_body<Mode == 5>(gid, pad, raw, src, dst, p2u, scale_k, ne,
                           quads_bound, k_chunks);
    }
  }
}

void run(torch::Tensor& dst, const torch::Tensor& src, const torch::Tensor& p2u,
         const torch::Tensor& desc, const torch::Tensor& qinfo, int64_t mode,
         int64_t groups) {
  auto& q = vllm::xpu::vllmGetQueue();
  const int scale_k = src.size(1);
  TORCH_CHECK(scale_k % KC == 0);
  const int ne = desc.size(1) - 1;
  const int quads_bound = qinfo.size(0);
  const int k_chunks = scale_k / KC;
  const int64_t items = int64_t(quads_bound) * k_chunks;
  const int64_t g = mode == 4 ? groups : (items + WG - 1) / WG;
  const size_t slm = mode >= 4 ? 2 * (ne + 1) * sizeof(int) : 0;
  auto args = std::make_tuple(
      reinterpret_cast<const uint8_t*>(src.data_ptr()),
      reinterpret_cast<uint8_t*>(dst.data_ptr()), p2u.data_ptr<int>(),
      desc.data_ptr<int>(),
      reinterpret_cast<const sycl::int4*>(qinfo.data_ptr<int>()), scale_k, ne,
      quads_bound, k_chunks, int(src.size(0)));
  auto launch = [&](auto mode_tag) {
    constexpr int M = decltype(mode_tag)::value;
    constexpr auto kfn = Probe<M>;
    std::apply(
        [&](auto... a) {
          vllm::xpu::sycl_kernel_submit<kfn>(
              q, sycl::nd_range<1>(g * WG, WG), slm, a...);
        },
        args);
  };
  switch (mode) {
    case 0: return launch(std::integral_constant<int, 0>{});
    case 1: return launch(std::integral_constant<int, 1>{});
    case 2: return launch(std::integral_constant<int, 2>{});
    case 3: return launch(std::integral_constant<int, 3>{});
    case 4: return launch(std::integral_constant<int, 4>{});
    case 5: return launch(std::integral_constant<int, 5>{});
    case 6: return launch(std::integral_constant<int, 6>{});
    case 7: return launch(std::integral_constant<int, 7>{});
    case 8: return launch(std::integral_constant<int, 8>{});
    default: TORCH_CHECK(false, "unknown mode ", mode);
  }
}

}  // namespace scale_remap_probe

TORCH_LIBRARY(scale_remap_probe, m) {
  m.def(
      "run(Tensor! dst, Tensor src, Tensor p2u, Tensor desc, Tensor qinfo, "
      "int mode, int groups) -> ()");
}
TORCH_LIBRARY_IMPL(scale_remap_probe, XPU, m) {
  m.impl("run", &scale_remap_probe::run);
}

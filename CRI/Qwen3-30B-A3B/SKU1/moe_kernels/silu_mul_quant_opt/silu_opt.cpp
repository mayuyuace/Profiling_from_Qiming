// SPDX-License-Identifier: Apache-2.0
// Standalone build of silu_and_mul_mxfp8_quant (MoE scale layout) plus
// optimized variants, for benchmarking outside the vllm-xpu-kernels build.
//
// Variant 0 is the repo kernel itself: fused_silu_mul_block_quant.cpp is
// included verbatim (read-only) under the asm namespace settings, exactly as
// quant_asm_entry.cpp builds it for Xe3p.
#define VLLM_QUANT_NS silu_opt_ref
#define VLLM_QUANT_ASM_BUILD 1

#include "quantization/fused_kernels/fused_silu_mul_block_quant.cpp"

#include <torch/library.h>
#include <climits>
#include <sycl/ext/intel/experimental/grf_size_properties.hpp>

namespace silu_opt {

namespace mx = vllm::mx;
using fp8_t = at::Float8_e4m3fn;
constexpr int kDescRegs = 5;  // up to 159 experts

// Same result as mx::mxfp8_pack8 (fp32 -> fp16 round-to-odd -> e4m3), with
// round-to-odd done in the fp32 bit pattern: truncate to 10 mantissa bits and
// OR the sticky bit into the lowest kept one; the fp16 conversion is then
// exact for |x| >= 2^-14, and smaller values are far below the e4m3 range.
inline mx::fp8x8_t pack8_rto_bits(const float (&val)[mx::kVec], float inv_scale) {
  constexpr float fp8_max = vllm::fp8::fp8_max_f<fp8_t>::value;
  mx::fp8x8_t o;
#pragma unroll
  for (int k = 0; k < mx::kVec; ++k) {
    const float x = sycl::fmax(-fp8_max, sycl::fmin(val[k] * inv_scale, fp8_max));
#ifdef VLLM_FP8_QUANT_ASM_ENABLED
    const uint32_t b = sycl::bit_cast<uint32_t>(x);
    const uint32_t t = (b & ~0x1FFFu) | (((b & 0x1FFFu) != 0u) ? 0x2000u : 0u);
    o.val[k] = vllm::fp8::fcvt_half_e4m3(
        static_cast<sycl::half>(sycl::bit_cast<float>(t)));
#else
    o.val[k] = sycl::bit_cast<uint8_t>(static_cast<fp8_t>(x));
#endif
  }
  return o;
}

// One sub-group handles 32 consecutive 16-byte vectors (= 8 mx groups) of a
// single row; the host guarantees vecs_per_row % 32 == 0, so the row, the
// expert and the activity of an iteration are uniform across the sub-group.
//
//  U       vectors per lane per loop iteration (all loads issued first)
//  kFast   native exp / reciprocal for the sigmoid
//  kSgExp  expert lookup: 1 = once per sub-group, parallel compare over
//                              the desc prefix row (independent loads)
//                          2 = like 1, but desc is held in registers for the
//                              whole kernel (no loads, shuffles only)
//                          0 = per scale-writing lane binary search (repo)
//  kPack   pack8_rto_bits instead of mx::mxfp8_pack8
//  kChunk  contiguous block range per work-group instead of a grid stride
//  kDbg    timing-only probes (wrong output): 1 = no scale store, 2 = no math
//  kPf     prefetch (L1) the lines of the iteration kPf grid strides ahead
template <int U, bool kFast, int kSgExp, bool kPack, bool kChunk, int kDbg, int kPf>
inline void silu_mxfp8_moe_opt_body(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int vecs_per_row,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k,
    const int* __restrict__ rowinfo) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  const int row_bound = sycl::min(sycl::max(src[num_experts], 0), num_tokens);
  const int valid_vecs_all = row_bound * vecs_per_row;
  const int sg_id = static_cast<int>(sg.get_group_id()[0]);
  int stride, sg_base, valid_vecs;
  if constexpr (kChunk) {
    // Each work-group owns one contiguous run of 32-vector blocks.
    const int nwg = static_cast<int>(item.get_group_range(0));
    const int blocks = valid_vecs_all / 32;
    const int per_wg = (blocks + nwg - 1) / nwg;
    const int begin = static_cast<int>(item.get_group(0)) * per_wg * 32;
    valid_vecs = sycl::min(begin + per_wg * 32, valid_vecs_all);
    stride = mx::kWorkGroupSize;
    sg_base = begin + sg_id * 32;
  } else {
    valid_vecs = valid_vecs_all;
    stride = static_cast<int>(item.get_global_range(0));
    // kDbg == 7: a sub-group owns U adjacent 32-vector blocks per iteration.
    sg_base = (static_cast<int>(item.get_group(0)) * (mx::kWorkGroupSize / 32) + sg_id) * 32 *
              (kDbg == 7 ? U : 1);
  }
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);
  constexpr int R = kDescRegs;  // desc entries per lane: (E + 1) <= 32 * R
  int rsrc[R], rdst[R];
  if constexpr (kSgExp == 2 || kSgExp == 4) {
#pragma unroll
    for (int i = 0; i < R; ++i) {
      const int idx = lane + 32 * i;
      rsrc[i] = idx <= num_experts ? src[idx] : INT_MAX;
      rdst[i] = idx <= num_experts ? dst[idx] : 0;
    }
  }
  // Value of entry idx (sub-group uniform) of a register-resident desc row.
  auto pick = [&](const int (&r)[R], int idx) {
    int x = r[0];
#pragma unroll
    for (int i = 1; i < R; ++i) x = (idx >> 5) == i ? r[i] : x;
    return sycl::select_from_group(sg, x, idx & 31);
  };

  int c_s0 = 0, c_s1 = 0, c_d0 = 0, c_d1 = 0;  // cached expert range (kSgExp == 3)
  int my_base = 0, my_ldl = 0;  // kSgExp == 5: lookup of iteration (jit & ~31) + lane
  int jit = 0;
  for (int it = sg_base; it < valid_vecs; it += stride * U, ++jit) {
    if constexpr (kPf > 0) {
      const int vp = it + kPf * stride * U + lane;
      if (vp < valid_vecs) {
        const int tk = vp / vecs_per_row;
        const int gi = 2 * tk * vecs_per_row + (vp - tk * vecs_per_row);
        namespace sx = sycl::ext::oneapi::experimental;
        sx::prefetch(const_cast<void*>(static_cast<const void*>(vin + gi)),
                     sx::properties{sx::prefetch_hint_L1});
        sx::prefetch(const_cast<void*>(static_cast<const void*>(vin + gi + vecs_per_row)),
                     sx::properties{sx::prefetch_hint_L1});
      }
    }
    if constexpr (kSgExp == 5) {
      static_assert(U == 1);
      if ((jit & 31) == 0) {  // uniform: batch lookup, one future row per lane
        const int64_t my_it = static_cast<int64_t>(it) + static_cast<int64_t>(lane) * stride;
        if (my_it < valid_vecs) {
          const int row = static_cast<int>(my_it) / vecs_per_row;
          int lo = 0, hi = num_experts + 1;
          while (lo < hi) {
            const int mid = (lo + hi) >> 1;
            if (src[mid] <= row) lo = mid + 1; else hi = mid;
          }
          const int e = lo - 1;
          const int a0 = src[e], a1 = src[e + 1];
          const int b0 = dst[e], b1 = dst[e + 1];
          my_base = b0 * scale_k + (row - a0);
          // ld (16 bit) | M padding rows 0..3 | last-row flag
          my_ldl = (b1 - b0) | (((b1 - b0) - (a1 - a0)) << 16) | ((row == a1 - 1) ? (1 << 30) : 0);
        }
      }
    }
    vec_n_t<bf16, VEC> g[U], u[U];
    int ri_base[U], ri_ldl[U];
#pragma unroll
    for (int j = 0; j < U; ++j) {
      const int vb = it + j * (kDbg == 7 ? 32 : stride);  // sub-group uniform
      if constexpr (kSgExp == 6) {
        if (vb < valid_vecs) {
          const int trow = vb / vecs_per_row;
          ri_base[j] = rowinfo[2 * trow];
          ri_ldl[j] = rowinfo[2 * trow + 1];
        }
      }
      if constexpr (U > 1) {
        // Branch-free: clamp the vector index so all U loads issue back to
        // back (a branch per load lets the compiler wait at the join).
        const int vbc = sycl::max(sycl::min(vb, valid_vecs - 32), 0);
        const int v = vbc + lane;
        const int token = v / vecs_per_row;
        const int col = v - token * vecs_per_row;
        const int gi = 2 * token * vecs_per_row + col;
        g[j] = vin[gi];
        u[j] = vin[gi + vecs_per_row];
      } else if (vb < valid_vecs) {
        const int v = vb + lane;
        const int token = v / vecs_per_row;
        const int col = v - token * vecs_per_row;
        const int gi = 2 * token * vecs_per_row + col;
        g[j] = vin[gi];
        u[j] = vin[gi + vecs_per_row];
      }
    }
#pragma unroll
    for (int j = 0; j < U; ++j) {
      const int vb = it + j * (kDbg == 7 ? 32 : stride);
      if (vb >= valid_vecs) break;  // uniform
      const int v = vb + lane;
      const int token = vb / vecs_per_row;  // uniform
      const int col = v - token * vecs_per_row;

      float res[VEC];
      float absmax = 0.0f;
#pragma unroll
      for (int k = 0; k < VEC; ++k) {
        const float gf = static_cast<float>(g[j].val[k]);
        const float uf = static_cast<float>(u[j].val[k]);
        float r;
        if constexpr (kDbg == 2) {
          r = gf + uf;
        } else if constexpr (kFast) {
          r = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
        } else {
          r = (gf / (1.0f + sycl::exp(-gf))) * uf;
        }
        res[k] = r;
        absmax = sycl::fmax(absmax, sycl::fabs(r));
      }
      absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
      float inv_scale;
      const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
      if constexpr (kPack) {
        reinterpret_cast<mx::fp8x8_t*>(out)[v] = pack8_rto_bits(res, inv_scale);
      } else {
        reinterpret_cast<mx::fp8x8_t*>(out)[v] =
            mx::mxfp8_pack8<fp8_t>(res, inv_scale);
      }

      if constexpr (kDbg == 1) continue;
      const uint8_t e8 = vllm::MoEScaleLayout::encode(y_s);
      const int kidx = col / mx::kLanesPerGroup;
      if constexpr (kSgExp != 0) {
        // Count of prefix entries <= token, over all lanes.
        int cnt = 0;
        int s0, s1, d0, d1, e;
        if constexpr (kSgExp == 5 || kSgExp == 6) {
          int base, ldl;
          if constexpr (kSgExp == 6) {
            base = ri_base[j];
            ldl = ri_ldl[j];
          } else {
            base = sycl::select_from_group(sg, my_base, jit & 31);
            ldl = sycl::select_from_group(sg, my_ldl, jit & 31);
          }
          const int ld = ldl & 0xFFFF;
          const int pad = (ldl >> 16) & 3;
          if (col % mx::kLanesPerGroup == 0) {
            const int64_t idx = static_cast<int64_t>(base) + static_cast<int64_t>(kidx) * ld;
            scale_surface[idx] = e8;
            if (ldl & (1 << 30)) {  // last row of the expert: zero the M padding
              for (int m = 1; m <= pad; ++m) scale_surface[idx + m] = 0;
            }
          }
          continue;
        }
        if constexpr (kDbg == 6) {  // probe: no lookup at all
          e = 0; s0 = 0; s1 = 1 << 30; d0 = 0; d1 = 4;
          (void)cnt;
        } else if constexpr (kSgExp == 3) {
          if (token < c_s0 || token >= c_s1) {  // uniform
            for (int i = lane; i <= num_experts; i += 32) {
              cnt += src[i] <= token ? 1 : 0;
            }
            e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
            if (e < 0 || e >= num_experts) continue;
            c_s0 = src[e]; c_s1 = src[e + 1];
            c_d0 = dst[e]; c_d1 = dst[e + 1];
          }
          e = 0;
          s0 = c_s0; s1 = c_s1; d0 = c_d0; d1 = c_d1;
        } else if constexpr (kSgExp == 4) {
          // desc prefix row in registers; ballot + popcount, no shuffle chain
          int n = 0;
#pragma unroll
          for (int i = 0; i < R; ++i) {
            n += static_cast<int>(
                sycl::ext::oneapi::group_ballot(sg, rsrc[i] <= token).count());
          }
          e = n - 1;
          if (e < 0 || e >= num_experts) continue;
          s0 = src[e]; s1 = src[e + 1];
          d0 = dst[e]; d1 = dst[e + 1];
        } else if constexpr (kSgExp == 2) {
#pragma unroll
          for (int i = 0; i < R; ++i) cnt += rsrc[i] <= token ? 1 : 0;
          e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
          if (e < 0 || e >= num_experts) continue;
          s0 = pick(rsrc, e); s1 = pick(rsrc, e + 1);
          d0 = pick(rdst, e); d1 = pick(rdst, e + 1);
        } else {
          for (int i = lane; i <= num_experts; i += 32) {
            cnt += src[i] <= token ? 1 : 0;
          }
          e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
          if (e < 0 || e >= num_experts) continue;
          s0 = src[e]; s1 = src[e + 1];
          d0 = dst[e]; d1 = dst[e + 1];
        }
        const int ld = d1 - d0;
        const int local = token - s0;
        if constexpr (kDbg == 6) {
          const int slot = (vb / 32) % 12000;
          if (col % mx::kLanesPerGroup == 0) scale_surface[slot * 64 + lane / 4] = e8;
          continue;
        }
        if constexpr (kDbg == 4) {  // private 64 B line per sub-group slot, byte stores
          const int slot = (vb / 32) % 12000;  // 768 KB < scale surface
          if (col % mx::kLanesPerGroup == 0) scale_surface[slot * 64 + lane / 4] = e8 + (d0 & 1);
          continue;
        }
        if constexpr (kDbg == 5) {  // private line, 8 bytes gathered into one 8 B store
          const int slot = (vb / 32) % 12000;  // 768 KB < scale surface
          uint64_t w = 0;
#pragma unroll
          for (int q = 0; q < 8; ++q)
            w |= static_cast<uint64_t>(sycl::select_from_group(sg, static_cast<uint32_t>(e8), q * 4) & 0xFFu) << (8 * q);
          if (lane == 0) reinterpret_cast<uint64_t*>(scale_surface)[slot * 8] = w + (d0 & 1);
          continue;
        }
        if constexpr (kDbg == 3) {  // lookup kept, store row-major (coalesced)
          if (col % mx::kLanesPerGroup == 0) scale_surface[v / 4] = e8 + (d0 & 1);
          continue;
        }
        if (col % mx::kLanesPerGroup == 0) {
          const int64_t idx = static_cast<int64_t>(d0) * scale_k +
                              static_cast<int64_t>(kidx) * ld + local;
          scale_surface[idx] = e8;
          if (local == s1 - s0 - 1) {
            for (int m = s1 - s0; m < ld; ++m) {
              scale_surface[idx + (m - local)] = 0;
            }
          }
        }
      } else {
        if (col % mx::kLanesPerGroup == 0) {
          vllm::MoEScaleLayout lay{desc, scale_surface, num_experts, scale_k};
          lay.store_byte(token, kidx, e8);
        }
      }
    }
  }
}

#define SILU_OPT_PARAMS                                              \
    uint8_t* __restrict__ out, uint8_t* __restrict__ scale_surface,  \
    const sycl::ext::oneapi::bfloat16* __restrict__ input,           \
    const int vecs_per_row, const int num_tokens,                    \
    const int* __restrict__ desc, const int num_experts,             \
    const int scale_k, const int* __restrict__ rowinfo
#define SILU_OPT_ARGS out, scale_surface, input, vecs_per_row, num_tokens, \
    desc, num_experts, scale_k, rowinfo

template <int U, bool kFast, int kSgExp, bool kPack, bool kChunk, int kDbg, int kPf>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_opt(SILU_OPT_PARAMS) {
  silu_mxfp8_moe_opt_body<U, kFast, kSgExp, kPack, kChunk, kDbg, kPf>(SILU_OPT_ARGS);
}

// Same, 256 GRF per thread (half the threads per EU, twice the registers).
template <int U, bool kFast, int kSgExp, bool kPack, bool kChunk, int kDbg, int kPf>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((sycl::ext::intel::experimental::grf_size<256>))
void silu_mxfp8_moe_opt_grf256(SILU_OPT_PARAMS) {
  silu_mxfp8_moe_opt_body<U, kFast, kSgExp, kPack, kChunk, kDbg, kPf>(SILU_OPT_ARGS);
}

template <int U, bool kFast, int kSgExp, bool kPack = false, bool kChunk = false, int kDbg = 0, int kPf = 0, bool kGrf256 = false>
void launch(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu,
    const int* rowinfo = nullptr) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  const int vecs_per_row = static_cast<int>(inter / mx::kVec);
  TORCH_CHECK(vecs_per_row % 32 == 0, "vecs_per_row must be a multiple of 32");
  TORCH_CHECK(desc.size(1) <= 32 * kDescRegs, "too many experts");
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t num_vecs = num_tokens * vecs_per_row;
  const int64_t num_wgs =
      std::clamp<int64_t>(eu_count * wgs_per_eu, 1, (num_vecs + wg - 1) / wg);
  constexpr auto kfn = [] {
    if constexpr (kGrf256) return silu_mxfp8_moe_opt_grf256<U, kFast, kSgExp, kPack, kChunk, kDbg, kPf>;
    else return silu_mxfp8_moe_opt<U, kFast, kSgExp, kPack, kChunk, kDbg, kPf>;
  }();
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      vecs_per_row,
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      static_cast<int>(inter / mx::kGroupSize),
      rowinfo);
}

// Column-owner mapping: a sub-group owns one 32-vector column block (8 mx
// groups) and walks a contiguous run of rows. In the MN-major MoE scale
// surface, (row, k) and (row + 1, k) are adjacent bytes, so every scale line is
// written by one sub-group only (no cross-EU partial-line write sharing), and
// the expert range is only looked up again when the row leaves it.
template <bool kFast, int kRowsPerSg>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_colown(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int vecs_per_row,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  const int row_bound = sycl::min(sycl::max(src[num_experts], 0), num_tokens);
  const int col_blocks = vecs_per_row / 32;
  const int sgs = static_cast<int>(item.get_global_range(0)) / 32;
  const int gsg = static_cast<int>(item.get_group(0)) *
                      (mx::kWorkGroupSize / 32) +
                  static_cast<int>(sg.get_group_id()[0]);
  // Consecutive sub-groups take the column blocks of the same row run.
  const int cblk = gsg % col_blocks;
  const int runs_total = (row_bound + kRowsPerSg - 1) / kRowsPerSg;
  const int run_stride = sgs / col_blocks;
  const int col = cblk * 32 + lane;
  const int kidx = col / mx::kLanesPerGroup;
  const bool writer = (lane % mx::kLanesPerGroup) == 0;
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);

  int s0 = 0, s1 = 0, d0 = 0, ld = 0;  // cached expert range [s0, s1)
  for (int run = gsg / col_blocks; run < runs_total; run += run_stride) {
    const int r_end = sycl::min((run + 1) * kRowsPerSg, row_bound);
    for (int row = run * kRowsPerSg; row < r_end; ++row) {
      const int gi = 2 * row * vecs_per_row + col;
      const vec_n_t<bf16, VEC> g = vin[gi];
      const vec_n_t<bf16, VEC> u = vin[gi + vecs_per_row];
      if (row >= s1 || row < s0) {  // uniform
        int cnt = 0;
        for (int i = lane; i <= num_experts; i += 32) {
          cnt += src[i] <= row ? 1 : 0;
        }
        const int e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
        s0 = src[e];
        s1 = src[e + 1];
        d0 = dst[e];
        ld = dst[e + 1] - d0;
      }
      float res[VEC];
      float absmax = 0.0f;
#pragma unroll
      for (int k = 0; k < VEC; ++k) {
        const float gf = static_cast<float>(g.val[k]);
        const float uf = static_cast<float>(u.val[k]);
        float r;
        if constexpr (kFast) {
          r = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
        } else {
          r = (gf / (1.0f + sycl::exp(-gf))) * uf;
        }
        res[k] = r;
        absmax = sycl::fmax(absmax, sycl::fabs(r));
      }
      absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
      float inv_scale;
      const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
      reinterpret_cast<mx::fp8x8_t*>(out)[row * vecs_per_row + col] =
          mx::mxfp8_pack8<fp8_t>(res, inv_scale);
      if (writer) {
        const int local = row - s0;
        const int64_t idx = static_cast<int64_t>(d0) * scale_k +
                            static_cast<int64_t>(kidx) * ld + local;
        scale_surface[idx] = vllm::MoEScaleLayout::encode(y_s);
        if (local == s1 - s0 - 1) {
          for (int m = s1 - s0; m < ld; ++m) {
            scale_surface[idx + (m - local)] = 0;
          }
        }
      }
    }
  }
}

template <bool kFast, int kRowsPerSg>
void launch_colown(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  const int vecs_per_row = static_cast<int>(inter / mx::kVec);
  TORCH_CHECK(vecs_per_row % 32 == 0, "vecs_per_row must be a multiple of 32");
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t col_blocks = vecs_per_row / 32;
  const int64_t runs = (num_tokens + kRowsPerSg - 1) / kRowsPerSg;
  const int64_t need_wgs = (runs * col_blocks * 32 + wg - 1) / wg;
  const int64_t num_wgs = std::clamp<int64_t>(eu_count * wgs_per_eu, 1, need_wgs);
  TORCH_CHECK(num_wgs * (wg / 32) >= col_blocks, "too few sub-groups");
  constexpr auto kfn = silu_mxfp8_moe_colown<kFast, kRowsPerSg>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      vecs_per_row,
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      static_cast<int>(inter / mx::kGroupSize));
}

// Quad mapping: iterate over the *padded* MoE row space. Every expert's
// block is padded to a multiple of 4 rows and 4-byte aligned, so a quad of 4
// padded rows lies in one expert and its 4 scales of one k form one aligned
// uint32. A sub-group takes 4 rows x 8 vectors (2 mx groups per row): the 8
// scales become 2 uint32 stores, and padding rows just store scale 0.
template <bool kFast>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_quad(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int vecs_per_row,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  const int r = lane >> 3;         // row in quad
  const int c = lane & 7;          // vector in chunk
  const int chunks = vecs_per_row / 8;
  const int quads = dst[num_experts] / 4;
  const int items = quads * chunks;
  const int sgs = static_cast<int>(item.get_global_range(0)) / 32;
  const int gsg = static_cast<int>(item.get_group(0)) * (mx::kWorkGroupSize / 32) +
                  static_cast<int>(sg.get_group_id()[0]);
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);

  for (int itm = gsg; itm < items; itm += sgs) {
    const int q = itm / chunks;  // uniform
    const int chunk = itm - q * chunks;
    const int p = q * 4;  // first padded row
    int cnt = 0;
    for (int i = lane; i <= num_experts; i += 32) cnt += dst[i] <= p ? 1 : 0;
    const int e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
    const int d0 = dst[e];
    const int ld = dst[e + 1] - d0;
    const int s0 = src[e];
    const int rows_e = src[e + 1] - s0;
    const int local = p - d0 + r;
    const bool real = local < rows_e;
    const int row = s0 + local;
    const int col = chunk * 8 + c;

    float res[VEC];
    float absmax = 0.0f;
    if (real) {
      const int gi = 2 * row * vecs_per_row + col;
      const vec_n_t<bf16, VEC> g = vin[gi];
      const vec_n_t<bf16, VEC> u = vin[gi + vecs_per_row];
#pragma unroll
      for (int k = 0; k < VEC; ++k) {
        const float gf = static_cast<float>(g.val[k]);
        const float uf = static_cast<float>(u.val[k]);
        float x;
        if constexpr (kFast) {
          x = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
        } else {
          x = (gf / (1.0f + sycl::exp(-gf))) * uf;
        }
        res[k] = x;
        absmax = sycl::fmax(absmax, sycl::fabs(x));
      }
    }
    absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
    float inv_scale;
    const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
    const uint32_t e8 = real ? vllm::MoEScaleLayout::encode(y_s) : 0u;
    if (real) {
      reinterpret_cast<mx::fp8x8_t*>(out)[row * vecs_per_row + col] =
          mx::mxfp8_pack8<fp8_t>(res, inv_scale);
    }
    // Lane kk (0/1) gathers group kk of the 4 rows: lanes 0,8,16,24 (+4 kk).
    const int kk = lane & 1;
    uint32_t w = 0;
#pragma unroll
    for (int rr = 0; rr < 4; ++rr) {
      w |= (sycl::select_from_group(sg, e8, rr * 8 + kk * 4) & 0xFFu) << (8 * rr);
    }
    if (lane < 2) {
      const int k = chunk * 2 + kk;
      const int64_t idx = static_cast<int64_t>(d0) * scale_k +
                          static_cast<int64_t>(k) * ld + (p - d0);
      reinterpret_cast<uint32_t*>(scale_surface)[idx >> 2] = w;
    }
  }
}

template <bool kFast>
void launch_quad(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  const int vecs_per_row = static_cast<int>(inter / mx::kVec);
  TORCH_CHECK(vecs_per_row % 8 == 0, "vecs_per_row must be a multiple of 8");
  TORCH_CHECK(reinterpret_cast<uintptr_t>(scales.data_ptr()) % 4 == 0);
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t max_items = (num_tokens / 4 + desc.size(1)) * (vecs_per_row / 8);
  const int64_t num_wgs = std::clamp<int64_t>(
      eu_count * wgs_per_eu, 1, (max_items * 32 + wg - 1) / wg);
  constexpr auto kfn = silu_mxfp8_moe_quad<kFast>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      vecs_per_row,
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      static_cast<int>(inter / mx::kGroupSize));
}

// Tile mapping over the *padded* MoE row space, scales transposed in SLM.
// A work-group takes T padded rows at a time (each expert block starts on a
// multiple of 4 there, so every aligned 4-row quad is in one expert). Data is
// read row-contiguously as in variant 5 (a sub-group covers 32 vectors of one
// row); each lane parks its e8m0 byte in SLM at [k][row]. After the tile, the
// [k][quad] words are written as aligned uint32 stores; padding rows are 0.
constexpr int kTileMaxK = 64;
template <bool kFast, int kTileRows>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_tile(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int vecs_per_row,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  constexpr int T = kTileRows;
  constexpr int Q = T / 4;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto grp = sycl::ext::oneapi::this_work_item::get_work_group<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int lid = static_cast<int>(item.get_local_id(0));
  const int sg_id = static_cast<int>(sg.get_group_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  auto& sc = *sycl::ext::oneapi::group_local_memory_for_overwrite<uint32_t[kTileMaxK * Q]>(grp);
  auto& rmap = *sycl::ext::oneapi::group_local_memory_for_overwrite<int[T]>(grp);
  auto& qbase = *sycl::ext::oneapi::group_local_memory_for_overwrite<int[Q]>(grp);
  auto& qld = *sycl::ext::oneapi::group_local_memory_for_overwrite<int[Q]>(grp);
  uint8_t* scb = reinterpret_cast<uint8_t*>(&sc[0]);

  const int P = dst[num_experts];  // padded rows, multiple of 4
  const int tiles = (P + T - 1) / T;
  const int nwg = static_cast<int>(item.get_group_range(0));
  const int iters = T * vecs_per_row / mx::kWorkGroupSize;  // host checks divisibility
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);

  for (int tile = static_cast<int>(item.get_group(0)); tile < tiles; tile += nwg) {
    const int p0 = tile * T;
    if (lid < T) {
      const int p = p0 + lid;
      int real = -1;
      if (p < P) {
        int lo = 0, hi = num_experts + 1;  // last e with dst[e] <= p
        while (lo < hi) {
          const int mid = (lo + hi) >> 1;
          if (dst[mid] <= p) lo = mid + 1; else hi = mid;
        }
        const int e = lo - 1;
        const int d0 = dst[e];
        const int loc = p - d0;
        if (loc < src[e + 1] - src[e]) real = src[e] + loc;
        if ((lid & 3) == 0) {
          qbase[lid >> 2] = d0 * scale_k + loc;
          qld[lid >> 2] = dst[e + 1] - d0;
        }
      }
      rmap[lid] = real;
    }
    sycl::group_barrier(grp);

    for (int i = 0; i < iters; ++i) {
      const int tv = (i * (mx::kWorkGroupSize / 32) + sg_id) * 32;  // uniform
      const int rl = tv / vecs_per_row;
      const int col = tv - rl * vecs_per_row + lane;
      const int row = rmap[rl];
      uint8_t e8 = 0;
      if (row >= 0) {  // uniform
        const int gi = 2 * row * vecs_per_row + col;
        const vec_n_t<bf16, VEC> g = vin[gi];
        const vec_n_t<bf16, VEC> u = vin[gi + vecs_per_row];
        float res[VEC];
        float absmax = 0.0f;
#pragma unroll
        for (int k = 0; k < VEC; ++k) {
          const float gf = static_cast<float>(g.val[k]);
          const float uf = static_cast<float>(u.val[k]);
          float x;
          if constexpr (kFast) {
            x = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
          } else {
            x = (gf / (1.0f + sycl::exp(-gf))) * uf;
          }
          res[k] = x;
          absmax = sycl::fmax(absmax, sycl::fabs(x));
        }
        absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
        float inv_scale;
        const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
        e8 = vllm::MoEScaleLayout::encode(y_s);
        reinterpret_cast<mx::fp8x8_t*>(out)[row * vecs_per_row + col] =
            mx::mxfp8_pack8<fp8_t>(res, inv_scale);
      }
      if (col % mx::kLanesPerGroup == 0) {
        scb[(col / mx::kLanesPerGroup) * T + rl] = e8;
      }
    }
    sycl::group_barrier(grp);

    for (int w = lid; w < scale_k * Q; w += mx::kWorkGroupSize) {
      const int k = w / Q;
      const int q = w - k * Q;
      if (p0 + 4 * q < P) {
        const int64_t idx = static_cast<int64_t>(qbase[q]) +
                            static_cast<int64_t>(k) * qld[q];
        reinterpret_cast<uint32_t*>(scale_surface)[idx >> 2] = sc[k * Q + q];
      }
    }
    sycl::group_barrier(grp);
  }
}

template <bool kFast, int kTileRows>
void launch_tile(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  const int vecs_per_row = static_cast<int>(inter / mx::kVec);
  const int scale_k = static_cast<int>(inter / mx::kGroupSize);
  TORCH_CHECK(vecs_per_row % 32 == 0, "vecs_per_row must be a multiple of 32");
  TORCH_CHECK((kTileRows * vecs_per_row) % mx::kWorkGroupSize == 0, "tile must fill whole WG iterations");
  TORCH_CHECK(scale_k <= kTileMaxK, "inter too large for the SLM tile");
  TORCH_CHECK(reinterpret_cast<uintptr_t>(scales.data_ptr()) % 4 == 0);
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t max_tiles = (num_tokens + 3 * (desc.size(1) - 1) + kTileRows - 1) / kTileRows;
  const int64_t num_wgs = std::clamp<int64_t>(eu_count * wgs_per_eu, 1, max_tiles);
  constexpr auto kfn = silu_mxfp8_moe_tile<kFast, kTileRows>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      vecs_per_row,
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      scale_k);
}

// Lean variant (from the ISA review): fewer instructions per iteration.
//  - VPR (vectors per row) is a template constant and the loop walks 32-vector
//    blocks, so row / column come from a uniform division by a constant
//    (no emulated vector integer division).
//  - the expert lookup is a fixed, unrolled R-load compare issued together
//    with the input loads (no runtime loop with a load + wait per trip).
//  - 32-bit offsets everywhere (no 64-bit address math).
//  - the 8 fp8 bytes are assembled as two uint32 (no 64-bit shift chain),
//    round-to-odd done on the fp32 bit pattern (pack8_rto_bits, bit-exact).
template <int VPR, int R, bool kFast, int kStage>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_lean(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  constexpr int CB = VPR / 32;  // 32-vector blocks per row
  constexpr float fp8_max = vllm::fp8::fp8_max_f<fp8_t>::value;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  const int row_bound = sycl::min(sycl::max(src[num_experts], 0), num_tokens);
  const int blocks = row_bound * CB;
  const int sgs = static_cast<int>(item.get_global_range(0)) >> 5;
  const int gsg = (static_cast<int>(item.get_group(0)) << 3) +
                  static_cast<int>(sg.get_group_id()[0]);
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);
  auto* vout = reinterpret_cast<sycl::vec<uint32_t, 2>*>(out);
  const bool writer = (lane & 3) == 0;
  const int kl = lane >> 2;  // group within the block

  for (int b = gsg; b < blocks; b += sgs) {
    const int row = b / CB;  // uniform, constant divisor
    const int col = (b - row * CB) * 32 + lane;
    const int gi = row * (2 * VPR) + col;
    const vec_n_t<bf16, VEC> g = vin[gi];
    const vec_n_t<bf16, VEC> u = vin[gi + VPR];

    int cnt = 0;
    if constexpr (kStage != 1) {
#pragma unroll
      for (int i = 0; i < R; ++i) {
        const int idx = lane + 32 * i;
        const int sv = src[sycl::min(idx, num_experts)];
        cnt += (idx <= num_experts && sv <= row) ? 1 : 0;
      }
    }

    float res[VEC];
    float absmax = 0.0f;
#pragma unroll
    for (int k = 0; k < VEC; ++k) {
      const float gf = static_cast<float>(g.val[k]);
      const float uf = static_cast<float>(u.val[k]);
      float x;
      if constexpr (kFast) {
        x = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
      } else {
        x = (gf / (1.0f + sycl::exp(-gf))) * uf;
      }
      res[k] = x;
      absmax = sycl::fmax(absmax, sycl::fabs(x));
    }
    absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
    float inv_scale;
    const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);

    uint32_t w[2];
#pragma unroll
    for (int h = 0; h < 2; ++h) {
      uint32_t acc = 0;
#pragma unroll
      for (int k = 0; k < 4; ++k) {
        const float x = sycl::fmax(-fp8_max, sycl::fmin(res[h * 4 + k] * inv_scale, fp8_max));
#ifdef VLLM_FP8_QUANT_ASM_ENABLED
        const uint32_t xb = sycl::bit_cast<uint32_t>(x);
        const uint32_t t = (xb & ~0x1FFFu) | (((xb & 0x1FFFu) != 0u) ? 0x2000u : 0u);
        const uint32_t byte = vllm::fp8::fcvt_half_e4m3(
            static_cast<sycl::half>(sycl::bit_cast<float>(t)));
#else
        const uint32_t byte = sycl::bit_cast<uint8_t>(static_cast<fp8_t>(x));
#endif
        acc |= byte << (8 * k);
      }
      w[h] = acc;
    }
    vout[row * VPR + col] = sycl::vec<uint32_t, 2>(w[0], w[1]);

    if constexpr (kStage == 1) continue;  // probe: no scale side at all
    if constexpr (kStage == 3 || kStage == 4) {
      // probes: row-major scales (block b owns bytes [8b, 8b + 8)), no lookup
      const uint32_t e8 = vllm::MoEScaleLayout::encode(y_s);
      if constexpr (kStage == 3) {  // one lane, one 8-byte store
        uint32_t lo = 0, hi = 0;
#pragma unroll
        for (int q = 0; q < 4; ++q) {
          lo |= (sycl::select_from_group(sg, e8, q * 4) & 0xFFu) << (8 * q);
          hi |= (sycl::select_from_group(sg, e8, 16 + q * 4) & 0xFFu) << (8 * q);
        }
        if (lane == 0) reinterpret_cast<sycl::vec<uint32_t, 2>*>(scale_surface)[b] =
            sycl::vec<uint32_t, 2>(lo, hi);
      } else {  // same addresses, 8 lanes x 1 byte
        if (writer) scale_surface[b * 8 + kl] = static_cast<uint8_t>(e8);
      }
      continue;
    }
    const int e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
    const int s0 = src[e];
    const int s1 = src[e + 1];
    const int d0 = dst[e];
    const int ld = dst[e + 1] - d0;
    const int local = row - s0;
    if constexpr (kStage == 2) continue;  // probe: lookup, no store
    if (writer) {
      const int idx = d0 * scale_k + ((b - row * CB) * 8 + kl) * ld + local;
      scale_surface[idx] = vllm::MoEScaleLayout::encode(y_s);
      if (local == s1 - s0 - 1) {
        for (int m = 1; m < ld - local; ++m) scale_surface[idx + m] = 0;
      }
    }
  }
}

template <int VPR, bool kFast, int kStage = 0>
void launch_lean(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  TORCH_CHECK(inter / mx::kVec == VPR, "lean kernel is instantiated for VPR ", VPR);
  TORCH_CHECK(desc.size(1) <= 32 * kDescRegs, "too many experts");
  TORCH_CHECK(num_tokens * 2 * inter < (int64_t(1) << 31) &&
              scales.numel() < (int64_t(1) << 31), "32-bit offsets");
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t need = (num_tokens * VPR + wg - 1) / wg;
  const int64_t num_wgs = std::clamp<int64_t>(eu_count * wgs_per_eu, 1, need);
  constexpr auto kfn = silu_mxfp8_moe_lean<VPR, kDescRegs, kFast, kStage>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      static_cast<int>(inter / mx::kGroupSize));
}

// Quad-row variant: a sub-group takes 4 consecutive *padded* rows of one
// 32-vector column block, row by row (each row still a contiguous 512 B read).
// Padded quads are 4-byte aligned and inside one expert, so each writer lane
// builds the uint32 of its group's 4 scales in registers and issues one dword
// store: no byte stores (the measured cost), no shuffles, no SLM. Padding rows
// get scale 0, which also replaces the last-row zero fill.
template <int VPR, int R, bool kFast>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_quad4(
    uint8_t* __restrict__ out,
    uint8_t* __restrict__ scale_surface,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int num_tokens,
    const int* __restrict__ desc,
    const int num_experts,
    const int scale_k) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  constexpr int CB = VPR / 32;
  constexpr float fp8_max = vllm::fp8::fp8_max_f<fp8_t>::value;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int* src = desc;
  const int* dst = desc + num_experts + 1;

  const int quads = dst[num_experts] >> 2;
  const int items = quads * CB;
  const int sgs = static_cast<int>(item.get_global_range(0)) >> 5;
  const int gsg = (static_cast<int>(item.get_group(0)) << 3) +
                  static_cast<int>(sg.get_group_id()[0]);
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);
  auto* vout = reinterpret_cast<sycl::vec<uint32_t, 2>*>(out);
  auto* sc32 = reinterpret_cast<uint32_t*>(scale_surface);
  const int kl = lane >> 2;

  for (int it = gsg; it < items; it += sgs) {
    const int q = it / CB;  // uniform, constant divisor
    const int cb = it - q * CB;
    const int p = q << 2;
    const int col = cb * 32 + lane;

    int cnt = 0;
#pragma unroll
    for (int i = 0; i < R; ++i) {
      const int idx = lane + 32 * i;
      const int dv = dst[sycl::min(idx, num_experts)];
      cnt += (idx < num_experts && dv <= p) ? 1 : 0;  // e < num_experts
    }
    const int e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
    const int s0 = src[e];
    const int n_e = src[e + 1] - s0;
    const int d0 = dst[e];
    const int ld = dst[e + 1] - d0;
    const int local0 = p - d0;

    uint32_t word = 0;
#pragma unroll
    for (int r = 0; r < 4; ++r) {
      if (local0 + r < n_e) {  // uniform: real row
        const int row = s0 + local0 + r;
        const int gi = row * (2 * VPR) + col;
        const vec_n_t<bf16, VEC> g = vin[gi];
        const vec_n_t<bf16, VEC> u = vin[gi + VPR];
        float res[VEC];
        float absmax = 0.0f;
#pragma unroll
        for (int k = 0; k < VEC; ++k) {
          const float gf = static_cast<float>(g.val[k]);
          const float uf = static_cast<float>(u.val[k]);
          float x;
          if constexpr (kFast) {
            x = gf * sycl::native::recip(1.0f + sycl::native::exp(-gf)) * uf;
          } else {
            x = (gf / (1.0f + sycl::exp(-gf))) * uf;
          }
          res[k] = x;
          absmax = sycl::fmax(absmax, sycl::fabs(x));
        }
        absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
        float inv_scale;
        const float y_s = mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
        uint32_t w[2];
#pragma unroll
        for (int h = 0; h < 2; ++h) {
          uint32_t acc = 0;
#pragma unroll
          for (int k = 0; k < 4; ++k) {
            const float x = sycl::fmax(-fp8_max, sycl::fmin(res[h * 4 + k] * inv_scale, fp8_max));
#ifdef VLLM_FP8_QUANT_ASM_ENABLED
            const uint32_t xb = sycl::bit_cast<uint32_t>(x);
            const uint32_t t = (xb & ~0x1FFFu) | (((xb & 0x1FFFu) != 0u) ? 0x2000u : 0u);
            const uint32_t byte = vllm::fp8::fcvt_half_e4m3(
                static_cast<sycl::half>(sycl::bit_cast<float>(t)));
#else
            const uint32_t byte = sycl::bit_cast<uint8_t>(static_cast<fp8_t>(x));
#endif
            acc |= byte << (8 * k);
          }
          w[h] = acc;
        }
        vout[row * VPR + col] = sycl::vec<uint32_t, 2>(w[0], w[1]);
        word |= static_cast<uint32_t>(vllm::MoEScaleLayout::encode(y_s)) << (8 * r);
      }
    }
    if ((lane & 3) == 0) {
      sc32[(d0 * scale_k + (cb * 8 + kl) * ld + local0) >> 2] = word;
    }
  }
}

template <int VPR, bool kFast>
void launch_quad4(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  TORCH_CHECK(inter / mx::kVec == VPR, "quad4 kernel is instantiated for VPR ", VPR);
  TORCH_CHECK(desc.size(1) <= 32 * kDescRegs, "too many experts");
  TORCH_CHECK(reinterpret_cast<uintptr_t>(scales.data_ptr()) % 4 == 0);
  TORCH_CHECK(num_tokens * 2 * inter < (int64_t(1) << 31) &&
              scales.numel() < (int64_t(1) << 31), "32-bit offsets");
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t max_items = (num_tokens / 4 + desc.size(1)) * (VPR / 32);
  const int64_t num_wgs = std::clamp<int64_t>(
      eu_count * wgs_per_eu, 1, (max_items * 32 + wg - 1) / wg);
  constexpr auto kfn = silu_mxfp8_moe_quad4<VPR, kDescRegs, kFast>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<uint8_t*>(out.data_ptr()),
      reinterpret_cast<uint8_t*>(scales.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      static_cast<int>(num_tokens),
      desc.data_ptr<int>(),
      static_cast<int>(desc.size(1) - 1),
      static_cast<int>(inter / mx::kGroupSize));
}

// General quad4 (the form ported to the repo): runtime vecs_per_row with a
// masked tail block, R lookup loads (num_experts <= 32 * R), repo math
// (precise exp, mx::mxfp8_pack8), SwiGLU limit.
template <typename out_t, int R, int kOpt>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::work_group_size<mx::kWorkGroupSize>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void silu_mxfp8_moe_quad4g(
    out_t* __restrict__ out,
    const sycl::ext::oneapi::bfloat16* __restrict__ input,
    const int vecs_per_row,
    const int num_tokens,
    const vllm::MoEScaleLayout moe_layout,
    const float swiglu_limit) {
  using bf16 = sycl::ext::oneapi::bfloat16;
  constexpr int VEC = mx::kVec;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const auto sg = item.get_sub_group();
  const int lane = static_cast<int>(sg.get_local_id()[0]);
  const int num_experts = moe_layout.num_experts;
  const int scale_k = moe_layout.scale_k;
  const int* src = moe_layout.desc;
  const int* dst = moe_layout.desc + num_experts + 1;
  auto* sc32 = reinterpret_cast<uint32_t*>(moe_layout.scale_e8m0);

  const int col_blocks = (vecs_per_row + 31) >> 5;
  const int items = (dst[num_experts] >> 2) * col_blocks;
  const int sgs = static_cast<int>(item.get_global_range(0)) >> 5;
  const int gsg = static_cast<int>(item.get_group(0)) *
                      (mx::kWorkGroupSize >> 5) +
                  static_cast<int>(sg.get_group_id()[0]);
  const auto* vin = reinterpret_cast<const vec_n_t<bf16, VEC>*>(input);

  for (int it = gsg; it < items; it += sgs) {
    const int q = it / col_blocks;  // uniform
    const int cb = it - q * col_blocks;
    const int p = q << 2;  // first padded row of the quad
    const int col = (cb << 5) + lane;
    const bool in_row = col < vecs_per_row;  // tail block mask (whole groups)

    // Expert e owning padded row p: count of e < E with dst[e] <= p, minus 1.
    int cnt = 0;
#pragma unroll
    for (int i = 0; i < R; ++i) {
      const int idx = lane + 32 * i;
      const int dv = dst[sycl::min(idx, num_experts)];
      cnt += (idx < num_experts && dv <= p) ? 1 : 0;
    }
    const int e = sycl::reduce_over_group(sg, cnt, sycl::plus<int>()) - 1;
    const int s0 = src[e];
    const int n_e = src[e + 1] - s0;
    const int d0 = dst[e];
    const int ld = dst[e + 1] - d0;
    const int local0 = p - d0;

    uint32_t word = 0;
#pragma unroll
    for (int r = 0; r < 4; ++r) {
      const int row = s0 + local0 + r;
      if (local0 + r < n_e && row < num_tokens) {  // uniform: a routed row
        float res[VEC];
        float absmax = 0.0f;
        if (in_row) {
          const int gi = row * 2 * vecs_per_row + col;
          const vec_n_t<bf16, VEC> g = vin[gi];
          const vec_n_t<bf16, VEC> u = vin[gi + vecs_per_row];
#pragma unroll
          for (int k = 0; k < VEC; ++k) {
            float gf = static_cast<float>(g.val[k]);
            float uf = static_cast<float>(u.val[k]);
            if (swiglu_limit < vllm::kSwigluLimitDisabled) {
              gf = vllm::swiglu_clamp_gate(gf, swiglu_limit);
              uf = vllm::swiglu_clamp_up(uf, swiglu_limit);
            }
            res[k] = (gf / (1.0f + sycl::exp(-gf))) * uf;
            absmax = sycl::fmax(absmax, sycl::fabs(res[k]));
          }
        }
        absmax = mx::group_absmax(sg, absmax, mx::kLanesPerGroup);
        float inv_scale;
        const float y_s = mx::mxfp8_scale<out_t>(absmax, inv_scale);
        if (in_row) {
          if constexpr (kOpt & 1) {  // two uint32, bit-pattern round-to-odd
            constexpr float fp8_max = vllm::fp8::fp8_max_f<out_t>::value;
            uint32_t w[2];
#pragma unroll
            for (int h = 0; h < 2; ++h) {
              uint32_t acc = 0;
#pragma unroll
              for (int k = 0; k < 4; ++k) {
                const float x = sycl::fmax(-fp8_max, sycl::fmin(res[h * 4 + k] * inv_scale, fp8_max));
#ifdef VLLM_FP8_QUANT_ASM_ENABLED
                const uint32_t xb = sycl::bit_cast<uint32_t>(x);
                const uint32_t t = (xb & ~0x1FFFu) | (((xb & 0x1FFFu) != 0u) ? 0x2000u : 0u);
                const uint32_t byte = vllm::fp8::fcvt_half_e4m3(
                    static_cast<sycl::half>(sycl::bit_cast<float>(t)));
#else
                const uint32_t byte = sycl::bit_cast<uint8_t>(static_cast<out_t>(x));
#endif
                acc |= byte << (8 * k);
              }
              w[h] = acc;
            }
            reinterpret_cast<sycl::vec<uint32_t, 2>*>(out)[row * vecs_per_row + col] =
                sycl::vec<uint32_t, 2>(w[0], w[1]);
          } else {
            reinterpret_cast<mx::fp8x8_t*>(out)[row * vecs_per_row + col] =
                mx::mxfp8_pack8<out_t>(res, inv_scale);
          }
        }
        word |= static_cast<uint32_t>(vllm::MoEScaleLayout::encode(y_s)) << (8 * r);
      }
    }
    if (in_row && (lane & 3) == 0) {
      const int k = (col >> 2);
      sc32[(d0 * scale_k + k * ld + local0) >> 2] = word;
    }
  }
}

template <int R, int kOpt = 0>
void launch_quad4g(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t wgs_per_eu,
    double swiglu_limit) {
  const int64_t num_tokens = input.size(0);
  const int64_t inter = out.size(1);
  const int vecs_per_row = static_cast<int>(inter / mx::kVec);
  auto& queue = vllm::xpu::vllmGetQueue();
  const int64_t eu_count =
      queue.get_device().get_info<sycl::info::device::max_compute_units>();
  const auto layout = vllm::make_moe_scale_layout(
      scales, desc, static_cast<int>(inter / mx::kGroupSize), num_tokens);
  TORCH_CHECK(layout.num_experts <= 32 * R);
  const int64_t wg = mx::kWorkGroupSize;
  const int64_t col_blocks = (vecs_per_row + 31) / 32;
  const int64_t max_items = (num_tokens + 3 * layout.num_experts + 3) / 4 * col_blocks;
  const int64_t num_wgs = std::clamp<int64_t>(
      eu_count * wgs_per_eu, 1, (max_items * 32 + wg - 1) / wg);
  constexpr auto kfn = silu_mxfp8_moe_quad4g<at::Float8_e4m3fn, R, kOpt>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      queue,
      sycl::nd_range<1>(num_wgs * wg, wg),
      0,
      reinterpret_cast<at::Float8_e4m3fn*>(out.data_ptr()),
      reinterpret_cast<const sycl::ext::oneapi::bfloat16*>(input.data_ptr()),
      vecs_per_row,
      static_cast<int>(num_tokens),
      layout,
      static_cast<float>(swiglu_limit));
}

// variant: 0 = repo kernel, else (U, fast, sg-lookup) per the table below.
// wgs_per_eu: 0 = repo launch size (eu_count * 2048 / 256 = 8 per EU).
void run(
    torch::Tensor& out,
    const torch::Tensor& input,
    torch::Tensor& scales,
    const torch::Tensor& desc,
    int64_t variant,
    int64_t wgs_per_eu,
    const std::optional<torch::Tensor>& aux) {
  TORCH_CHECK(input.scalar_type() == torch::kBFloat16 && input.is_contiguous());
  TORCH_CHECK(out.scalar_type() == torch::kFloat8_e4m3fn && out.is_contiguous());
  const at::DeviceGuard guard(input.device());
  if (wgs_per_eu <= 0) wgs_per_eu = 2048 / mx::kWorkGroupSize;
  switch (variant) {
    case 0:
      silu_opt_ref::silu_and_mul_per_block_quant(
          out, input, scales, 32, std::nullopt, false, true, desc,
          std::nullopt, std::nullopt);
      return;
    case 1: return launch<1, false, false>(out, input, scales, desc, wgs_per_eu);
    case 2: return launch<1, false, true>(out, input, scales, desc, wgs_per_eu);
    case 3: return launch<2, false, true>(out, input, scales, desc, wgs_per_eu);
    case 4: return launch<4, false, true>(out, input, scales, desc, wgs_per_eu);
    case 5: return launch<1, true, true>(out, input, scales, desc, wgs_per_eu);
    case 6: return launch<2, true, true>(out, input, scales, desc, wgs_per_eu);
    case 7: return launch<4, true, true>(out, input, scales, desc, wgs_per_eu);
    case 8: return launch<1, true, true, true>(out, input, scales, desc, wgs_per_eu);
    case 9: return launch<2, true, true, true>(out, input, scales, desc, wgs_per_eu);
    case 10: return launch<1, true, true, false, true>(out, input, scales, desc, wgs_per_eu);
    case 11: return launch<2, true, true, false, true>(out, input, scales, desc, wgs_per_eu);
    case 12: return launch<1, false, true, false, true>(out, input, scales, desc, wgs_per_eu);
    case 13: return launch<1, true, 2>(out, input, scales, desc, wgs_per_eu);
    case 14: return launch<2, true, 2>(out, input, scales, desc, wgs_per_eu);
    case 15: return launch<1, false, 2>(out, input, scales, desc, wgs_per_eu);
    case 92: return launch<1, true, 1, false, false, 3>(out, input, scales, desc, wgs_per_eu);
    case 20: return launch_colown<true, 16>(out, input, scales, desc, wgs_per_eu);
    case 21: return launch_colown<true, 64>(out, input, scales, desc, wgs_per_eu);
    case 22: return launch_colown<true, 256>(out, input, scales, desc, wgs_per_eu);
    case 23: return launch_colown<false, 64>(out, input, scales, desc, wgs_per_eu);
    case 93: return launch<1, true, 1, false, false, 4>(out, input, scales, desc, wgs_per_eu);
    case 94: return launch<1, true, 1, false, false, 5>(out, input, scales, desc, wgs_per_eu);
    case 95: return launch<1, true, 1, false, false, 6>(out, input, scales, desc, wgs_per_eu);
    case 16: return launch<1, true, 3, false, true>(out, input, scales, desc, wgs_per_eu);
    case 17: return launch<1, true, 3, false, false>(out, input, scales, desc, wgs_per_eu);
    case 18: return launch<1, true, 4>(out, input, scales, desc, wgs_per_eu);
    case 19: return launch<1, false, 4>(out, input, scales, desc, wgs_per_eu);
    case 24: return launch<1, true, 5>(out, input, scales, desc, wgs_per_eu);
    case 25: return launch<1, false, 5>(out, input, scales, desc, wgs_per_eu);
    case 30: return launch_quad<true>(out, input, scales, desc, wgs_per_eu);
    case 31: return launch_quad<false>(out, input, scales, desc, wgs_per_eu);
    case 26:
    case 27: {
      TORCH_CHECK(aux.has_value() && aux->scalar_type() == torch::kInt32);
      const int* ri = aux->data_ptr<int>();
      if (variant == 26) return launch<1, true, 6>(out, input, scales, desc, wgs_per_eu, ri);
      return launch<1, false, 6>(out, input, scales, desc, wgs_per_eu, ri);
    }
    case 40: return launch_tile<true, 16>(out, input, scales, desc, wgs_per_eu);
    case 41: return launch_tile<false, 16>(out, input, scales, desc, wgs_per_eu);
    case 42: return launch_tile<true, 32>(out, input, scales, desc, wgs_per_eu);
    case 43: return launch_tile<true, 64>(out, input, scales, desc, wgs_per_eu);
    case 44: return launch_tile<true, 128>(out, input, scales, desc, wgs_per_eu);
    case 45: return launch_tile<true, 8>(out, input, scales, desc, wgs_per_eu);
    case 46: return launch_tile<false, 8>(out, input, scales, desc, wgs_per_eu);
    case 50: return launch<1, true, 1, false, false, 0, 1>(out, input, scales, desc, wgs_per_eu);
    case 51: return launch<1, true, 1, false, false, 0, 2>(out, input, scales, desc, wgs_per_eu);
    case 52: return launch<1, true, 1, false, false, 0, 4>(out, input, scales, desc, wgs_per_eu);
    case 53: return launch<1, true, 1, false, false, 0, 0, true>(out, input, scales, desc, wgs_per_eu);
    case 54: return launch<2, true, 1, false, false, 0, 0, true>(out, input, scales, desc, wgs_per_eu);
    case 55: return launch<4, true, 1, false, false, 0, 0, true>(out, input, scales, desc, wgs_per_eu);
    case 60: return launch<2, true, 1, false, false, 7>(out, input, scales, desc, wgs_per_eu);
    case 61: return launch<3, true, 1, false, false, 7>(out, input, scales, desc, wgs_per_eu);
    case 62: return launch<4, true, 1, false, false, 7>(out, input, scales, desc, wgs_per_eu);
    case 63: return launch<2, true, 1, false, false, 7, 0, true>(out, input, scales, desc, wgs_per_eu);
    case 64: return launch<4, true, 1, false, false, 7, 0, true>(out, input, scales, desc, wgs_per_eu);
    case 70: return launch_lean<96, true>(out, input, scales, desc, wgs_per_eu);
    case 71: return launch_lean<96, false>(out, input, scales, desc, wgs_per_eu);
    case 96: return launch_lean<96, true, 1>(out, input, scales, desc, wgs_per_eu);
    case 97: return launch_lean<96, true, 2>(out, input, scales, desc, wgs_per_eu);
    case 98: return launch_lean<96, true, 3>(out, input, scales, desc, wgs_per_eu);
    case 99: return launch_lean<96, true, 4>(out, input, scales, desc, wgs_per_eu);
    case 80: return launch_quad4<96, true>(out, input, scales, desc, wgs_per_eu);
    case 81: return launch_quad4<96, false>(out, input, scales, desc, wgs_per_eu);
    case 82: return launch_quad4g<4>(out, input, scales, desc, wgs_per_eu, vllm::kSwigluLimitDisabled);
    case 83: return launch_quad4g<8>(out, input, scales, desc, wgs_per_eu, vllm::kSwigluLimitDisabled);
    case 84: return launch_quad4g<4, 1>(out, input, scales, desc, wgs_per_eu, vllm::kSwigluLimitDisabled);
    case 90: return launch<1, true, true, false, false, 1>(out, input, scales, desc, wgs_per_eu);
    case 91: return launch<1, true, true, false, false, 2>(out, input, scales, desc, wgs_per_eu);
    default: TORCH_CHECK(false, "unknown variant ", variant);
  }
}

}  // namespace silu_opt

TORCH_LIBRARY(silu_opt, m) {
  m.def(
      "run(Tensor! out, Tensor input, Tensor! scales, Tensor desc, int variant, "
      "int wgs_per_eu, Tensor? aux=None) -> ()");
}
TORCH_LIBRARY_IMPL(silu_opt, XPU, m) { m.impl("run", &silu_opt::run); }

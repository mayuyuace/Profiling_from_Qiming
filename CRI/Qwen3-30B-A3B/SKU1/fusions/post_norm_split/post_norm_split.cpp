// SPDX-License-Identifier: Apache-2.0
// Post-attention norm split in two kernels, so the normalized bf16 hidden
// states (dead after the router GEMM and the w13 mxfp8 quant) are never
// written. Replaces, in an mxfp8 MoE layer:
//
//   fused_add_rms_norm(hidden, residual, w)      residual += hidden; hidden = norm
//   per_token_group_fp8_quant(hidden -> xq, xs)  mxfp8, e8m0 row-major (w13 quant)
//   F.linear(hidden, gate.weight)                router logits, bf16
//
// with
//
//   K1 PostNormMx:     residual += hidden (in place); xq, xs = mxfp8(norm);
//                      inv_rms[row]. Same structure and math as
//                      fused_add_rms_norm_kernel<bf16, 8, true, KeepVecs=1>
//                      (one 256-wide work-group per row at hidden 2048) and as
//                      per_token_group_quant_mxfp8_kernel, so every output is
//                      bit-identical to the two kernels it replaces.
//   K2 RouterGemmNorm: logits = bf16(A @ gate.weight^T) with A rebuilt from the
//                      residual in registers: A = bf16(residual * inv_rms * w),
//                      the expression fused_add_rms_norm stores.
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/grf_size_properties.hpp>

#include <cute/tensor.hpp>
#include <cute/util/compat.hpp>

#include <ATen/DeviceGuard.h>
#include <torch/all.h>
#include <torch/library.h>

#include "quantization/mx_quant_utils.h"
#include "quantization/utils.h"
#include "sycl_launch.h"
#include "utils.h"

namespace pns {

using bf16s = sycl::ext::oneapi::bfloat16;
using fp8_t = at::Float8_e4m3fn;
constexpr int kWidth = 8;  // bf16 per 16-byte vector, as fused_add_rms_norm
using vec_t = ::vec_n_t<bf16s, kWidth>;

// ---------------------------------------------------------------- K1 -------
// SG: fused_add_rms_norm runs SIMD16 (KeepVecs = 1) from 256 tokens on and
// SIMD32 (KeepVecs = 0) below; the work-group reduction order follows the
// sub-group size, so K1 takes the same one to reproduce inv_rms bit for bit.
template <int SG>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((sycl::ext::oneapi::experimental::sub_group_size<SG>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<3>))
void PostNormMx(
    const bf16s* __restrict__ input,  // [m, hidden], row stride input_stride
    bf16s* __restrict__ residual,     // [m, hidden], in place
    const int64_t input_stride,
    const bf16s* __restrict__ weight,  // [hidden]
    const float epsilon,
    const int hidden_size,
    const float weight_bias,
    uint8_t* __restrict__ xq,       // [m, hidden] e4m3
    uint8_t* __restrict__ xs,       // [m, hidden / 32] e8m0, row-major
    float* __restrict__ inv_rms,    // [m]
    const float quant_eps,
    const int write_normed,         // debug: also store the bf16 norm to input
    bf16s* __restrict__ normed) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<3>();
  const int lid = item.get_local_id(2);
  const int64_t row = item.get_group(2);
  const int vec_hidden_size = hidden_size / kWidth;
  const int64_t vec_input_stride = input_stride / kWidth;
  auto* __restrict__ input_v = reinterpret_cast<const vec_t*>(input);
  auto* __restrict__ residual_v = reinterpret_cast<vec_t*>(residual);
  auto* __restrict__ weight_v = reinterpret_cast<const vec_t*>(weight);

  // fused_add_rms_norm_kernel, KeepVecs = 1 (launched with vec_hidden_size
  // work-items, so every work-item owns exactly vector lid).
  float variance = 0.0f;
  vec_t cached;
  const bool live = lid < vec_hidden_size;
  if (live) {
    vec_t temp = input_v[row * vec_input_stride + lid];
    vec_t res = residual_v[row * vec_hidden_size + lid];
#pragma unroll
    for (int i = 0; i < kWidth; i++) {
      temp.val[i] += res.val[i];
      float x = static_cast<float>(temp.val[i]);
      variance += x * x;
    }
    residual_v[row * vec_hidden_size + lid] = temp;
    cached = temp;
  }
  variance = sycl::reduce_over_group(
      sycl::ext::oneapi::this_work_item::get_work_group<3>(), variance,
      sycl::plus<>());
  const float s_var = sycl::rsqrt(variance / hidden_size + epsilon);
  if (lid == 0) inv_rms[row] = s_var;

  // per_token_group_quant_mxfp8_kernel on the bf16 norm (never stored).
  float x[kWidth];
  float absmax = quant_eps;
  if (live) {
    const vec_t w = weight_v[lid];
    vec_t out;
#pragma unroll
    for (int i = 0; i < kWidth; i++) {
      const float v = static_cast<float>(cached.val[i]);
      out.val[i] = static_cast<bf16s>(
          v * s_var * (static_cast<float>(w.val[i]) + weight_bias));
      x[i] = static_cast<float>(out.val[i]);
      absmax = sycl::fmax(absmax, sycl::fabs(x[i]));
    }
    if (write_normed) {
      reinterpret_cast<vec_t*>(normed)[row * vec_hidden_size + lid] = out;
    }
  }
  auto sg = item.get_sub_group();
  absmax = vllm::mx::group_absmax(sg, absmax, vllm::mx::kLanesPerGroup);
  float inv_scale;
  const float y_s = vllm::mx::mxfp8_scale<fp8_t>(absmax, inv_scale);
  // Every 16 lanes = 4 groups: lane 0 of each 16 stores their 4 e8m0 bytes.
  const uint32_t e = (sycl::bit_cast<uint32_t>(y_s) >> 23) & 0xFFu;
  const uint32_t e1 = sycl::shift_group_left(sg, e, 4);
  const uint32_t e2 = sycl::shift_group_left(sg, e, 8);
  const uint32_t e3 = sycl::shift_group_left(sg, e, 12);
  if (!live) return;
  const int groups_per_row = hidden_size / 32;
  if (sg.get_local_linear_id() % 16 == 0) {
    const int g = lid / vllm::mx::kLanesPerGroup;
    uint8_t* srow = xs + row * groups_per_row;
    if (g + 4 <= groups_per_row) {
      reinterpret_cast<uint32_t*>(srow)[g / 4] = e | (e1 << 8) | (e2 << 16) | (e3 << 24);
    } else {
      const uint32_t b[4] = {e, e1, e2, e3};
      for (int i = 0; i < 4 && g + i < groups_per_row; ++i) srow[g + i] = uint8_t(b[i]);
    }
  }
  reinterpret_cast<vllm::mx::fp8x8_t*>(xq)[row * vec_hidden_size + lid] =
      vllm::mx::mxfp8_pack8<fp8_t, /*EXACT_IN_FP16=*/true>(x, inv_scale);
}

// ---------------------------------------------------------------- K2 -------
using namespace cute;

template <class ATensor, class BTensor, class DTensor, class TiledMMA, int PrefetchDist, bool Norm>
void router_device(ATensor const& A, BTensor const& B, DTensor const& D, TiledMMA const& mma,
                   const float* inv_rms, const bf16s* nw, float weight_bias) {
  auto item = sycl::ext::oneapi::this_work_item::get_nd_item<2>();
  auto sg = item.get_sub_group();
  const int wg_m = int(item.get_group(1));
  const int wg_n = int(item.get_group(0));
  const int local_id = int(item.get_local_id(0));
  const int l = int(sg.get_local_linear_id());
  const int sg_id = int(sg.get_group_linear_id());

  auto wg_tile = mma.tile_mnk();
  constexpr int WM = decltype(get<0>(mma.tile_mnk()))::value;
  constexpr int WK = decltype(get<2>(mma.tile_mnk()))::value;
  using ThrLayout = typename TiledMMA::ThrLayoutVMNK;
  constexpr int SGN = decltype(get<2>(ThrLayout{}.shape()))::value;
  constexpr int NSG = decltype(size(ThrLayout{}))::value / 16;
  constexpr int SGM_ROWS = WM / (NSG / SGN);
  static_assert(WK == 32, "lane l holds A columns k0 + l and k0 + 16 + l");

  Tensor cA = make_identity_tensor(A.shape());
  Tensor cB = make_identity_tensor(B.shape());
  Tensor cD = make_identity_tensor(D.shape());
  auto wg_coord = make_coord(wg_m, wg_n, 0);
  Tensor gA = local_tile(cA, select<0, 2>(wg_tile), make_coord(wg_m, _));
  Tensor gB = local_tile(cB, select<1, 2>(wg_tile), make_coord(wg_n, _));
  Tensor gD = local_tile(cD, wg_tile, wg_coord, Step<_1, _1, X>{});

  auto copy_a = make_block_2d_copy_A(mma, A);
  auto copy_b = make_block_2d_copy_B(mma, B);
  auto copy_d = make_block_2d_copy_D(mma, D);
  auto thr_mma = mma.get_slice(local_id);
  auto thr_copy_a = copy_a.get_slice(local_id);
  auto thr_copy_b = copy_b.get_slice(local_id);
  auto tCrA = thr_mma.partition_sg_fragment_A(gA(_, _, 0));
  auto tCrB = thr_mma.partition_sg_fragment_B(gB(_, _, 0));
  auto tArA = thr_copy_a.partition_sg_fragment_D(gA(_, _, 0));
  auto tBrB = thr_copy_b.partition_sg_fragment_D(gB(_, _, 0));
  Tensor tAgA = thr_copy_a.partition_S(gA);
  Tensor tBgB = thr_copy_b.partition_S(gB);
  Tensor tCrC = partition_fragment_C(mma, select<0, 1>(wg_tile));
  Tensor tCgD = thr_mma.partition_C(gD);
  auto prefetch_a = make_block_2d_prefetch(copy_a);
  auto prefetch_b = make_block_2d_prefetch(copy_b);
  auto thr_prefetch_A = prefetch_a.get_slice(local_id);
  auto thr_prefetch_B = prefetch_b.get_slice(local_id);
  auto pAgA = thr_prefetch_A.partition_S(gA);
  auto pBgB = thr_prefetch_B.partition_S(gB);

  // inv_rms of this sub-group's rows, in registers
  const int m_rows = int(shape<0>(A));
  const int row0 = wg_m * WM + (sg_id / SGN) * SGM_ROWS;
  float rr[SGM_ROWS];
  if constexpr (Norm) {
    CUTE_UNROLL
    for (int i = 0; i < SGM_ROWS; ++i) rr[i] = row0 + i < m_rows ? inv_rms[row0 + i] : 0.f;
  }
  auto tv = tCrA.tv_layout();
  constexpr int kAVals = decltype(size(tCrA.tensor()))::value;

  constexpr SPIRVScope barrier_scope = ScopeWorkgroup;
  const int k_tile_count = ceil_div(shape<1>(A), WK);
  int k_tile_prefetch = 0;
  clear(tCrC);
  CUTE_UNROLL
  for (; k_tile_prefetch < PrefetchDist; k_tile_prefetch++) {
    prefetch(prefetch_a, pAgA(_, _, _, k_tile_prefetch));
    prefetch(prefetch_b, pBgB(_, _, _, k_tile_prefetch));
  }
  for (int k_tile = 0; k_tile < k_tile_count; k_tile++, k_tile_prefetch++) {
    barrier_arrive(barrier_scope);
    copy(copy_a, tAgA(_, _, _, k_tile), tArA);
    copy(copy_b, tBgB(_, _, _, k_tile), tBrB);
    prefetch(prefetch_a, pAgA(_, _, _, k_tile_prefetch));
    prefetch(prefetch_b, pBgB(_, _, _, k_tile_prefetch));
    reorder(tArA, tCrA);
    if constexpr (Norm) {
      const float w0 = static_cast<float>(nw[k_tile * WK + l]) + weight_bias;
      const float w1 = static_cast<float>(nw[k_tile * WK + 16 + l]) + weight_bias;
      CUTE_UNROLL
      for (int v = 0; v < kAVals; ++v) {
        auto c = tv(0, v);  // lane 0 coordinates; lane l adds l to k
        const int r = int(get<0>(c));
        const int kk = int(get<1>(c));
        const float wk = kk < 16 ? w0 : w1;
        // sycl::bfloat16 converts with the hardware instructions; cute's
        // bfloat16_t(float) rounds in software. Same round-to-nearest-even.
        const float z = static_cast<float>(sycl::bit_cast<bf16s>(tCrA(v)));
        tCrA(v) = sycl::bit_cast<bfloat16_t>(bf16s(z * rr[r] * wk));
      }
    }
    reorder(tBrB, tCrB);
    gemm(mma, tCrA, tCrB, tCrC);
    barrier_wait(barrier_scope);
  }
  auto tCrD = make_fragment_like<bfloat16_t>(tCrC);
  CUTE_UNROLL
  for (int i = 0; i < size(tCrC); ++i) tCrD(i) = sycl::bit_cast<bfloat16_t>(bf16s(float(tCrC(i))));
  copy(copy_d, tCrD, tCgD);
}

template <int WM, int WN, int SM, int SN, int PF, bool Norm> class RouterGemmNorm;

template <int WM, int WN, int SM, int SN, int PF, bool Norm>
void launch_router(sycl::queue& q, const bfloat16_t* a, const bfloat16_t* w, bfloat16_t* d, int m, int n,
                   int k, const float* inv_rms, const bf16s* nw, float weight_bias) {
  auto A = make_tensor(make_gmem_ptr(a), make_layout(make_shape(m, k), make_stride(k, _1{})));
  auto B = make_tensor(make_gmem_ptr(w), make_layout(make_shape(n, k), make_stride(k, _1{})));
  auto D = make_tensor(make_gmem_ptr(d), make_layout(make_shape(m, n), make_stride(n, _1{})));
  using Atom = MMA_Atom<XE_DPAS_TT<8, float, bfloat16_t>>;
  using WGTile = Shape<Int<WM>, Int<WN>, _32>;
  using SGLayout = Layout<Shape<Int<SM>, Int<SN>, _1>, Stride<Int<SN>, _1, _0>>;
  using MMA = typename TiledMMAHelper<Atom, Layout<WGTile>, SGLayout>::TiledMMA;
  MMA mma{};
  sycl::range<2> local = {size_t(size(mma)), 1};
  sycl::range<2> global = {local[0] * size_t(ceil_div(n, WN)), size_t(ceil_div(m, WM))};
  namespace syclex = sycl::ext::oneapi::experimental;
  namespace intelex = sycl::ext::intel::experimental;
  syclex::properties props{syclex::sub_group_size<16>, intelex::grf_size<256>};
  q.parallel_for<RouterGemmNorm<WM, WN, SM, SN, PF, Norm>>(
      sycl::nd_range<2>(global, local), props, [=](auto) {
        router_device<decltype(A), decltype(B), decltype(D), MMA, PF, Norm>(A, B, D, mma, inv_rms, nw,
                                                                             weight_bias);
      });
}

}  // namespace pns

// input [m, H] bf16 (read only), residual [m, H] bf16 (in place), weight [H],
// xq [m, H] e4m3, xs [m, H / 32] e8m0, inv_rms [m] fp32. normed (optional,
// debug) receives the bf16 norm.
void post_norm_mx(const torch::Tensor& input, torch::Tensor& residual, const torch::Tensor& weight,
                  double eps, torch::Tensor& xq, torch::Tensor& xs, torch::Tensor& inv_rms,
                  const c10::optional<torch::Tensor>& normed) {
  const int64_t m = input.size(0);
  const int hidden = input.size(1);
  TORCH_CHECK(input.scalar_type() == at::kBFloat16 && residual.scalar_type() == at::kBFloat16 &&
              weight.scalar_type() == at::kBFloat16);
  TORCH_CHECK(hidden % 32 == 0 && hidden / pns::kWidth <= 512, "KeepVecs = 1 shapes only");
  TORCH_CHECK(input.stride(1) == 1 && input.stride(0) % pns::kWidth == 0 && residual.is_contiguous() &&
              xq.is_contiguous() && xs.is_contiguous() && inv_rms.is_contiguous());
  if (m == 0) return;
  const at::DeviceGuard g(input.device());
  auto& q = vllm::xpu::vllmGetQueue();
  const int vh = hidden / pns::kWidth;
  sycl::range<3> block(1, 1, vh), grid(1, 1, m);
  auto launch = [&](auto sg_tag) {
  constexpr auto kfn = pns::PostNormMx<decltype(sg_tag)::value>;
  vllm::xpu::sycl_kernel_submit<kfn>(
      q, sycl::nd_range<3>(grid * block, block), sizeof(float),
      reinterpret_cast<const pns::bf16s*>(input.data_ptr()), reinterpret_cast<pns::bf16s*>(residual.data_ptr()),
      input.stride(0), reinterpret_cast<const pns::bf16s*>(weight.data_ptr()), static_cast<float>(eps), hidden,
      0.0f, reinterpret_cast<uint8_t*>(xq.data_ptr()), reinterpret_cast<uint8_t*>(xs.data_ptr()),
      inv_rms.data_ptr<float>(), 1e-10f, normed.has_value() ? 1 : 0,
      normed.has_value() ? reinterpret_cast<pns::bf16s*>(normed->data_ptr()) : nullptr);
  };
  // As call_fused_add_rms_norm_kernel: KeepVecs = 1 (SIMD16) needs >= 256 tokens.
  if (m >= 256) {
    launch(std::integral_constant<int, 16>{});
  } else {
    launch(std::integral_constant<int, 32>{});
  }
}

// logits [m, E] = bf16(A @ gate_w^T), A = norm (from residual, inv_rms, weight)
// when norm, else A = x as is (plain router GEMM, for reference).
void router_gemm(const torch::Tensor& x, const c10::optional<torch::Tensor>& inv_rms,
                 const c10::optional<torch::Tensor>& weight, const torch::Tensor& gate_w,
                 torch::Tensor& logits, int64_t cfg) {
  TORCH_CHECK(x.is_contiguous() && gate_w.is_contiguous() && logits.is_contiguous());
  const int m = x.size(0), k = x.size(1), n = gate_w.size(0);
  TORCH_CHECK(gate_w.size(1) == k && logits.size(0) == m && logits.size(1) == n);
  const at::DeviceGuard g(x.device());
  auto& q = vllm::xpu::vllmGetQueue();
  using bf = cute::bfloat16_t;
  auto a = static_cast<const bf*>(x.data_ptr());
  auto w = static_cast<const bf*>(gate_w.data_ptr());
  auto d = static_cast<bf*>(logits.data_ptr());
  const bool norm = inv_rms.has_value();
  const float* ir = norm ? inv_rms->data_ptr<float>() : nullptr;
  auto nw = norm ? reinterpret_cast<const pns::bf16s*>(weight->data_ptr()) : nullptr;
#define PNS_CFG(N, WM, WN, SM, SN)                                                        \
  case N:                                                                                 \
    if (norm)                                                                             \
      pns::launch_router<WM, WN, SM, SN, 3, true>(q, a, w, d, m, n, k, ir, nw, 0.0f);    \
    else                                                                                  \
      pns::launch_router<WM, WN, SM, SN, 3, false>(q, a, w, d, m, n, k, ir, nw, 0.0f);   \
    break;
  switch (cfg) {
    PNS_CFG(0, 256, 128, 8, 2)   // SG 32x64, 16 SG (best plain cute gate GEMM)
    PNS_CFG(1, 128, 128, 4, 2)   // SG 32x64, 8 SG
    PNS_CFG(2, 128, 128, 8, 2)   // SG 16x64, 16 SG
    PNS_CFG(3, 64, 128, 4, 2)    // SG 16x64, 8 SG
    PNS_CFG(4, 128, 128, 8, 1)   // SG 16x128, 8 SG
    PNS_CFG(5, 64, 128, 4, 1)    // SG 16x128, 4 SG
    PNS_CFG(6, 32, 128, 2, 2)    // SG 16x64, 4 SG
    PNS_CFG(7, 128, 128, 8, 4)   // SG 16x32, 32 SG
    PNS_CFG(8, 64, 128, 4, 4)    // SG 16x32, 16 SG
    PNS_CFG(9, 32, 128, 2, 4)    // SG 16x32, 8 SG
    PNS_CFG(10, 64, 128, 8, 2)   // SG 8x64, 16 SG
    PNS_CFG(11, 32, 128, 4, 2)   // SG 8x64, 8 SG
    PNS_CFG(12, 16, 128, 2, 2)   // SG 8x64, 4 SG
    default: TORCH_CHECK(false, "cfg");
  }
#undef PNS_CFG
}

TORCH_LIBRARY(_pns, m) {
  m.def(
      "post_norm_mx(Tensor input, Tensor! residual, Tensor weight, float eps, Tensor! xq, Tensor! xs, "
      "Tensor! inv_rms, Tensor(a!)? normed=None) -> ()");
  m.def(
      "router_gemm(Tensor x, Tensor? inv_rms, Tensor? weight, Tensor gate_w, Tensor! logits, int cfg=0) -> ()");
}
TORCH_LIBRARY_IMPL(_pns, XPU, m) {
  m.impl("post_norm_mx", &post_norm_mx);
  m.impl("router_gemm", &router_gemm);
}

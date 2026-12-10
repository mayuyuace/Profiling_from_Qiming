// Option C, v3 (cute / sycl-tla): fused post-attention add + RMSNorm + mxfp8 quant + router GEMM.
//
//   residual = bf16(hidden + residual)                                   (in place)
//   normed   = bf16(residual * inv_rms * w)       never stored, rebuilt in the GEMM A path
//   xq, xs   = mxfp8(normed)                      e4m3 + e8m0 per 32, row-major (same math as
//                                                 per_token_group_quant_mxfp8_kernel)
//   logits   = bf16(normed @ gate.weight^T)       [m, 128], fp32 accumulate
//
// One work-group owns WM rows (all 128 experts):
//   pass 1  (plain SYCL) each sub-group takes whole rows in registers: add, sum of squares,
//           residual store, norm, mxfp8 + scale stores; inv_rms -> SLM (WM floats).
//   pass 2  (cute, as examples/cute/tutorial/xe_gemm.cpp) block-2D loads of the residual rows just
//           written (L2) and of gate.weight, L1 prefetch, split barrier; after the reorder each A
//           value is turned into normed = bf16(z * inv_rms[row] * w[k]) before the DPAS.
//           Lane l of the A fragment holds columns k0 + l and k0 + 16 + l of all SG_M rows.
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/grf_size_properties.hpp>

#include <cute/tensor.hpp>
#include <cute/util/compat.hpp>

#include <ATen/DeviceGuard.h>
#include <torch/all.h>
#include <torch/library.h>

#include "quantization/mx_quant_utils.h"
#include "utils.h"

using namespace cute;

namespace pnmx3 {

using bf16s = sycl::ext::oneapi::bfloat16;
using fp8_t = at::Float8_e4m3fn;
constexpr int kSG = 16;
constexpr int kVec = 8;
constexpr int kH = 2048;
constexpr int kE = 128;
constexpr int kIters = kH / (kVec * kSG);  // 16 x 16 B per lane per row

struct alignas(16) Vec16 {
  uint32_t w[4];
};
using V4 = sycl::vec<uint32_t, 4>;
inline Vec16 ld(const Vec16* p) {
  const V4 v = *reinterpret_cast<const V4*>(p);
  return Vec16{{v[0], v[1], v[2], v[3]}};
}
inline void st(Vec16* p, const Vec16& x) { *reinterpret_cast<V4*>(p) = V4(x.w[0], x.w[1], x.w[2], x.w[3]); }
inline float lo(uint32_t v) { return static_cast<float>(sycl::bit_cast<bf16s>(static_cast<uint16_t>(v))); }
inline float hi(uint32_t v) { return static_cast<float>(sycl::bit_cast<bf16s>(static_cast<uint16_t>(v >> 16))); }
inline uint32_t pk(float a, float b) {
  return static_cast<uint32_t>(sycl::bit_cast<uint16_t>(bf16s(a))) |
         (static_cast<uint32_t>(sycl::bit_cast<uint16_t>(bf16s(b))) << 16);
}

struct Params {
  const bfloat16_t* in;
  int64_t in_stride;
  bfloat16_t* res;
  const bfloat16_t* w;
  uint8_t* xq;
  uint8_t* xs;
  float eps;
  float qeps;
  int m;
  int phases;  // debug: bit 0 = pass 1, bit 1 = pass 2
};

// Pass 1 for one row, whole row in registers. Returns inv_rms (sub-group uniform).
inline float norm_row(sycl::sub_group sg, int l, const Params& p, int row, const Vec16 (&wv)[kIters]) {
  const Vec16* __restrict__ inr = reinterpret_cast<const Vec16*>(p.in + row * p.in_stride);
  Vec16* __restrict__ resr = reinterpret_cast<Vec16*>(p.res + static_cast<int64_t>(row) * kH);
  Vec16 z[kIters];
  float var = 0.f;
#pragma unroll
  for (int i0 = 0; i0 < kIters; i0 += 8) {
    Vec16 a[8], b[8];
#pragma unroll
    for (int i = 0; i < 8; ++i) {
      a[i] = ld(inr + (i0 + i) * kSG + l);
      b[i] = ld(resr + (i0 + i) * kSG + l);
    }
#pragma unroll
    for (int i = 0; i < 8; ++i) {
#pragma unroll
      for (int j = 0; j < 4; ++j) {
        const float z0 = static_cast<float>(bf16s(lo(a[i].w[j]) + lo(b[i].w[j])));
        const float z1 = static_cast<float>(bf16s(hi(a[i].w[j]) + hi(b[i].w[j])));
        var += z0 * z0;
        var += z1 * z1;
        z[i0 + i].w[j] = pk(z0, z1);
      }
    }
  }
  var = sycl::reduce_over_group(sg, var, sycl::plus<float>());
  const float inv_rms = sycl::rsqrt(var / kH + p.eps);
  uint8_t* __restrict__ xqr = p.xq + static_cast<int64_t>(row) * kH;
  uint8_t* __restrict__ xsr = p.xs + static_cast<int64_t>(row) * (kH / 32);
#pragma unroll
  for (int i = 0; i < kIters; ++i) {
    const int c = i * kSG + l;
    st(resr + c, z[i]);
    float o[kVec];
    float amax = p.qeps;
#pragma unroll
    for (int j = 0; j < 4; ++j) {
      o[2 * j] = static_cast<float>(bf16s(lo(z[i].w[j]) * inv_rms * lo(wv[i].w[j])));
      o[2 * j + 1] = static_cast<float>(bf16s(hi(z[i].w[j]) * inv_rms * hi(wv[i].w[j])));
      amax = sycl::fmax(amax, sycl::fabs(o[2 * j]));
      amax = sycl::fmax(amax, sycl::fabs(o[2 * j + 1]));
    }
    amax = vllm::mx::group_absmax(sg, amax, vllm::mx::kLanesPerGroup);
    float inv_scale;
    const float ys = vllm::mx::mxfp8_scale<fp8_t>(amax, inv_scale);
    reinterpret_cast<vllm::mx::fp8x8_t*>(xqr)[c] = vllm::mx::mxfp8_pack8<fp8_t, /*EXACT_IN_FP16=*/true>(o, inv_scale);
    const uint32_t e = (sycl::bit_cast<uint32_t>(ys) >> 23) & 0xFFu;
    const uint32_t e1 = sycl::select_from_group(sg, e, 4);
    const uint32_t e2 = sycl::select_from_group(sg, e, 8);
    const uint32_t e3 = sycl::select_from_group(sg, e, 12);
    if (l == 0) reinterpret_cast<uint32_t*>(xsr)[i] = e | (e1 << 8) | (e2 << 16) | (e3 << 24);
  }
  return inv_rms;
}

template <class ATensor, class BTensor, class DTensor, class TiledMMA, int PrefetchDist>
void fused_device(Params const& p, ATensor const& A, BTensor const& B, DTensor const& D, TiledMMA const& mma,
                  float* rs /* SLM, WM floats */) {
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
  constexpr int NSG = decltype(size(ThrLayout{}))::value / kSG;
  constexpr int SGM_ROWS = WM / (NSG / SGN);
  static_assert(WK == 32, "one mx group per k tile");
  const int row0 = wg_m * WM;

  // ---- pass 1: rows sg_id, sg_id + NSG, ... of this WG ----
  if (p.phases & 1) {
    Vec16 wv[kIters];
#pragma unroll
    for (int i = 0; i < kIters; ++i) wv[i] = ld(reinterpret_cast<const Vec16*>(p.w) + i * kSG + l);
    for (int r = sg_id; r < WM; r += NSG) {
      const int row = row0 + r;
      float inv = 0.f;
      if (row < p.m) inv = norm_row(sg, l, p, row, wv);
      if (l == 0) rs[r] = inv;
    }
  }
  sycl::atomic_fence(sycl::memory_order::acq_rel, sycl::memory_scope::work_group);
  sycl::group_barrier(item.get_group());
  if (!(p.phases & 2)) return;

  // ---- pass 2: logits = normed @ W^T, A rebuilt from the residual ----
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
  const int sg_m = sg_id / SGN;
  float rr[SGM_ROWS];
#pragma unroll
  for (int i = 0; i < SGM_ROWS; ++i) rr[i] = rs[sg_m * SGM_ROWS + i];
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
  const bf16s* wcol = reinterpret_cast<const bf16s*>(p.w);
  for (int k_tile = 0; k_tile < k_tile_count; k_tile++, k_tile_prefetch++) {
    barrier_arrive(barrier_scope);
    copy(copy_a, tAgA(_, _, _, k_tile), tArA);
    copy(copy_b, tBgB(_, _, _, k_tile), tBrB);
    prefetch(prefetch_a, pAgA(_, _, _, k_tile_prefetch));
    prefetch(prefetch_b, pBgB(_, _, _, k_tile_prefetch));
    const float w0 = static_cast<float>(wcol[k_tile * WK + l]);
    const float w1 = static_cast<float>(wcol[k_tile * WK + 16 + l]);
    reorder(tArA, tCrA);
    CUTE_UNROLL
    for (int v = 0; v < kAVals; ++v) {
      auto c = tv(0, v);  // lane 0 coordinates; lane l adds l to k
      const int r = int(get<0>(c));
      const int kk = int(get<1>(c));
      const float wk = kk < 16 ? w0 : w1;
      tCrA(v) = bfloat16_t(float(tCrA(v)) * rr[r] * wk);
    }
    reorder(tBrB, tCrB);
    gemm(mma, tCrA, tCrB, tCrC);
    barrier_wait(barrier_scope);
  }
  auto tCrD = make_fragment_like<bfloat16_t>(tCrC);
  CUTE_UNROLL
  for (int i = 0; i < size(tCrC); ++i) tCrD(i) = bfloat16_t(tCrC(i));
  copy(copy_d, tCrD, tCgD);
}

template <int WM, int SM, int SN, int PF> class FusedName;

template <int WM, int SM, int SN, int PF = 3>
void launch(sycl::queue& q, Params p, const bfloat16_t* gate_w, bfloat16_t* logits) {
  const int m = p.m;
  auto A = make_tensor(make_gmem_ptr(static_cast<const bfloat16_t*>(p.res)),
                       make_layout(make_shape(m, kH), make_stride(kH, _1{})));
  auto B = make_tensor(make_gmem_ptr(gate_w), make_layout(make_shape(kE, kH), make_stride(kH, _1{})));
  auto D = make_tensor(make_gmem_ptr(logits), make_layout(make_shape(m, kE), make_stride(kE, _1{})));
  using Atom = MMA_Atom<XE_DPAS_TT<8, float, bfloat16_t>>;
  using MMA = typename TiledMMAHelper<Atom, Layout<Shape<Int<WM>, Int<kE>, _32>>,
                                      Layout<Shape<Int<SM>, Int<SN>, _1>, Stride<Int<SN>, _1, _0>>>::TiledMMA;
  MMA mma{};
  sycl::range<2> local = {size_t(size(mma)), 1};
  sycl::range<2> global = {local[0], size_t(ceil_div(m, WM))};
  namespace syclex = sycl::ext::oneapi::experimental;
  namespace intelex = sycl::ext::intel::experimental;
  syclex::properties props{syclex::sub_group_size<16>, intelex::grf_size<256>};
  q.submit([&](sycl::handler& h) {
    sycl::local_accessor<float, 1> rs(sycl::range<1>(WM), h);
    h.parallel_for<FusedName<WM, SM, SN, PF>>(sycl::nd_range<2>(global, local), props, [=](auto) {
      fused_device<decltype(A), decltype(B), decltype(D), MMA, PF>(
          p, A, B, D, mma, rs.template get_multi_ptr<sycl::access::decorated::no>().get());
    });
  });
}

}  // namespace pnmx3

// hidden [m, 2048] bf16 (read only), residual [m, 2048] bf16 (in place), norm_weight [2048],
// gate_w [128, 2048] (mlp.gate.weight as is), xq [m, 2048] fp8, xs [m, 64] e8m0, logits [m, 128] bf16.
void postnorm_mx_gate_v3(const torch::Tensor& hidden, torch::Tensor& residual, const torch::Tensor& norm_weight,
                         const torch::Tensor& gate_w, torch::Tensor& xq, torch::Tensor& xs, torch::Tensor& logits,
                         double eps, double quant_eps, int64_t cfg, int64_t phases) {
  const int64_t m = hidden.size(0);
  TORCH_CHECK(hidden.size(1) == pnmx3::kH && gate_w.size(0) == pnmx3::kE && gate_w.size(1) == pnmx3::kH, "shape");
  TORCH_CHECK(hidden.scalar_type() == at::kBFloat16 && residual.scalar_type() == at::kBFloat16 &&
                  norm_weight.scalar_type() == at::kBFloat16 && gate_w.scalar_type() == at::kBFloat16 &&
                  logits.scalar_type() == at::kBFloat16,
              "bf16");
  TORCH_CHECK(hidden.stride(1) == 1 && hidden.stride(0) % 8 == 0 && residual.is_contiguous() &&
                  gate_w.is_contiguous() && xq.is_contiguous() && xs.is_contiguous() && logits.is_contiguous(),
              "layout");
  if (m == 0) return;
  const at::DeviceGuard g(hidden.device());
  auto& q = vllm::xpu::vllmGetQueue();
  pnmx3::Params p{static_cast<const bfloat16_t*>(hidden.data_ptr()), hidden.stride(0),
                  static_cast<bfloat16_t*>(residual.data_ptr()), static_cast<const bfloat16_t*>(norm_weight.data_ptr()),
                  static_cast<uint8_t*>(xq.data_ptr()), static_cast<uint8_t*>(xs.data_ptr()),
                  static_cast<float>(eps), static_cast<float>(quant_eps), static_cast<int>(m),
                  static_cast<int>(phases)};
  auto gw = static_cast<const bfloat16_t*>(gate_w.data_ptr());
  auto lg = static_cast<bfloat16_t*>(logits.data_ptr());
  switch (cfg) {
    case 0: pnmx3::launch<128, 8, 2>(q, p, gw, lg); break;  // SG 16x64, 16 SG
    case 1: pnmx3::launch<64, 4, 2>(q, p, gw, lg); break;   // SG 16x64, 8 SG
    case 2: pnmx3::launch<256, 8, 2>(q, p, gw, lg); break;  // SG 32x64, 16 SG
    case 3: pnmx3::launch<64, 4, 4>(q, p, gw, lg); break;   // SG 16x32, 16 SG
    case 4: pnmx3::launch<32, 2, 4>(q, p, gw, lg); break;   // SG 16x32, 8 SG
    default: TORCH_CHECK(false, "cfg");
  }
}

TORCH_LIBRARY_FRAGMENT(_pnmx3, m) {
  m.def(
      "postnorm_mx_gate_v3(Tensor hidden, Tensor! residual, Tensor norm_weight, Tensor gate_w, Tensor! xq, "
      "Tensor! xs, Tensor! logits, float eps, float quant_eps, int cfg=0, int phases=3) -> ()");
}
TORCH_LIBRARY_IMPL(_pnmx3, XPU, m) { m.impl("postnorm_mx_gate_v3", &postnorm_mx_gate_v3); }

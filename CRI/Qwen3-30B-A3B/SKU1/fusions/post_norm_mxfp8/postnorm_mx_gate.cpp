// Fused post-attention layernorm for the Qwen3 MoE block (dirty_l2_analysis.md option C):
//
//   residual = bf16(hidden + residual)                       (in place, like fused_add_rms_norm)
//   normed   = bf16(residual * rsqrt(mean(residual^2) + eps) * w)   (kept in SLM, never stored)
//   xq, xs   = mxfp8(normed)  e4m3 + e8m0 per 32, row-major   (same math as
//              per_token_group_quant_mxfp8_kernel: mx::mxfp8_scale / mx::mxfp8_pack8)
//   logits   = bf16(normed @ gate_wt)  [m, 128], DPAS (joint_matrix bf16, fp32 accumulate)
//
// One work-group = TM rows, 16 sub-groups x 16 lanes. Phase 1: one sub-group per row, 8 elements
// (16 B) per lane per step. Phase 2: sub-group s computes N tile s % 8 over K half s / 8 for all
// TM rows, so the work-group reads the 512 KB gate weight once (from L2).
#include <sycl/sycl.hpp>

#include <ATen/DeviceGuard.h>
#include <torch/all.h>
#include <torch/library.h>

#include <cstdint>

#include "quantization/mx_quant_utils.h"
#include "utils.h"

namespace pnmx {

namespace jm = sycl::ext::oneapi::experimental::matrix;
using bf16 = sycl::ext::oneapi::bfloat16;
using fp8_t = at::Float8_e4m3fn;

constexpr int kSG = 16;
constexpr int kNSG = 16;
constexpr int kWG = kSG * kNSG;
constexpr int kVec = 8;
constexpr int kE = 128;
constexpr int kNT = kE / 16;
constexpr int kKSplit = kNSG / kNT;
constexpr int kPf = 8;  // B prefetch distance (K steps)
#ifndef PNMX_B
#define PNMX_B 8
#endif
constexpr int kB = PNMX_B;  // phase-1 iterations with loads in flight

struct alignas(16) Vec16 {
  uint32_t w[4];
};
using V4 = sycl::vec<uint32_t, 4>;
inline Vec16 ld(const Vec16* p) {
  const V4 v = *reinterpret_cast<const V4*>(p);
  return Vec16{{v[0], v[1], v[2], v[3]}};
}
inline void st(Vec16* p, const Vec16& x) { *reinterpret_cast<V4*>(p) = V4(x.w[0], x.w[1], x.w[2], x.w[3]); }

inline float lo(uint32_t v) { return static_cast<float>(sycl::bit_cast<bf16>(static_cast<uint16_t>(v))); }
inline float hi(uint32_t v) { return static_cast<float>(sycl::bit_cast<bf16>(static_cast<uint16_t>(v >> 16))); }
inline uint32_t pk(float a, float b) {
  return static_cast<uint32_t>(sycl::bit_cast<uint16_t>(bf16(a))) |
         (static_cast<uint32_t>(sycl::bit_cast<uint16_t>(bf16(b))) << 16);
}

template <int H, int TM>
struct Kernel {
  static constexpr int kLd = H + 16;  // padded SLM row, elements
  static constexpr int kIters = H / (kVec * kSG);
  static constexpr int kKPart = H / kKSplit;
  static constexpr int kMT = TM / 8;
  static_assert(H % (kVec * kSG) == 0 && TM % 8 == 0 && kKPart % 16 == 0, "shape");

  const bf16* in;
  bf16* res;
  const bf16* w;
  const bf16* wt;  // [H, kE] row-major
  uint8_t* xq;
  uint8_t* xs;
  bf16* logits;
  float eps;
  float qeps;
  int m;
  int64_t in_stride;
  int phases;  // debug: bit 0 = norm/quant, bit 1 = gate
  sycl::local_accessor<Vec16, 1> sa;
  sycl::local_accessor<float, 1> sc;

  [[sycl::reqd_sub_group_size(kSG)]] void operator()(sycl::nd_item<1> it) const {
    auto sg = it.get_sub_group();
    const int s = sg.get_group_linear_id();
    const int l = sg.get_local_linear_id();
    const int row0 = static_cast<int>(it.get_group(0)) * TM;
    const bf16* __restrict__ inp = in;
    bf16* __restrict__ resp = res;
    const bf16* __restrict__ wp = w;
    uint8_t* __restrict__ xqp = xq;
    uint8_t* __restrict__ xsp = xs;
    float* C = sc.template get_multi_ptr<sycl::access::decorated::no>().get();

    // ---- phase 1: add + rmsnorm + mxfp8, normed row -> SLM ----
    // pass a: global loads only (z -> SLM), pass b: residual / xq / xs stores
    for (int rr = s; (phases & 1) && rr < TM; rr += kNSG) {
      const int row = row0 + rr;
      const int abase = rr * (kLd / kVec);
      if (row >= m) {
#pragma unroll
        for (int i = 0; i < kIters; ++i) sa[abase + i * kSG + l] = Vec16{{0, 0, 0, 0}};
        continue;
      }
      const Vec16* __restrict__ inr = reinterpret_cast<const Vec16*>(inp + row * in_stride);
      Vec16* __restrict__ resr = reinterpret_cast<Vec16*>(resp + static_cast<int64_t>(row) * H);
      float var = 0.f;
      // pass a: kB iterations of loads in flight, then add / square / SLM
#pragma unroll
      for (int i0 = 0; i0 < kIters; i0 += kB) {
        Vec16 a[kB], b[kB];
#pragma unroll
        for (int i = 0; i < kB; ++i) {
          a[i] = ld(inr + (i0 + i) * kSG + l);
          b[i] = ld(resr + (i0 + i) * kSG + l);
        }
#pragma unroll
        for (int i = 0; i < kB; ++i) {
          Vec16 z;
#pragma unroll
          for (int j = 0; j < 4; ++j) {
            const float z0 = static_cast<float>(bf16(lo(a[i].w[j]) + lo(b[i].w[j])));
            const float z1 = static_cast<float>(bf16(hi(a[i].w[j]) + hi(b[i].w[j])));
            var += z0 * z0;
            var += z1 * z1;
            z.w[j] = pk(z0, z1);
          }
          sa[abase + (i0 + i) * kSG + l] = z;
        }
      }
      var = sycl::reduce_over_group(sg, var, sycl::plus<float>());
      const float inv_rms = sycl::rsqrt(var / H + eps);

      const Vec16* __restrict__ wv = reinterpret_cast<const Vec16*>(wp);
      uint8_t* __restrict__ xqr = xqp + static_cast<int64_t>(row) * H;
      uint8_t* __restrict__ xsr = xsp + static_cast<int64_t>(row) * (H / 32);
      // pass b: kB iterations of (weight, z) loads, then residual / xq / xs stores
      if (phases & 4) continue;  // debug: skip pass b
#pragma unroll
      for (int i0 = 0; i0 < kIters; i0 += kB) {
        Vec16 zz[kB], ww[kB];
#pragma unroll
        for (int i = 0; i < kB; ++i) {
          ww[i] = ld(wv + (i0 + i) * kSG + l);
          zz[i] = sa[abase + (i0 + i) * kSG + l];
        }
#pragma unroll
        for (int i = 0; i < kB; ++i) {
          const int c = (i0 + i) * kSG + l;
          const Vec16 z = zz[i];
          st(resr + c, z);
          float o[kVec];
          float amax = qeps;
#pragma unroll
          for (int j = 0; j < 4; ++j) {
            o[2 * j] = static_cast<float>(bf16(lo(z.w[j]) * inv_rms * lo(ww[i].w[j])));
            o[2 * j + 1] = static_cast<float>(bf16(hi(z.w[j]) * inv_rms * hi(ww[i].w[j])));
            amax = sycl::fmax(amax, sycl::fabs(o[2 * j]));
            amax = sycl::fmax(amax, sycl::fabs(o[2 * j + 1]));
          }
          Vec16 on;
#pragma unroll
          for (int j = 0; j < 4; ++j) on.w[j] = pk(o[2 * j], o[2 * j + 1]);
          sa[abase + c] = on;
          if (phases & 8) continue;  // debug: skip the mxfp8 quant + stores
          amax = vllm::mx::group_absmax(sg, amax, vllm::mx::kLanesPerGroup);
          float inv_scale;
          const float ys = vllm::mx::mxfp8_scale<fp8_t>(amax, inv_scale);
          reinterpret_cast<vllm::mx::fp8x8_t*>(xqr)[c] =
              vllm::mx::mxfp8_pack8<fp8_t, /*EXACT_IN_FP16=*/true>(o, inv_scale);
          // lanes 0, 4, 8, 12 own groups 4i .. 4i+3: lane 0 stores them as one uint32
          const uint32_t e = (sycl::bit_cast<uint32_t>(ys) >> 23) & 0xFFu;
          const uint32_t e1 = sycl::select_from_group(sg, e, 4);
          const uint32_t e2 = sycl::select_from_group(sg, e, 8);
          const uint32_t e3 = sycl::select_from_group(sg, e, 12);
          if (l == 0) reinterpret_cast<uint32_t*>(xsr)[i0 + i] = e | (e1 << 8) | (e2 << 16) | (e3 << 24);
        }
      }
    }
    sycl::group_barrier(it.get_group());

    // ---- phase 2: logits[TM, 128] = A[TM, H] @ wt[H, 128] ----
    if (phases & 2) {
      const int nt = s % kNT;
      const int kp = s / kNT;
      jm::joint_matrix<sycl::sub_group, float, jm::use::accumulator, 8, 16> acc[kMT];
#pragma unroll
      for (int mt = 0; mt < kMT; ++mt) jm::joint_matrix_fill(sg, acc[mt], 0.0f);
      // B is VNNI packed: wt[k / 2][n][k % 2], row stride 2 * kE elements
      auto gB = sycl::address_space_cast<sycl::access::address_space::global_space,
                                         sycl::access::decorated::no>(const_cast<bf16*>(wt));
      auto lA = sycl::address_space_cast<sycl::access::address_space::local_space,
                                         sycl::access::decorated::no>(
          reinterpret_cast<bf16*>(&sa[0]));
      using MB = jm::joint_matrix<sycl::sub_group, bf16, jm::use::b, 16, 16, jm::layout::ext_intel_packed>;
      const int k0 = kp * kKPart, k1 = (kp + 1) * kKPart;
      namespace syclex = sycl::ext::oneapi::experimental;
#pragma unroll
      for (int d = 0; d < kPf; ++d)
        jm::joint_matrix_prefetch<16, 16>(sg, wt + ((k0 + 16 * d) / 2) * (2 * kE) + nt * 32, 2 * kE,
                                          jm::layout::ext_intel_packed,
                                          syclex::properties{syclex::prefetch_hint_L1});
      for (int k = k0; k < k1; k += 16) {
        if (k + 16 * kPf < k1)
          jm::joint_matrix_prefetch<16, 16>(sg, wt + ((k + 16 * kPf) / 2) * (2 * kE) + nt * 32, 2 * kE,
                                            jm::layout::ext_intel_packed,
                                            syclex::properties{syclex::prefetch_hint_L1});
        MB bcur;
        jm::joint_matrix_load(sg, bcur, gB + (k / 2) * (2 * kE) + nt * 32, 2 * kE);
#pragma unroll
        for (int mt = 0; mt < kMT; ++mt) {
          jm::joint_matrix<sycl::sub_group, bf16, jm::use::a, 8, 16, jm::layout::row_major> a;
          jm::joint_matrix_load(sg, a, lA + mt * 8 * kLd + k, kLd);
          jm::joint_matrix_mad(sg, acc[mt], a, bcur, acc[mt]);
        }
      }
      auto lC = sc.template get_multi_ptr<sycl::access::decorated::no>();
#pragma unroll
      for (int mt = 0; mt < kMT; ++mt)
        jm::joint_matrix_store(sg, acc[mt], lC + kp * TM * kE + mt * 8 * kE + nt * 16, kE,
                               jm::layout::row_major);
    }
    sycl::group_barrier(it.get_group());
    for (int idx = static_cast<int>(it.get_local_id(0)); idx < TM * kE; idx += kWG) {
      const int r = idx / kE;
      if (row0 + r >= m) break;
      float v = 0.f;
#pragma unroll
      for (int p = 0; p < kKSplit; ++p) v += C[p * TM * kE + idx];
      logits[static_cast<int64_t>(row0) * kE + idx] = bf16(v);
    }
  }
};

template <int H, int TM>
void launch(sycl::queue& q, const torch::Tensor& hidden, torch::Tensor& residual, const torch::Tensor& w,
            const torch::Tensor& wt, torch::Tensor& xq, torch::Tensor& xs, torch::Tensor& logits, float eps,
            float qeps, int m, int phases) {
  using K = Kernel<H, TM>;
  const int groups = (m + TM - 1) / TM;
  q.submit([&](sycl::handler& h) {
    K k{static_cast<const bf16*>(hidden.data_ptr()),
        static_cast<bf16*>(residual.data_ptr()),
        static_cast<const bf16*>(w.data_ptr()),
        static_cast<const bf16*>(wt.data_ptr()),
        static_cast<uint8_t*>(xq.data_ptr()),
        static_cast<uint8_t*>(xs.data_ptr()),
        static_cast<bf16*>(logits.data_ptr()),
        eps,
        qeps,
        m,
        hidden.stride(0),
        phases,
        sycl::local_accessor<Vec16, 1>(sycl::range<1>(TM * K::kLd / kVec), h),
        sycl::local_accessor<float, 1>(sycl::range<1>(kKSplit * TM * kE + (phases >> 8) * 256), h)};
    h.parallel_for(sycl::nd_range<1>(groups * kWG, kWG), k);
  });
}

}  // namespace pnmx

// hidden [m, H] bf16 (o_proj output, read only), residual [m, H] bf16 (in place),
// norm_weight [H], gate_wt: gate.weight [128, H] VNNI packed as [H / 2, 128, 2] (pack_gate_weight),
// xq [m, H] fp8 e4m3, xs [m, H/32] e8m0/uint8, logits [m, 128] bf16.
void postnorm_mx_gate(const torch::Tensor& hidden, torch::Tensor& residual, const torch::Tensor& norm_weight,
                      const torch::Tensor& gate_wt, torch::Tensor& xq, torch::Tensor& xs, torch::Tensor& logits,
                      double eps, double quant_eps, int64_t tm, int64_t phases) {
  const int64_t m = hidden.size(0), H = hidden.size(1);
  TORCH_CHECK(hidden.scalar_type() == at::kBFloat16 && residual.scalar_type() == at::kBFloat16 &&
                  norm_weight.scalar_type() == at::kBFloat16 && gate_wt.scalar_type() == at::kBFloat16 &&
                  logits.scalar_type() == at::kBFloat16,
              "bf16 only");
  TORCH_CHECK(hidden.stride(1) == 1 && hidden.stride(0) % 8 == 0 && residual.is_contiguous() &&
                  norm_weight.is_contiguous() && gate_wt.is_contiguous() && xq.is_contiguous() &&
                  xs.is_contiguous() && logits.is_contiguous(),
              "layout");
  TORCH_CHECK(gate_wt.numel() == H * pnmx::kE && logits.size(1) == pnmx::kE, "experts");
  TORCH_CHECK(xq.element_size() == 1 && xs.element_size() == 1 && xs.size(1) == H / 32, "out");
  TORCH_CHECK(m * H < (int64_t(1) << 31), "size");
  if (m == 0) return;
  const at::DeviceGuard g(hidden.device());
  auto& q = vllm::xpu::vllmGetQueue();
  const float e = static_cast<float>(eps), qe = static_cast<float>(quant_eps);
  const int mi = static_cast<int>(m);
  TORCH_CHECK(H == 2048, "H=2048 only");
  switch (tm) {
    case 8: pnmx::launch<2048, 8>(q, hidden, residual, norm_weight, gate_wt, xq, xs, logits, e, qe, mi, static_cast<int>(phases)); break;
    case 16: pnmx::launch<2048, 16>(q, hidden, residual, norm_weight, gate_wt, xq, xs, logits, e, qe, mi, static_cast<int>(phases)); break;
    case 32: pnmx::launch<2048, 32>(q, hidden, residual, norm_weight, gate_wt, xq, xs, logits, e, qe, mi, static_cast<int>(phases)); break;
    default: TORCH_CHECK(false, "tm must be 8, 16 or 32");
  }
}

TORCH_LIBRARY_FRAGMENT(_pnmx, m) {
  m.def(
      "postnorm_mx_gate(Tensor hidden, Tensor! residual, Tensor norm_weight, Tensor gate_wt, "
      "Tensor! xq, Tensor! xs, Tensor! logits, float eps, float quant_eps, int tm=16, int phases=3) -> ()");
}

TORCH_LIBRARY_IMPL(_pnmx, XPU, m) { m.impl("postnorm_mx_gate", &postnorm_mx_gate); }

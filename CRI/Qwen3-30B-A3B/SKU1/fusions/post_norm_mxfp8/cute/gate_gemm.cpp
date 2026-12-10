// Step 1 of the cute rewrite: plain router GEMM, logits[m, 128] = x[m, K] @ gate.weight[128, K]^T,
// bf16 in, fp32 accumulate, bf16 out. Structure of sycl-tla examples/cute/tutorial/xe_gemm.cpp
// (block 2D loads straight to registers, L1 prefetch, split barrier, grf 256).
// cfg selects the work-group tile / sub-group layout, to pick the geometry for the fused kernel.
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/grf_size_properties.hpp>

#include <cute/tensor.hpp>
#include <cute/util/compat.hpp>

#include <ATen/DeviceGuard.h>
#include <torch/all.h>
#include <torch/library.h>

#include "utils.h"

using namespace cute;

namespace pnmx_cute {

template <class ATensor, class BTensor, class DTensor, class TiledMMA, int PrefetchDist>
void gemm_device(ATensor const& A, BTensor const& B, DTensor const& D, TiledMMA const& mma) {
  auto item = sycl::ext::oneapi::this_work_item::get_nd_item<2>();
  const int wg_m = int(item.get_group(1));
  const int wg_n = int(item.get_group(0));
  const int local_id = int(item.get_local_id(0));

  Tensor cA = make_identity_tensor(A.shape());  // (M,K)
  Tensor cB = make_identity_tensor(B.shape());  // (N,K)
  Tensor cD = make_identity_tensor(D.shape());  // (M,N)

  auto wg_tile = mma.tile_mnk();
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

  constexpr SPIRVScope barrier_scope = ScopeWorkgroup;
  const int k_tile_count = ceil_div(shape<1>(A), get<2>(wg_tile));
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
    reorder(tBrB, tCrB);
    gemm(mma, tCrA, tCrB, tCrC);
    barrier_wait(barrier_scope);
  }

  // fp32 accumulators -> bf16 output
  auto tCrD = make_fragment_like<bfloat16_t>(tCrC);
  CUTE_UNROLL
  for (int i = 0; i < size(tCrC); ++i) tCrD(i) = bfloat16_t(tCrC(i));
  copy(copy_d, tCrD, tCgD);
}

template <int WM, int WN, int WK, int SM, int SN, int PF> class GateGemmName;

template <int WM, int WN, int WK, int SM, int SN, int PF = 3>
void launch(sycl::queue& q, const bfloat16_t* a, const bfloat16_t* w, bfloat16_t* d, int m, int n, int k) {
  auto A = make_tensor(make_gmem_ptr(a), make_layout(make_shape(m, k), make_stride(k, _1{})));
  auto B = make_tensor(make_gmem_ptr(w), make_layout(make_shape(n, k), make_stride(k, _1{})));
  auto D = make_tensor(make_gmem_ptr(d), make_layout(make_shape(m, n), make_stride(n, _1{})));
  using Atom = MMA_Atom<XE_DPAS_TT<8, float, bfloat16_t>>;
  using WGTile = Shape<Int<WM>, Int<WN>, Int<WK>>;
  using SGLayout = Layout<Shape<Int<SM>, Int<SN>, _1>, Stride<Int<SN>, _1, _0>>;
  using MMA = typename TiledMMAHelper<Atom, Layout<WGTile>, SGLayout>::TiledMMA;
  MMA mma{};
  sycl::range<2> local = {size_t(size(mma)), 1};
  sycl::range<2> global = {local[0] * size_t(ceil_div(n, WN)), size_t(ceil_div(m, WM))};
  namespace syclex = sycl::ext::oneapi::experimental;
  namespace intelex = sycl::ext::intel::experimental;
  syclex::properties props{syclex::sub_group_size<16>, intelex::grf_size<256>};
  q.parallel_for<GateGemmName<WM, WN, WK, SM, SN, PF>>(
      sycl::nd_range<2>(global, local), props,
      [=](auto) { gemm_device<decltype(A), decltype(B), decltype(D), MMA, PF>(A, B, D, mma); });
}

}  // namespace pnmx_cute

// x [m, K] bf16, gate_w [N, K] bf16 (mlp.gate.weight as is), out [m, N] bf16.
void gate_gemm(const torch::Tensor& x, const torch::Tensor& gate_w, torch::Tensor& out, int64_t cfg) {
  TORCH_CHECK(x.scalar_type() == at::kBFloat16 && gate_w.scalar_type() == at::kBFloat16 &&
                  out.scalar_type() == at::kBFloat16 && x.is_contiguous() && gate_w.is_contiguous() &&
                  out.is_contiguous(),
              "bf16 contiguous");
  const int m = x.size(0), k = x.size(1), n = gate_w.size(0);
  TORCH_CHECK(gate_w.size(1) == k && out.size(0) == m && out.size(1) == n, "shapes");
  const at::DeviceGuard g(x.device());
  auto& q = vllm::xpu::vllmGetQueue();
  using bf = cute::bfloat16_t;
  auto a = static_cast<const bf*>(x.data_ptr());
  auto w = static_cast<const bf*>(gate_w.data_ptr());
  auto d = static_cast<bf*>(out.data_ptr());
  switch (cfg) {
    // WG_M x WG_N x WG_K, SG layout -> SG tile
    case 0: pnmx_cute::launch<256, 128, 32, 8, 4>(q, a, w, d, m, n, k); break;   // 32x32, 32 SG
    case 1: pnmx_cute::launch<128, 128, 32, 4, 2>(q, a, w, d, m, n, k); break;   // 32x64, 8 SG
    case 2: pnmx_cute::launch<256, 128, 32, 8, 2>(q, a, w, d, m, n, k); break;   // 32x64, 16 SG
    case 3: pnmx_cute::launch<512, 128, 32, 16, 2>(q, a, w, d, m, n, k); break;  // 32x64, 32 SG
    case 4: pnmx_cute::launch<192, 128, 32, 8, 4>(q, a, w, d, m, n, k); break;   // 24x32 (config file)
    case 5: pnmx_cute::launch<128, 128, 32, 8, 1>(q, a, w, d, m, n, k); break;   // 16x128, 8 SG
    case 6: pnmx_cute::launch<256, 128, 32, 16, 1>(q, a, w, d, m, n, k); break;  // 16x128, 16 SG
    case 7: pnmx_cute::launch<256, 128, 64, 8, 2>(q, a, w, d, m, n, k); break;   // 32x64, K 64
    case 8: pnmx_cute::launch<128, 128, 32, 8, 2>(q, a, w, d, m, n, k); break;   // 16x64, 16 SG
    default: TORCH_CHECK(false, "cfg");
  }
}

TORCH_LIBRARY_FRAGMENT(_pnmx_cute, m) { m.def("gate_gemm(Tensor x, Tensor gate_w, Tensor! out, int cfg) -> ()"); }
TORCH_LIBRARY_IMPL(_pnmx_cute, XPU, m) { m.impl("gate_gemm", &gate_gemm); }

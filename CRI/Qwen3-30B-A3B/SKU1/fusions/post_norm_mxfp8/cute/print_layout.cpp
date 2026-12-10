// Device-side dump of the sub-group TV layouts (lane, value) -> (row, k) of the A copy fragment
// and the A / B MMA fragments for the gate GEMM tile geometry.
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/grf_size_properties.hpp>
#include <cute/tensor.hpp>
#include <cstdio>

using namespace cute;

constexpr int WM = 256, WN = 128, WK = 32, SM = 8, SN = 2;
constexpr int kMax = 512;

int main() {
  sycl::queue q{sycl::gpu_selector_v};
  int* out = sycl::malloc_shared<int>(4 * 16 * kMax * 2 + 16, q);
  for (int i = 0; i < 4 * 16 * kMax * 2 + 16; ++i) out[i] = -1;
  namespace syclex = sycl::ext::oneapi::experimental;
  namespace intelex = sycl::ext::intel::experimental;
  syclex::properties props{syclex::sub_group_size<16>, intelex::grf_size<256>};
  q.parallel_for(sycl::nd_range<1>(16, 16), props, [=](sycl::nd_item<1> it) {
     using Atom = MMA_Atom<XE_DPAS_TT<8, float, bfloat16_t>>;
     using MMA = typename TiledMMAHelper<Atom, Layout<Shape<Int<WM>, Int<WN>, Int<WK>>>,
                                         Layout<Shape<Int<SM>, Int<SN>, _1>, Stride<Int<SN>, _1, _0>>>::TiledMMA;
     MMA mma{};
     int m = 4096, k = 2048, n = 128;
     bfloat16_t* p = nullptr;
     auto A = make_tensor(make_gmem_ptr(p), make_layout(make_shape(m, k), make_stride(k, _1{})));
     auto B = make_tensor(make_gmem_ptr(p), make_layout(make_shape(n, k), make_stride(k, _1{})));
     Tensor cA = make_identity_tensor(A.shape());
     Tensor cB = make_identity_tensor(B.shape());
     auto wg_tile = mma.tile_mnk();
     Tensor gA = local_tile(cA, select<0, 2>(wg_tile), make_coord(0, _));
     Tensor gB = local_tile(cB, select<1, 2>(wg_tile), make_coord(0, _));
     auto copy_a = make_block_2d_copy_A(mma, A);
     const int lane = int(it.get_local_id(0));
     auto thr_mma = mma.get_slice(lane);
     auto thr_copy_a = copy_a.get_slice(lane);
     auto tCrA = thr_mma.partition_sg_fragment_A(gA(_, _, 0));
     auto tArA = thr_copy_a.partition_sg_fragment_D(gA(_, _, 0));
     auto tCrB = thr_mma.partition_sg_fragment_B(gB(_, _, 0));
     if (lane == 0) {
       out[0] = int(size(tCrA));
       out[1] = int(size(tArA));
       out[2] = int(size(tCrB));
     }
     auto dump = [&](int which, auto const& frag) {
       auto tv = frag.tv_layout();
       for (int v = 0; v < int(size(frag)) && v < kMax; ++v) {
         auto c = tv(lane, v);
         int* o = out + 16 + ((which * 16 + lane) * kMax + v) * 2;
         o[0] = int(get<0>(c));
         o[1] = int(get<1>(c));
       }
     };
     dump(0, tCrA);
     dump(1, tArA);
     dump(2, tCrB);
   }).wait();
  const char* names[3] = {"MMA A (row,k)", "copy A (row,k)", "MMA B (n,k)"};
  printf("WG %dx%dx%d SG %dx%d: size tCrA=%d tArA=%d tCrB=%d (per lane)\n", WM, WN, WK, SM, SN, out[0], out[1], out[2]);
  for (int w = 0; w < 3; ++w) {
    for (int lane : {0, 1, 15}) {
      printf("%s lane %2d:", names[w], lane);
      for (int v = 0; v < out[w] && v < kMax; ++v) {
        int* o = out + 16 + ((w * 16 + lane) * kMax + v) * 2;
        printf(" (%d,%d)", o[0], o[1]);
      }
      printf("\n");
    }
  }
  return 0;
}

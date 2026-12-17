// Scratch-size plateau of the chunked moe_gather launch on Intel CRI.
//
// The kernel is the chunked gather (one work-group per chunk of CH 32-byte
// vectors, one vector per lane), launched as a free function kernel with
// work_group_scratch_size. The scratch is touched behind a condition that never
// holds; an untouched reservation is dropped and does not cap occupancy.
// Prints the time per call for each scratch size given on the command line.
//
// Usage: scratch_plateau <tokens> <topk 6|8|10> <hidden> <CH 32|64> <KiB>...
//   e.g. scratch_plateau 8192 8 4096 64 44 48 52 56 60 64 66 68 72
//        scratch_plateau 8192 8 2560 32 20 24 26 28 30 32 34 36 40
// Build: icpx -fsycl -O3 -std=c++17 scratch_plateau.cpp -o scratch_plateau
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/maximum_registers_properties.hpp>
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <numeric>
#include <random>
#include <vector>
#include <cstdlib>

namespace syclex = sycl::ext::oneapi::experimental;
namespace intelex = sycl::ext::intel::experimental;
using bf16 = uint16_t;
using vb = sycl::vec<bf16, 16>;
static int T = 8192, H = 4096, CH = 64, S = 4;

template <bool TOUCH, int K>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((syclex::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((intelex::maximum_registers<256>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((syclex::nd_range_kernel<1>))
void chunk_kernel(bf16* out, const bf16* in, const float* w, const int* map, int hidden, int S) {
  const auto it = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int g = static_cast<int>(it.get_group(0));
  const int t = g / S, chunk = g % S;
  const int lane = static_cast<int>(it.get_local_id(0));
  if constexpr (TOUCH) {
    if (hidden < 0) static_cast<uint32_t*>(syclex::get_work_group_scratch_memory())[lane] = 1u;
  }
  int rows[K];
  float sc[K];
#pragma unroll
  for (int k = 0; k < K; ++k) {
    const int r = map[t * K + k];
    rows[k] = r < 0 ? 0 : r;
    sc[k] = r < 0 ? 0.f : w[t * K + k];
  }
  const int b = chunk * static_cast<int>(it.get_local_range(0)) + lane;
  float acc[16];
#pragma unroll
  for (int e = 0; e < 16; ++e) acc[e] = 0.f;
#pragma unroll
  for (int k = 0; k < K; ++k) {
    const vb v = reinterpret_cast<const vb*>(in + static_cast<size_t>(rows[k]) * hidden)[b];
#pragma unroll
    for (int e = 0; e < 16; ++e) acc[e] = sycl::fma(sycl::bit_cast<float>(static_cast<uint32_t>(v[e]) << 16), sc[k], acc[e]);
  }
  vb o;
#pragma unroll
  for (int e = 0; e < 16; ++e) o[e] = sycl::bit_cast<bf16>(sycl::ext::oneapi::bfloat16(acc[e]));
  reinterpret_cast<vb*>(out + static_cast<size_t>(t) * hidden)[b] = o;
}

static sycl::queue q{sycl::gpu_selector_v,
                     sycl::property_list{sycl::property::queue::enable_profiling{}, sycl::property::queue::in_order{}}};

template <auto* KPtr>
static double run(bf16* out, const bf16* in, const float* w, const int* map, size_t slm) {
  const sycl::nd_range<1> r{sycl::range<1>{static_cast<size_t>(T) * S * CH}, sycl::range<1>{static_cast<size_t>(CH)}};
  auto launch = [&] {
    if (slm) {
      syclex::launch_config cfg{r, syclex::properties{syclex::work_group_scratch_size(slm)}};
      syclex::nd_launch(q, cfg, syclex::kernel_function<KPtr>, out, in, w, map, H, S);
    } else {
      syclex::nd_launch(q, syclex::launch_config{r}, syclex::kernel_function<KPtr>, out, in, w, map, H, S);
    }
  };
  for (int i = 0; i < 5; ++i) launch();
  q.wait();
  // time via host-side markers around a batch
  sycl::event f = q.ext_oneapi_submit_barrier();
  for (int i = 0; i < 100; ++i) launch();
  sycl::event l = q.ext_oneapi_submit_barrier();
  l.wait();
  return (l.get_profiling_info<sycl::info::event_profiling::command_end>() -
          f.get_profiling_info<sycl::info::event_profiling::command_end>()) / 1e6 / 100;
}

int main(int argc, char** argv) {
  if (argc < 6) {
    std::fprintf(stderr, "usage: %s <tokens> <topk 6|8|10> <hidden> <CH 32|64> <KiB>...\n", argv[0]);
    return 1;
  }
  const int K = std::atoi(argv[2]);
  T = std::atoi(argv[1]); H = std::atoi(argv[3]); CH = std::atoi(argv[4]); S = H / 16 / CH;
  const int R = T * K, E = 512;
  std::mt19937 g(7);
  std::vector<int> ids(R), perm(E), order(R), hmap(R);
  std::vector<float> hw(R, 0.1f);
  std::iota(perm.begin(), perm.end(), 0);
  for (int t = 0; t < T; ++t)
    for (int k = 0; k < K; ++k) {
      std::uniform_int_distribution<int> u(k, E - 1);
      std::swap(perm[k], perm[u(g)]);
      ids[t * K + k] = perm[k];
    }
  std::iota(order.begin(), order.end(), 0);
  std::stable_sort(order.begin(), order.end(), [&](int x, int y) { return ids[x] < ids[y]; });
  for (int p = 0; p < R; ++p) hmap[order[p]] = p;
  const size_t in_elems = static_cast<size_t>(R) * H;
  bf16* in = sycl::malloc_device<bf16>(in_elems, q);
  bf16* out = sycl::malloc_device<bf16>(static_cast<size_t>(T) * H, q);
  float* w = sycl::malloc_device<float>(R, q);
  int* map = sycl::malloc_device<int>(R, q);
  q.fill(in, static_cast<bf16>(0x3f80), in_elems);
  q.memcpy(w, hw.data(), R * 4);
  q.memcpy(map, hmap.data(), R * 4);
  q.wait();
  std::printf("%d x %d x %d bf16, %d-lane chunks, scratch touched; ms per call\n", T, K, H, CH);
  for (int i = 5; i < argc; ++i) {
    const size_t slm = static_cast<size_t>(std::atoi(argv[i])) << 10;
    double ms = K == 8 ? run<chunk_kernel<true, 8>>(out, in, w, map, slm)
                       : K == 10 ? run<chunk_kernel<true, 10>>(out, in, w, map, slm)
                                 : run<chunk_kernel<true, 6>>(out, in, w, map, slm);
    std::printf("scratch %3zu KiB: %.4f ms\n", slm >> 10, ms);
  }
  return 0;
}

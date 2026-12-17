// In-flight bytes vs. moe_gather time on Intel CRI (0x674f).
//
// Reproduces the table of IN_FLIGHT_BYTES.md section 4.3 and the final chunked
// launch of section 7 on one shape: bf16, tokens 32768, topk 10, hidden 2560,
// 512 experts, scattered routing (random distinct top-k experts, rows grouped by
// expert), cold (expert_output is 1.68 GB, far above the device cache).
//
// Kernels (all bitwise identical in output):
//   rowgroup : one row per work-group, 64 B per lane, a branch per route
//              (vllm-xpu-kernels row-group loop); lanes = 96 needed + pad
//   batched  : one row per work-group, 32 B per lane, R = 3 or 4 source rows
//              loaded back to back per thread
//   chunked  : each row split into 32-vector chunks (hidden 2560 is not a
//              multiple of 1024), one 32-lane work-group per chunk, with a
//              scratch reservation that caps work-groups per Xe core
//
// For each launch the estimated in-flight bytes are printed:
//   32 Xe cores x work-groups per core x bytes in flight per work-group,
//   work-groups per core = 32 threads (GRF 256) / threads per work-group.
//
// Build/run (oneAPI DPC++):  icpx -fsycl -O3 -std=c++17 inflight_bench.cpp -o inflight_bench && ./inflight_bench
#include <sycl/sycl.hpp>
#include <sycl/ext/intel/experimental/maximum_registers_properties.hpp>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <numeric>
#include <random>
#include <vector>

namespace syclex = sycl::ext::oneapi::experimental;
namespace intelex = sycl::ext::intel::experimental;
using bf16 = uint16_t;
using vb = sycl::vec<bf16, 16>;  // 32 B

constexpr int T = 32768, K = 10, H = 2560, E = 512, NV = H / 16;  // 160 vectors per row
constexpr int kCores = 32, kThreadsPerCore = 32;                   // GRF 256

#define PROPS                                                                               \
  auto get(syclex::properties_tag) const {                                                  \
    return syclex::properties{syclex::sub_group_size<32>, intelex::maximum_registers<256>}; \
  }

struct Args {
  bf16* out;
  const bf16* in;
  const float* w;
  const int* map;
};

static inline float b2f(bf16 v) { return sycl::bit_cast<float>(static_cast<uint32_t>(v) << 16); }
static inline bf16 f2b(float f) { return sycl::bit_cast<bf16>(sycl::ext::oneapi::bfloat16(f)); }

// Row-group loop: 64 B (2 vectors) per lane, `continue` on dead routes. The
// branch puts each route's loads in a basic block of its own: one source row in
// flight per thread.
struct RowGroup {
  Args a;
  PROPS
  void operator()(sycl::nd_item<1> it) const {
    const int t = static_cast<int>(it.get_group(0));
    const int lane = static_cast<int>(it.get_local_id(0)), stride = static_cast<int>(it.get_local_range(0));
    int rows[K];
    float sc[K];
#pragma unroll
    for (int k = 0; k < K; ++k) rows[k] = a.map[t * K + k];
#pragma unroll
    for (int k = 0; k < K; ++k) sc[k] = a.w[t * K + k];
    vb* dst = reinterpret_cast<vb*>(a.out + static_cast<size_t>(t) * H);
    for (int b = lane; b < NV / 2; b += stride) {
      float acc[2][16];
#pragma unroll
      for (int p = 0; p < 2; ++p)
#pragma unroll
        for (int e = 0; e < 16; ++e) acc[p][e] = 0.f;
#pragma unroll
      for (int k = 0; k < K; ++k) {
        if (rows[k] < 0) continue;
        const vb* s = reinterpret_cast<const vb*>(a.in + static_cast<size_t>(rows[k]) * H) + b * 2;
#pragma unroll
        for (int p = 0; p < 2; ++p) {
          const vb v = s[p];
#pragma unroll
          for (int e = 0; e < 16; ++e) acc[p][e] = sycl::fma(b2f(v[e]), sc[k], acc[p][e]);
        }
      }
#pragma unroll
      for (int p = 0; p < 2; ++p) {
        vb o;
#pragma unroll
        for (int e = 0; e < 16; ++e) o[e] = f2b(acc[p][e]);
        dst[b * 2 + p] = o;
      }
    }
  }
};

// Batched: 32 B per lane, R source rows issued back to back, then their FMAs.
// Dead routes read row 0 with weight 0 (no branch). An empty volatile asm keeps
// the next batch's loads from being hoisted.
template <int R>
struct Batched {
  Args a;
  PROPS
  void operator()(sycl::nd_item<1> it) const {
    const int t = static_cast<int>(it.get_group(0));
    const int lane = static_cast<int>(it.get_local_id(0)), stride = static_cast<int>(it.get_local_range(0));
    int rows[K];
    float sc[K];
#pragma unroll
    for (int k = 0; k < K; ++k) {
      const int r = a.map[t * K + k];
      rows[k] = r < 0 ? 0 : r;
      sc[k] = r < 0 ? 0.f : a.w[t * K + k];
    }
    vb* dst = reinterpret_cast<vb*>(a.out + static_cast<size_t>(t) * H);
    for (int b = lane; b < NV; b += stride) {
      float acc[16];
#pragma unroll
      for (int e = 0; e < 16; ++e) acc[e] = 0.f;
#pragma unroll
      for (int k0 = 0; k0 < K; k0 += R) {
        vb v[R];
#pragma unroll
        for (int j = 0; j < R; ++j)
          if (k0 + j < K) v[j] = reinterpret_cast<const vb*>(a.in + static_cast<size_t>(rows[k0 + j]) * H)[b];
#pragma unroll
        for (int j = 0; j < R; ++j)
          if (k0 + j < K)
#pragma unroll
            for (int e = 0; e < 16; ++e) acc[e] = sycl::fma(b2f(v[j][e]), sc[k0 + j], acc[e]);
#if defined(__SYCL_DEVICE_ONLY__)
        asm volatile("" ::: "memory");
#endif
      }
      vb o;
#pragma unroll
      for (int e = 0; e < 16; ++e) o[e] = f2b(acc[e]);
      dst[b] = o;
    }
  }
};

// Chunked (the shipped design): a row in chunks of `lanes` vectors, one
// work-group per chunk, one vector per lane written as a loop with a runtime
// bound. The scratch is touched behind a condition that never holds: an
// untouched reservation is dropped and caps nothing.
struct Chunked {
  Args a;
  int hidden;
  sycl::local_accessor<uint32_t, 1> slm;
  PROPS
  void operator()(sycl::nd_item<1> it) const {
    const int chunks = hidden / 16 / static_cast<int>(it.get_local_range(0));
    if (hidden < 0) slm[it.get_local_id(0)] = 0;
    const int g = static_cast<int>(it.get_group(0));
    const int t = g / chunks, lanes = static_cast<int>(it.get_local_range(0));
    const int begin = (g - t * chunks) * lanes;
    int rows[K];
    float sc[K];
#pragma unroll
    for (int k = 0; k < K; ++k) {
      const int r = a.map[t * K + k];
      rows[k] = r < 0 ? 0 : r;
      sc[k] = r < 0 ? 0.f : a.w[t * K + k];
    }
    const int end = sycl::min(hidden / 16, begin + lanes);
    for (int v = begin + static_cast<int>(it.get_local_id(0)); v < end; v += lanes) {
      float acc[16];
#pragma unroll
      for (int e = 0; e < 16; ++e) acc[e] = 0.f;
#pragma unroll
      for (int k = 0; k < K; ++k) {
        const vb x = reinterpret_cast<const vb*>(a.in + static_cast<size_t>(rows[k]) * hidden)[v];
#pragma unroll
        for (int e = 0; e < 16; ++e) acc[e] = sycl::fma(b2f(x[e]), sc[k], acc[e]);
      }
      vb o;
#pragma unroll
      for (int e = 0; e < 16; ++e) o[e] = f2b(acc[e]);
      reinterpret_cast<vb*>(a.out + static_cast<size_t>(t) * hidden)[v] = o;
    }
  }
};

static sycl::queue q{sycl::gpu_selector_v,
                     sycl::property_list{sycl::property::queue::enable_profiling{}, sycl::property::queue::in_order{}}};

template <typename Submit>
static double timeit(Submit submit) {
  for (int i = 0; i < 5; ++i) submit();
  q.wait();
  sycl::event f = submit(), l = f;
  for (int i = 1; i < 100; ++i) l = submit();
  l.wait();
  return (l.get_profiling_info<sycl::info::event_profiling::command_end>() -
          f.get_profiling_info<sycl::info::event_profiling::command_start>()) / 1e6 / 100;
}

int main() {
  // Routing: random distinct top-k experts per token, rows grouped by expert.
  const int R = T * K;
  std::mt19937 g(7);
  std::vector<int> ids(R), perm(E), order(R), hmap(R);
  std::vector<float> hw(R);
  std::iota(perm.begin(), perm.end(), 0);
  std::uniform_real_distribution<float> ud(0.f, 1.f);
  for (int t = 0; t < T; ++t) {
    float s = 0.f;
    for (int k = 0; k < K; ++k) {
      std::uniform_int_distribution<int> u(k, E - 1);
      std::swap(perm[k], perm[u(g)]);
      ids[t * K + k] = perm[k];
      s += (hw[t * K + k] = ud(g));
    }
    for (int k = 0; k < K; ++k) hw[t * K + k] /= s;
  }
  std::iota(order.begin(), order.end(), 0);
  std::stable_sort(order.begin(), order.end(), [&](int x, int y) { return ids[x] < ids[y]; });
  for (int p = 0; p < R; ++p) hmap[order[p]] = p;

  const size_t in_elems = static_cast<size_t>(R) * H, out_elems = static_cast<size_t>(T) * H;
  bf16* in = sycl::malloc_device<bf16>(in_elems, q);
  bf16* out = sycl::malloc_device<bf16>(out_elems, q);
  float* w = sycl::malloc_device<float>(R, q);
  int* map = sycl::malloc_device<int>(R, q);
  q.parallel_for(sycl::range<1>{in_elems}, [=](sycl::id<1> i) {
    in[i] = static_cast<bf16>(0x3f00 | ((static_cast<uint32_t>(i[0]) * 2654435761u) >> 25));
  });
  q.memcpy(w, hw.data(), R * 4);
  q.memcpy(map, hmap.data(), R * 4);
  q.wait();
  const Args args{out, in, w, map};
  const double gb = (in_elems + out_elems) * 2.0 / 1e9;

  std::vector<bf16> ref(out_elems), got(out_elems);
  auto check = [&]() {
    q.memcpy(got.data(), out, out_elems * 2).wait();
    return std::memcmp(ref.data(), got.data(), out_elems * 2) == 0;
  };

  std::printf("bf16 tokens %d topk %d hidden %d, %d experts, scattered, cold; %d Xe cores x %d threads (GRF 256)\n",
              T, K, H, E, kCores, kThreadsPerCore);
  std::printf("%-30s %6s %8s %10s %12s %9s %9s %s\n", "launch", "lanes", "thr/wg", "wg/core", "in-flight", "ms",
              "GB/s", "bitwise");

  auto rowgroup = [&](int lanes, bool make_ref) {
    sycl::nd_range<1> r{sycl::range<1>{static_cast<size_t>(T) * lanes}, sycl::range<1>{static_cast<size_t>(lanes)}};
    const double ms = timeit([&] { return q.parallel_for(r, RowGroup{args}); });
    if (make_ref) q.memcpy(ref.data(), out, out_elems * 2).wait();
    const int thr = lanes / 32, per_core = kThreadsPerCore / thr;
    const double mb = kCores * per_core * (80 * 64.0) / 1e6;  // 80 active lanes x 64 B, one source row
    std::printf("%-30s %6d %8d %10d %9.2f MB %9.4f %9.1f %s\n", "rowgroup 64 B, 1 row/thread", lanes, thr,
                per_core, mb, ms, gb / ms * 1e3, make_ref ? "ref" : (check() ? "ok" : "MISMATCH"));
  };
  auto batched = [&](int lanes, int rr) {
    sycl::nd_range<1> r{sycl::range<1>{static_cast<size_t>(T) * lanes}, sycl::range<1>{static_cast<size_t>(lanes)}};
    q.memset(out, 0xff, out_elems * 2).wait();
    const double ms = rr == 3 ? timeit([&] { return q.parallel_for(r, Batched<3>{args}); })
                              : timeit([&] { return q.parallel_for(r, Batched<4>{args}); });
    const int thr = lanes / 32, per_core = kThreadsPerCore / thr;
    const double mb = kCores * per_core * (160 * 32.0 * rr) / 1e6;  // 160 lanes x 32 B x R source rows
    char name[48];
    std::snprintf(name, sizeof name, "batched 32 B, %d rows/thread", rr);
    std::printf("%-30s %6d %8d %10d %9.2f MB %9.4f %9.1f %s\n", name, lanes, thr, per_core, mb, ms, gb / ms * 1e3,
                check() ? "ok" : "MISMATCH");
  };
  auto chunked = [&](size_t slm_bytes) {
    const int lanes = 32, chunks = NV / lanes;
    sycl::nd_range<1> r{sycl::range<1>{static_cast<size_t>(T) * chunks * lanes},
                        sycl::range<1>{static_cast<size_t>(lanes)}};
    q.memset(out, 0xff, out_elems * 2).wait();
    const double ms = timeit([&] {
      return q.submit([&](sycl::handler& h) {
        Chunked k{args, H, sycl::local_accessor<uint32_t, 1>(sycl::range<1>(slm_bytes / 4), h)};
        h.parallel_for(r, k);
      });
    });
    char name[48];
    std::snprintf(name, sizeof name, "chunked 32 lanes, SLM %zu KiB", slm_bytes >> 10);
    std::printf("%-30s %6d %8d %10s %12s %9.4f %9.1f %s\n", name, lanes, 1, "SLM cap", "-", ms, gb / ms * 1e3,
                check() ? "ok" : "MISMATCH");
  };

  rowgroup(224, true);  // reference output
  for (int lanes : {96, 224, 352}) rowgroup(lanes, false);
  for (int rr : {3, 4})
    for (int lanes : {512, 544, 576}) batched(lanes, rr);
  for (size_t kb : {24, 29, 48}) chunked(kb << 10);
  return 0;
}

// moe_gather analysis probes. The repo kernel is compiled from the repo source
// itself (read-only #include), so variant 0 is exactly what the model runs and
// the other variants reuse the repo's own templates with explicit configs.
#define moe_gather moe_gather_repo_copy
#ifndef MOE_GATHER_SRC
#define MOE_GATHER_SRC "moe/moe_gather.cpp"
#endif
#include MOE_GATHER_SRC
#undef moe_gather

namespace gather_probe {

using bf16 = sycl::ext::oneapi::bfloat16;
constexpr int TOPK = 8;
constexpr int VW = 16;  // 32 B of bf16

// Read-side / write-side isolation kernel. One sub-group-aligned slice of
// LANES work-items per row, VEC bf16 per access, BLOCK accesses per item.
//   MODE 0: full gather (load 8 rows, fma, store)
//   MODE 1: loads + fma, store only if the sum hits an impossible value
//   MODE 2: store only (scaled weight), no source loads
//   MODE 3: MODE 0 with the repo's per-k `if (rows[k] < 0) continue;` guard
template <int VEC, int BLOCK, int LANES, int MODE>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((VLLM_GRF_PROP(256)))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void IsoGather(
    bf16* output, const bf16* moe_output, const float* topk_weights,
    const int* u2p, const int num_tokens, const int hidden_size) {
  using Ops = vllm::moe::DirectRowOps<bf16, VEC, BLOCK, LANES>;
  using vec_t = typename Ops::vec_t;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int lid = static_cast<int>(item.get_local_id(0));
  const int wg = static_cast<int>(item.get_local_range(0));
  const int token = static_cast<int>(item.get_group(0)) * (wg / LANES) + lid / LANES;
  const int lane = lid % LANES;
  if (token >= num_tokens) return;
  int rows[TOPK];
  float scores[TOPK];
#pragma unroll
  for (int k = 0; k < TOPK; ++k) {
    rows[k] = u2p[token * TOPK + k];
    scores[k] = topk_weights[token * TOPK + k];
  }
  const int nblocks = hidden_size / (VEC * BLOCK);
  vec_t* out = reinterpret_cast<vec_t*>(output + static_cast<size_t>(token) * hidden_size);
  for (int b = lane; b < nblocks; b += LANES) {
    float acc[BLOCK][VEC];
#pragma unroll
    for (int p = 0; p < BLOCK; ++p)
#pragma unroll
      for (int e = 0; e < VEC; ++e) acc[p][e] = MODE == 2 ? scores[0] : 0.f;
    if constexpr (MODE != 2) {
#pragma unroll
      for (int k = 0; k < TOPK; ++k) {
        if constexpr (MODE == 3) {
          if (rows[k] < 0) continue;
        }
        const vec_t* src = reinterpret_cast<const vec_t*>(
                               moe_output + static_cast<size_t>(rows[k]) * hidden_size) +
                           b * BLOCK;
#pragma unroll
        for (int p = 0; p < BLOCK; ++p) {
          const vec_t v = src[p];
#pragma unroll
          for (int e = 0; e < VEC; ++e)
            acc[p][e] = sycl::fma(vllm::moe::Cvt<bf16>::to(v[e]), scores[k], acc[p][e]);
        }
      }
    }
    bool w = MODE != 1;
    if constexpr (MODE == 1) w = acc[0][0] == 1234567.f;
    if (w) {
#pragma unroll
      for (int p = 0; p < BLOCK; ++p) {
        vec_t r;
#pragma unroll
        for (int e = 0; e < VEC; ++e) r[e] = vllm::moe::Cvt<bf16>::from(acc[p][e]);
        out[b * BLOCK + p] = r;
      }
    }
  }
}

template <int VEC, int BLOCK, int LANES, int MODE>
void launch_iso(bf16* o, const bf16* i, const float* w, const int* u2p, int m, int h, int wg) {
  constexpr auto kfn = IsoGather<VEC, BLOCK, LANES, MODE>;
  const size_t groups = (m + wg / LANES - 1) / (wg / LANES);
  vllm::xpu::sycl_kernel_submit<kfn>(
      vllm::xpu::vllmGetQueue(), sycl::nd_range<1>(groups * wg, wg), 0, o, i, w, u2p, m, h);
}

template <int LANES, int MODE>
void iso_bytes(int bytes, bf16* o, const bf16* i, const float* w, const int* u2p, int m, int h, int wg) {
  switch (bytes) {
    case 16: return launch_iso<8, 1, LANES, MODE>(o, i, w, u2p, m, h, wg);
    case 32: return launch_iso<16, 1, LANES, MODE>(o, i, w, u2p, m, h, wg);
    case 64: return launch_iso<16, 2, LANES, MODE>(o, i, w, u2p, m, h, wg);
    case 128: return launch_iso<16, 4, LANES, MODE>(o, i, w, u2p, m, h, wg);
    default: TORCH_CHECK(false, "bytes");
  }
}

template <int MODE>
void iso_lanes(int lanes, int bytes, bf16* o, const bf16* i, const float* w, const int* u2p, int m, int h, int wg) {
  switch (lanes) {
    case 16: return iso_bytes<16, MODE>(bytes, o, i, w, u2p, m, h, wg);
    case 32: return iso_bytes<32, MODE>(bytes, o, i, w, u2p, m, h, wg);
    case 64: return iso_bytes<64, MODE>(bytes, o, i, w, u2p, m, h, wg);
    case 128: return iso_bytes<128, MODE>(bytes, o, i, w, u2p, m, h, wg);
    case 256: return iso_bytes<256, MODE>(bytes, o, i, w, u2p, m, h, wg);
    default: TORCH_CHECK(false, "lanes");
  }
}

// ---------------------------------------------------------------------------
// Dense prototypes: no swizzle, no per-k branch. A row < 0 reads row 0 and is
// replaced by 0 with a select, so the fma chain (k = 0..7 in order) is the same
// as the repo's and the result is bit-exact.
template <int VEC>
struct Dense {
  using vec_t = sycl::vec<uint16_t, VEC>;
  static float to(uint16_t v) { return vllm::moe::Cvt<bf16>::to(v); }
  static uint16_t from(float v) { return vllm::moe::Cvt<bf16>::from(v); }

  // KB rows' loads are issued together, then their fmas run in k order.
  template <int KB>
  static void row(vec_t* out, const vec_t* src, const int (&rows)[TOPK], const float (&w)[TOPK],
                  int vstride, int v) {
    float acc[VEC];
#pragma unroll
    for (int e = 0; e < VEC; ++e) acc[e] = 0.f;
#pragma unroll
    for (int k0 = 0; k0 < TOPK; k0 += KB) {
      vec_t x[KB];
#pragma unroll
      for (int j = 0; j < KB; ++j) {
        const int r = rows[k0 + j];
        x[j] = src[static_cast<size_t>(r < 0 ? 0 : r) * vstride + v];
      }
#pragma unroll
      for (int j = 0; j < KB; ++j) {
        if (rows[k0 + j] < 0) continue;  // after the loads: a select, not a load barrier
#pragma unroll
        for (int e = 0; e < VEC; ++e) acc[e] = sycl::fma(to(x[j][e]), w[k0 + j], acc[e]);
      }
    }
    vec_t r;
#pragma unroll
    for (int e = 0; e < VEC; ++e) r[e] = from(acc[e]);
    out[v] = r;
  }
};

// One token per LANES slice of the WG, KB rows of loads in flight per item.
template <int VEC, int LANES, int KB>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((VLLM_GRF_PROP(256)))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void DenseGather(bf16* output, const bf16* moe_output, const float* topk_weights, const int* u2p,
                 const int num_tokens, const int hidden_size) {
  using D = Dense<VEC>;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int lid = static_cast<int>(item.get_local_id(0));
  const int wg = static_cast<int>(item.get_local_range(0));
  const int token = static_cast<int>(item.get_group(0)) * (wg / LANES) + lid / LANES;
  const int lane = lid % LANES;
  if (token >= num_tokens) return;
  int rows[TOPK];
  float w[TOPK];
#pragma unroll
  for (int k = 0; k < TOPK; ++k) {
    rows[k] = u2p[token * TOPK + k];
    w[k] = topk_weights[token * TOPK + k];
  }
  const int nv = hidden_size / VEC;
  auto* out = reinterpret_cast<typename D::vec_t*>(output + static_cast<size_t>(token) * hidden_size);
  auto* src = reinterpret_cast<const typename D::vec_t*>(moe_output);
  for (int v = lane; v < nv; v += LANES) D::template row<KB>(out, src, rows, w, nv, v);
}

// Persistent, software pipelined: each LANES slice walks tokens with a grid
// stride; the next token's 8 loads are issued before the current token's
// fmas and store, so a thread never sits on its store with no read in flight.
// Needs nv == LANES (one vector per item per token).
template <int VEC, int LANES>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<32>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((VLLM_GRF_PROP(256)))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void DenseGatherPipe(bf16* output, const bf16* moe_output, const float* topk_weights, const int* u2p,
                     const int num_tokens, const int hidden_size) {
  using D = Dense<VEC>;
  using vec_t = typename D::vec_t;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int lid = static_cast<int>(item.get_local_id(0));
  const int wg = static_cast<int>(item.get_local_range(0));
  const int slices = static_cast<int>(item.get_group_range(0)) * (wg / LANES);
  int token = static_cast<int>(item.get_group(0)) * (wg / LANES) + lid / LANES;
  const int v = lid % LANES;
  const int nv = hidden_size / VEC;
  const vec_t* src = reinterpret_cast<const vec_t*>(moe_output);
  if (token >= num_tokens) return;

  int rows[TOPK];
  float w[TOPK];
  vec_t x[TOPK];
  auto fetch = [&](int t) {
#pragma unroll
    for (int k = 0; k < TOPK; ++k) {
      rows[k] = u2p[t * TOPK + k];
      w[k] = topk_weights[t * TOPK + k];
    }
#pragma unroll
    for (int k = 0; k < TOPK; ++k)
      x[k] = src[static_cast<size_t>(rows[k] < 0 ? 0 : rows[k]) * nv + v];
  };
  fetch(token);
  while (true) {
    float acc[VEC];
#pragma unroll
    for (int e = 0; e < VEC; ++e) acc[e] = 0.f;
#pragma unroll
    for (int k = 0; k < TOPK; ++k) {
      if (rows[k] < 0) continue;
#pragma unroll
      for (int e = 0; e < VEC; ++e) acc[e] = sycl::fma(D::to(x[k][e]), w[k], acc[e]);
    }
    vec_t r;
#pragma unroll
    for (int e = 0; e < VEC; ++e) r[e] = D::from(acc[e]);
    const int cur = token;
    token += slices;
    if (token < num_tokens) fetch(token);  // next token's reads go out first
    reinterpret_cast<vec_t*>(output + static_cast<size_t>(cur) * hidden_size)[v] = r;
    if (token >= num_tokens) break;
  }
}

void dense(int vec, int lanes, int kb, bf16* o, const bf16* i, const float* w, const int* u, int m, int h) {
  auto& q = vllm::xpu::vllmGetQueue();
  const size_t groups = (m + 256 / lanes - 1) / (256 / lanes);
#define DL(V, L, K)                                                                               \
  if (vec == V && lanes == L && kb == K) {                                                        \
    vllm::xpu::sycl_kernel_submit<DenseGather<V, L, K>>(q, sycl::nd_range<1>(groups * 256, 256), 0, \
                                                        o, i, w, u, m, h);                        \
    return;                                                                                       \
  }
  DL(8, 256, 1) DL(8, 256, 2) DL(8, 256, 4) DL(8, 256, 8)
  DL(16, 128, 1) DL(16, 128, 2) DL(16, 128, 4) DL(16, 128, 8)
  DL(16, 256, 1) DL(16, 256, 2) DL(16, 256, 4) DL(16, 256, 8)
#undef DL
  TORCH_CHECK(false, "dense config");
}

void dense_pipe(int vec, int wgs, bf16* o, const bf16* i, const float* w, const int* u, int m, int h) {
  auto& q = vllm::xpu::vllmGetQueue();
  const sycl::nd_range<1> r(static_cast<size_t>(wgs) * 256, 256);
  if (vec == 8) {
    TORCH_CHECK(h / 8 == 256);
    return vllm::xpu::sycl_kernel_submit<DenseGatherPipe<8, 256>>(q, r, 0, o, i, w, u, m, h);
  }
  TORCH_CHECK(vec == 16 && h / 16 == 128);
  return vllm::xpu::sycl_kernel_submit<DenseGatherPipe<16, 128>>(q, r, 0, o, i, w, u, m, h);
}

// Repo direct kernel with an explicit config.
template <int LANES, bool SPARSE>
void direct_bytes(int bytes, bf16* o, const bf16* i, const float* w, const int* u2p, int m, int h,
                  int rg_lanes, vllm::moe::TokenSwizzle sw) {
  auto& q = vllm::xpu::vllmGetQueue();
#define L(V, B) \
  vllm::moe::launch_direct_moe_gather<bf16, TOPK, V, B, LANES, SPARSE>(o, i, w, u2p, 128, m, h, h, rg_lanes, false, sw, q)
  switch (bytes) {
    case 16: L(8, 1); return;
    case 32: L(16, 1); return;
    case 64: L(16, 2); return;
    default: TORCH_CHECK(false, "bytes");
  }
#undef L
}

template <bool SPARSE>
void direct_lanes(int lanes, int bytes, bf16* o, const bf16* i, const float* w, const int* u2p, int m,
                  int h, int rg_lanes, vllm::moe::TokenSwizzle sw) {
  switch (lanes) {
    case 0: return direct_bytes<0, SPARSE>(bytes, o, i, w, u2p, m, h, rg_lanes, sw);
    case 64: return direct_bytes<64, SPARSE>(bytes, o, i, w, u2p, m, h, rg_lanes, sw);
    case 128: return direct_bytes<128, SPARSE>(bytes, o, i, w, u2p, m, h, rg_lanes, sw);
    case 256: return direct_bytes<256, SPARSE>(bytes, o, i, w, u2p, m, h, rg_lanes, sw);
    default: TORCH_CHECK(false, "lanes");
  }
}

// variant 0: repo launcher as dispatched (p2u passed through if given)
// variant 1: repo direct kernel, a=lanes (0=row-group), b=bytes/item, c=sparse,
//            d=swizzle (-1 auto, 0 off, >0 rows), e=row-group WG size
// variant 2: repo ordered kernel (needs p2u)
// variant 10/11/12: IsoGather MODE 0/1/2, a=lanes, b=bytes, e=WG size
void run(torch::Tensor& out, const torch::Tensor& in, const torch::Tensor& w, const torch::Tensor& u2p,
         const c10::optional<torch::Tensor>& p2u, int64_t variant, int64_t a, int64_t b, int64_t c,
         int64_t d, int64_t e) {
  auto* o = reinterpret_cast<bf16*>(out.data_ptr());
  auto* i = reinterpret_cast<const bf16*>(in.data_ptr());
  auto* wp = w.data_ptr<float>();
  auto* u = u2p.data_ptr<int>();
  const int m = static_cast<int>(w.size(0));
  const int h = static_cast<int>(out.size(1));
  auto& q = vllm::xpu::vllmGetQueue();
  const int* pp = p2u.has_value() ? p2u->data_ptr<int>() : nullptr;
  switch (variant) {
    case 0:
      return vllm::moe::MoeGatherLauncher<bf16>(o, i, wp, u, pp, 128, m, TOPK, h, h, q);
    case 1: {
      vllm::moe::TokenSwizzle sw{0};
      if (d < 0) sw = vllm::moe::direct_gather_swizzle(q, m, static_cast<size_t>(h) * 2);
      else sw.rows = static_cast<unsigned>(d);
      if (c) return direct_lanes<true>(a, b, o, i, wp, u, m, h, static_cast<int>(e), sw);
      return direct_lanes<false>(a, b, o, i, wp, u, m, h, static_cast<int>(e), sw);
    }
    case 2:
      TORCH_CHECK(pp, "ordered needs p2u");
      return vllm::moe::launch_ordered_moe_gather<bf16, TOPK>(o, i, wp, u, pp, m, h, h, q);
    case 10: return iso_lanes<0>(a, b, o, i, wp, u, m, h, e);
    case 11: return iso_lanes<1>(a, b, o, i, wp, u, m, h, e);
    case 12: return iso_lanes<2>(a, b, o, i, wp, u, m, h, e);
    case 13: return iso_lanes<3>(a, b, o, i, wp, u, m, h, e);
    // 20: DenseGather a=VEC b=lanes c=KB; 21: DenseGatherPipe a=VEC e=WGs
    case 20: return dense(a, b, c, o, i, wp, u, m, h);
    case 21: return dense_pipe(a, e, o, i, wp, u, m, h);
    default: TORCH_CHECK(false, "variant");
  }
}

// What the launcher picks on this device for (m, h): printed by the bench.
std::vector<int64_t> swizzle_rows(int64_t m, int64_t h) {
  auto& q = vllm::xpu::vllmGetQueue();
  auto sw = vllm::moe::direct_gather_swizzle(q, m, h * 2);
  return {sw.rows, vllm::moe::moe_gather_memory_channels(q), vllm::moe::moe_gather_is_cri(q)};
}

}  // namespace gather_probe

#ifndef PROBE_NS
#define PROBE_NS gather_probe
#endif
TORCH_LIBRARY(PROBE_NS, m) {
  m.def("run(Tensor! out, Tensor input, Tensor w, Tensor u2p, Tensor? p2u, int variant, int a, int b, "
        "int c, int d, int e) -> ()");
  m.def("info(int m, int h) -> int[]", &gather_probe::swizzle_rows);
}
TORCH_LIBRARY_IMPL(PROBE_NS, XPU, m) { m.impl("run", &gather_probe::run); }

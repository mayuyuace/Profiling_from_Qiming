#include <sycl/sycl.hpp>
#include <type_traits>

#include "../utils.h"
#include "../dispatch_utils.h"
#include "sycl_launch.h"
#include "ordered_remap_gather.h"
#include "remap_row_blocks.h"

namespace vllm {
namespace moe {

// Global -> local expert id. A negative id marks a route that goes to no
// expert (padding, or an unrouted token, e.g. in vLLM's profile run); it must
// stay -1 and must not index expert_map (expert_map[-1] reads out of bounds).
static inline int
to_local_expert_id(int global_expert_id, const int* expert_map) {
  if (global_expert_id < 0) {
    return -1;
  }
  return expert_map == nullptr ? global_expert_id
                               : expert_map[global_expert_id];
}

// Exclusive prefix sums of counts[0, n) and of round_up_4(counts[0, n)) into
// raw[0 .. n] and pad[0 .. n] (SLM, pad may be null); index n holds the
// totals. Each work-item takes one contiguous chunk and a single group scan
// runs over both chunk sums packed into 64 bits, instead of two joint scans
// that each walk the n + 1 entries one work-group-sized chunk at a time (4
// chunk passes each for 512 experts and a 160-wide group). The sums are exact,
// so the result is the same. Ends with a group barrier.
//
// plan (needs pad): also writes the GEMMs' decode plan (greedy::PlanRecord).
constexpr int kPlanRowBits = 21;

inline void expert_prefix_scan(
    const sycl::nd_item<1>& item,
    const int* counts,
    const int n,
    int32_t* raw,
    int32_t* pad,
    int* plan = nullptr) {
  const int lid = item.get_local_id(0);
  const int lr = item.get_local_range(0);
  const int per = (n + lr - 1) / lr;
  const int begin = sycl::min(n, lid * per);
  const int end = sycl::min(n, begin + per);
  constexpr uint64_t kMask = (uint64_t(1) << kPlanRowBits) - 1;
  const int pad_shift = plan != nullptr ? kPlanRowBits : 32;
  uint64_t sum = 0;
  for (int i = begin; i < end; ++i) {
    const uint32_t c = counts[i];
    raw[i] = c;
    sum += (static_cast<uint64_t>((c + 3) & ~3u) << pad_shift) | c;
    if (plan != nullptr) sum += uint64_t(c > 0) << (2 * kPlanRowBits);
  }
  const uint64_t excl = sycl::exclusive_scan_over_group(
      item.get_group(), sum, sycl::plus<uint64_t>());
  uint32_t r, p;
  int slot = 0;
  if (plan != nullptr) {
    r = static_cast<uint32_t>(excl & kMask);
    p = static_cast<uint32_t>((excl >> kPlanRowBits) & kMask);
    slot = static_cast<int>(excl >> (2 * kPlanRowBits));
  } else {
    r = static_cast<uint32_t>(excl);
    p = static_cast<uint32_t>(excl >> 32);
  }
  // Every work-item rewrites only its own chunk, so no barrier is needed
  // between the staging store above and this pass.
  for (int i = begin; i < end; ++i) {
    const uint32_t c = raw[i];
    raw[i] = r;
    if (pad != nullptr) {
      pad[i] = p;
    }
    if (plan != nullptr && c > 0) {
      reinterpret_cast<sycl::vec<int, 4>*>(plan)[slot++] =
          sycl::vec<int, 4>(i, int(r), int(p), int(c));
    }
    r += c;
    p += (c + 3) & ~3u;
  }
  if (lid == lr - 1) {
    raw[n] = r;
    if (pad != nullptr) {
      pad[n] = p;
    }
    if (plan != nullptr) {
      plan[4 * n] = slot;
      plan[4 * n + 1] = 0;  // w2's tile counter (shared_plan_counter)
    }
  }
  sycl::group_barrier(item.get_group());
}

struct RowsPerExpertCountConfig {
  static constexpr int GroupWorkItem = 256;
  static constexpr int WARP_SIZE = 32;

  static inline size_t scratch_bytes(const int local_experts_num) {
    return static_cast<size_t>(local_experts_num) * sizeof(int32_t);
  }

  static inline sycl::nd_range<1>
  get_nd_range(const int num_rows, const int TopK) {
    int group_nums = (num_rows * TopK + GroupWorkItem - 1) / GroupWorkItem;
    sycl::range<1> local(GroupWorkItem);
    sycl::range<1> group(group_nums);
    return sycl::nd_range<1>(local * group, local);
  }
};

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        RowsPerExpertCountConfig::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void RowsPerExpertCount(
    int* expert_map,
    int* rows_per_expert,
    void* topk_ids,
    bool is_topk_ids_int32,
    int* unpermuted_row_to_permuted_row,
    const int num_rows,
    const int TopK,
    const int local_experts_num) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  auto global_id = item.get_global_linear_id();
  auto local_id = item.get_local_id(0);
  auto local_range = item.get_local_range(0);

  int32_t* local_counts = vllm::xpu::scratch_ptr<int32_t>();

  // ===== Phase 1: init SLM =====
  for (int i = local_id; i < local_experts_num; i += local_range) {
    local_counts[i] = 0;
  }
  sycl::group_barrier(item.get_group());

  // ===== Phase 2: local atomic =====
  if (global_id < num_rows * TopK) {
    int global_expert_id =
        is_topk_ids_int32 ? reinterpret_cast<int32_t*>(topk_ids)[global_id]
                          : reinterpret_cast<int64_t*>(topk_ids)[global_id];
    int local_expert_id = to_local_expert_id(global_expert_id, expert_map);

    if (local_expert_id == -1) {
      unpermuted_row_to_permuted_row[global_id] = -1;
    } else {
      auto local_atomic = sycl::atomic_ref<
          int,
          sycl::memory_order_relaxed,
          sycl::memory_scope_work_group,
          sycl::access::address_space::local_space>(
          local_counts[local_expert_id]);
      int local_old = local_atomic.fetch_add(1);

      unpermuted_row_to_permuted_row[global_id] = local_old;
    }
  }

  sycl::group_barrier(item.get_group());

  // ===== Phase 3: global atomic =====
  for (int i = local_id; i < local_experts_num; i += local_range) {
    int count = local_counts[i];
    if (count > 0) {
      auto global_atomic = sycl::atomic_ref<
          int,
          sycl::memory_order_relaxed,
          sycl::memory_scope_device,
          sycl::access::address_space::global_space>(rows_per_expert[i]);
      int base = global_atomic.fetch_add(count);
      local_counts[i] = base;
    }
  }

  sycl::group_barrier(item.get_group());

  // ===== Phase 4: fix unpermuted_row_to_permuted_row =====
  if (global_id < num_rows * TopK) {
    int global_expert_id =
        is_topk_ids_int32 ? reinterpret_cast<int32_t*>(topk_ids)[global_id]
                          : reinterpret_cast<int64_t*>(topk_ids)[global_id];
    int local_expert_id = to_local_expert_id(global_expert_id, expert_map);

    if (local_expert_id != -1) {
      // local_old + base_offset = global_offset
      unpermuted_row_to_permuted_row[global_id] +=
          local_counts[local_expert_id];
    }
  }
}

struct ExpertCumsumConfig {
  static constexpr int GroupWorkItem = 256;
  static constexpr int WARP_SIZE = 16;
  static constexpr int EXCLUSIVE_SIZE = 1024;

  static inline size_t scratch_bytes(const int local_experts_num) {
    return static_cast<size_t>(2 * (local_experts_num + 1)) * sizeof(int32_t);
  }

  static inline sycl::nd_range<1> get_nd_range(const int local_experts_num) {
    int local_num = WARP_SIZE;
    while (local_num < local_experts_num && local_num < GroupWorkItem) {
      local_num <<= 1;
    }
    sycl::range<1> local(local_num);
    sycl::range<1> group(1);
    return sycl::nd_range<1>(local * group, local);
  }
};

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        ExpertCumsumConfig::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ExpertCumsum(
    int* rows_per_expert,
    int* expert_cumsum,
    const int local_experts_num,
    int* expert_scale_desc,
    int* expert_plan) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  auto local_id = item.get_local_id(0);
  auto local_range = item.get_local_range(0);

  int32_t* expert_cumsum_ptr = vllm::xpu::scratch_ptr<int32_t>();

  // Second SLM region: exclusive prefix sum of round_up_4(rows_per_expert),
  // i.e. the per-expert base row of the padded MN-major scale surface. Only
  // populated when that layout is requested.
  const bool padded_scales = expert_scale_desc != nullptr;
  const int desc_len = local_experts_num + 1;
  int32_t* expert_pad_cumsum_ptr = expert_cumsum_ptr + desc_len;

  expert_prefix_scan(
      item,
      rows_per_expert,
      local_experts_num,
      expert_cumsum_ptr,
      padded_scales ? expert_pad_cumsum_ptr : nullptr,
      padded_scales ? expert_plan : nullptr);

  for (int i = local_id; i < local_experts_num; i += local_range) {
    expert_cumsum[i] = expert_cumsum_ptr[i + 1];
  }

  if (padded_scales) {
    for (int i = local_id; i < desc_len; i += local_range) {
      expert_scale_desc[i] = expert_cumsum_ptr[i];
      expert_scale_desc[desc_len + i] = expert_pad_cumsum_ptr[i];
    }
  }
}

// Publish immutable copy destinations before the bandwidth-bound phase. This
// avoids a workgroup barrier in every route-copy group protecting the in-place
// transition from local expert offsets to global row offsets.
//
// Launched over an nd_range whose global size is num_routes rounded up to
// FinalizeRowMappingGroupSize, so out-of-range work-items exit early.
constexpr int FinalizeRowMappingGroupSize = 256;

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void FinalizeRowMapping(
    int* expert_map,
    int* row_mapping,
    int* inverse_mapping,
    const int* expert_cumsum,
    const void* topk_ids,
    bool ids_int32,
    int topk,
    int num_routes) {
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const size_t global_id = item.get_global_id(0);
  if (global_id >= static_cast<size_t>(num_routes)) return;
  const int route = global_id;
  const int global_expert = ids_int32
                                ? static_cast<const int32_t*>(topk_ids)[route]
                                : static_cast<const int64_t*>(topk_ids)[route];
  const int expert = to_local_expert_id(global_expert, expert_map);
  int offset = -1;
  if (expert >= 0) {
    const int base = expert == 0 ? 0 : expert_cumsum[expert - 1];
    const int count = expert_cumsum[expert] - base;
    // Rotate ranks by expert: equal counts would align copies on DRAM banks.
    int rank = row_mapping[route] + expert % count;
    if (rank >= count) rank -= count;
    offset = base + rank;
  }
  row_mapping[route] = offset;
  if (inverse_mapping && offset >= 0) inverse_mapping[offset] = route / topk;
}

// Ordered = true (1-byte elements only) walks the destination (permuted) rows
// instead of the source tokens; it needs permuted_to_unpermuted_row.
// With a balanced/deterministic routing consecutive tokens land on
// consecutive experts, so in token order the work-groups that run at the same
// time store rows a whole expert block apart - a fixed multi-MB stride that
// serialises on the memory channels for wide rows. In permuted-row order the
// concurrent groups write neighbouring rows of the same expert block.
//
// InlineScales (1-byte elements, token order): for launches where few routes
// are local (expert parallelism) the copy kernel also does FinalizeRowMapping's
// and ScaleRemap's work. It reads the in-expert ranks from `ranks`, publishes
// the final rows, and scatters the token's scales into the padded MN-major
// surface. Those two launches cost more than the rows they serve there.
template <typename TA, typename TS, int TopK, bool Ordered = false>
struct RemapHiddenStatesConfig {
  static constexpr int GroupWorkItem = 256;
  // The ordered fp8 fan-out runs on wide rows (> 4 KiB), where 16-wide
  // sub-groups were ahead of 32.
  static constexpr int WARP_SIZE = (Ordered && sizeof(TA) == 1) ? 16 : 32;
  static constexpr int ElemsPerItem = sizeof(float) * 4 / sizeof(TA);
  static constexpr int CopyWords = 4;
  static constexpr int CopyElemsPerItem =
      CopyWords * sizeof(uint32_t) / sizeof(TA);

  static inline sycl::nd_range<3>
  get_nd_range(const int num_rows, const int hidden_size) {
    int local_num = GroupWorkItem;
    if (local_num * CopyElemsPerItem > hidden_size) {
      local_num = sycl::max(
          WARP_SIZE,
          ((hidden_size + CopyElemsPerItem * WARP_SIZE - 1) /
           (CopyElemsPerItem * WARP_SIZE)) *
              WARP_SIZE);
    }
    sycl::range<3> local(1, 1, local_num);
    // Byte-light elements (fp8) are bound by load-message count: one group per
    // source token, reading it once and fanning the TopK stores out, minimises
    // loads. Byte-heavy elements (bf16/fp16) are write-bandwidth bound and need
    // the memory-level parallelism of one group per route (num_rows * TopK);
    // re-reading the source per route is free because siblings hit cache.
    if constexpr (sizeof(TA) == 1) {
      sycl::range<3> group(1, 1, num_rows);
      return sycl::nd_range<3>(local * group, local);
    } else {
      sycl::range<3> group(1, 1, num_rows * TopK);
      return sycl::nd_range<3>(local * group, local);
    }
  }
};

template <typename TA, typename TS, int TopK, bool Ordered, bool InlineScales>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        RemapHiddenStatesConfig<TA, TS, TopK, Ordered>::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<3>))
void RemapHiddenStates(
    TA* hidden_states,
    TS* hidden_states_scales,
    TA* remapped_hidden_states,
    TS* remapped_hidden_states_scales,
    int* unpermuted_row_to_permuted_row,
    const int* permuted_to_unpermuted_row,
    const int num_rows,
    const int hidden_size,
    const int block_k,
    int* expert_scale_desc,
    const int* ranks,
    const void* topk_ids,
    const bool ids_int32,
    const int* expert_map,
    const int local_experts_num) {
  static_assert(!InlineScales || (sizeof(TA) == 1 && !Ordered));
  using Cfg = RemapHiddenStatesConfig<TA, TS, TopK, Ordered>;
  constexpr int WARP_SIZE = Cfg::WARP_SIZE;
  constexpr int ElemsPerItem = Cfg::ElemsPerItem;
  constexpr int CopyWords = Cfg::CopyWords;
  constexpr int CopyElemsPerItem = Cfg::CopyElemsPerItem;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<3>();
  auto local_id = item.get_local_id(2);
  auto local_range = item.get_local_range(2);
  auto group_id = item.get_group(2);
  auto subgroup = item.get_sub_group();

  if constexpr (sizeof(TA) == 1) {
    // Byte-light element (fp8): one group per source token reads the token
    // once and fans the copy out to all TopK destination rows. fp8 is bound
    // by load-message count, so reading once (num_rows loads instead of
    // num_rows * TopK) is the win; loop_count is 1 at typical hidden sizes,
    // so each destination is still written in a single contiguous store.
    //
    // Ordered: group g walks the permuted rows p = g, g + num_rows, ... and
    // copies the token whose first live destination is p; the token's
    // other routes are skipped by that owner check.
    for (int p = group_id; p < (Ordered ? num_rows * TopK : group_id + 1);
         p += num_rows) {
      int row = group_id;
      if constexpr (Ordered) {
        row = permuted_to_unpermuted_row[p];
        if (row < 0) continue;
      }
      int output_row[TopK];
      int owner = -1;
      // InlineScales: row inside its expert, and the expert's base row,
      // leading dimension and row count on the padded scale surface.
      int scale_m[TopK];
      int scale_base[TopK];
      int scale_ld[TopK];
      int scale_rows[TopK];
      if constexpr (InlineScales) {
#pragma unroll
        for (int i = 0; i < TopK; ++i) {
          output_row[i] = ranks[row * TopK + i];
          if (owner < 0 && output_row[i] >= 0) owner = output_row[i];
        }
        if (owner < 0) {
          if (local_id == 0) {
#pragma unroll
            for (int i = 0; i < TopK; ++i) {
              unpermuted_row_to_permuted_row[row * TopK + i] = -1;
            }
          }
          return;
        }
        const int desc_len = local_experts_num + 1;
#pragma unroll
        for (int i = 0; i < TopK; ++i) {
          if (output_row[i] < 0) continue;
          const int global_expert =
              ids_int32 ? static_cast<const int32_t*>(topk_ids)[row * TopK + i]
                        : static_cast<int>(static_cast<const int64_t*>(
                              topk_ids)[row * TopK + i]);
          const int e = to_local_expert_id(global_expert, expert_map);
          const int base = expert_scale_desc[e];
          scale_rows[i] = expert_scale_desc[e + 1] - base;
          scale_base[i] = expert_scale_desc[desc_len + e];
          scale_ld[i] = expert_scale_desc[desc_len + e + 1] - scale_base[i];
          // Rotate ranks by expert, as FinalizeRowMapping does.
          int rank = output_row[i] + e % scale_rows[i];
          if (rank >= scale_rows[i]) rank -= scale_rows[i];
          scale_m[i] = rank;
          output_row[i] = base + rank;
        }
        if (local_id == 0) {
#pragma unroll
          for (int i = 0; i < TopK; ++i) {
            unpermuted_row_to_permuted_row[row * TopK + i] = output_row[i];
          }
        }
      } else {
#pragma unroll
        for (int i = 0; i < TopK; ++i) {
          output_row[i] = unpermuted_row_to_permuted_row[row * TopK + i];
          if (owner < 0 && output_row[i] >= 0) owner = output_row[i];
        }
      }
      if constexpr (Ordered) {
        if (owner != p) continue;
      } else {
        if (owner < 0) return;
      }

      int stride = local_range * ElemsPerItem;
      int copy_stride = local_range * CopyElemsPerItem;
      int loop_count = (hidden_size + copy_stride - 1) / copy_stride;

      for (int l = 0; l < loop_count; ++l) {
        const int subgroup_start = l * copy_stride + (local_id / WARP_SIZE) *
                                                         WARP_SIZE *
                                                         CopyElemsPerItem;
        if (subgroup_start + WARP_SIZE * CopyElemsPerItem <= hidden_size) {
          using CopyVector = sycl::vec<uint32_t, CopyWords>;
          namespace syclex = sycl::ext::oneapi::experimental;
          constexpr auto properties = syclex::properties{
              syclex::contiguous_memory, syclex::alignment<sizeof(CopyVector)>};
          CopyVector values;
          const auto* source = reinterpret_cast<const uint32_t*>(
              hidden_states + row * static_cast<int64_t>(hidden_size) +
              subgroup_start);
          syclex::group_load(subgroup, source, values, properties);
#pragma unroll
          for (int i = 0; i < TopK; ++i) {
            if (output_row[i] < 0) continue;
            auto* destination = reinterpret_cast<uint32_t*>(
                remapped_hidden_states +
                output_row[i] * static_cast<int64_t>(hidden_size) +
                subgroup_start);
            syclex::group_store(subgroup, values, destination, properties);
          }
          continue;
        }
        using load_type = sycl::vec<TA, ElemsPerItem>;
#pragma unroll
        for (int v = 0; v < CopyElemsPerItem / ElemsPerItem; ++v) {
          const int offset =
              subgroup_start +
              (local_id % WARP_SIZE + v * WARP_SIZE) * ElemsPerItem;
          if (offset >= hidden_size) continue;
          load_type data = *reinterpret_cast<load_type*>(
              hidden_states + row * static_cast<int64_t>(hidden_size) + offset);
#pragma unroll
          for (int i = 0; i < TopK; ++i) {
            if (output_row[i] < 0) continue;
            *reinterpret_cast<load_type*>(
                remapped_hidden_states +
                output_row[i] * static_cast<int64_t>(hidden_size) + offset) =
                data;
          }
        }
      }

      if (hidden_states_scales != nullptr &&
          remapped_hidden_states_scales != nullptr) {
        int64_t scaled_hidden_size = hidden_size / block_k;

        if (expert_scale_desc == nullptr) {
          loop_count = (scaled_hidden_size + stride - 1) / stride;

          for (int l = 0; l < loop_count; ++l) {
            int start_id = l * stride + local_id * ElemsPerItem;
            int remained_elems = scaled_hidden_size - start_id;

            if (remained_elems >= ElemsPerItem) {
              using load_type = sycl::vec<TS, ElemsPerItem>;
              load_type data;
              data = *(reinterpret_cast<load_type*>(
                  hidden_states_scales + row * scaled_hidden_size + start_id));
#pragma unroll
              for (int i = 0; i < TopK; ++i) {
                if (output_row[i] < 0) continue;
                *(reinterpret_cast<load_type*>(
                    remapped_hidden_states_scales +
                    output_row[i] * scaled_hidden_size + start_id)) = data;
              }
            } else if (remained_elems > 0) {
              TS data[ElemsPerItem];
#pragma unroll
              for (int e = 0; e < remained_elems; ++e) {
                data[e] = hidden_states_scales
                    [row * scaled_hidden_size + start_id + e];
              }

#pragma unroll
              for (int i = 0; i < TopK; ++i) {
                if (output_row[i] < 0) continue;
#pragma unroll
                for (int e = 0; e < remained_elems; ++e) {
                  remapped_hidden_states_scales
                      [output_row[i] * scaled_hidden_size + start_id + e] =
                          data[e];
                }
              }
            }
          }
        } else if constexpr (InlineScales) {
          // Element (m, k) of an expert lives at
          //   pad_base * scale_k + k * round_up_4(rows) + m
          for (int k = local_id; k < scaled_hidden_size; k += local_range) {
            const TS data = hidden_states_scales[row * scaled_hidden_size + k];
#pragma unroll
            for (int i = 0; i < TopK; ++i) {
              if (output_row[i] < 0) continue;
              const int64_t dst =
                  static_cast<int64_t>(scale_base[i]) * scaled_hidden_size +
                  static_cast<int64_t>(k) * scale_ld[i] + scale_m[i];
              remapped_hidden_states_scales[dst] = data;
              // The expert's last row also zeroes the column's M padding.
              if (scale_m[i] == scale_rows[i] - 1) {
                for (int m = scale_rows[i]; m < scale_ld[i]; ++m) {
                  remapped_hidden_states_scales[dst + (m - scale_m[i])] = TS(0);
                }
              }
            }
          }
        }
      }
    }
  } else {
    // Byte-heavy element (bf16/fp16): one group per route (num_rows * TopK
    // groups). These are write-bandwidth bound, and the memory-level
    // parallelism of TopK x more groups is what saturates write bandwidth;
    // re-reading the source per route is effectively free because sibling
    // routes hit cache. Folding routes into a per-token fan-out (fewer
    // groups) is what regressed bf16. Only instantiated with Ordered = false.
    const int row = group_id / TopK;
    const int output_row = unpermuted_row_to_permuted_row[group_id];
    if (output_row < 0) return;

    int stride = local_range * ElemsPerItem;
    int copy_stride = local_range * CopyElemsPerItem;
    int loop_count = (hidden_size + copy_stride - 1) / copy_stride;

    for (int l = 0; l < loop_count; ++l) {
      const int subgroup_start = l * copy_stride + (local_id / WARP_SIZE) *
                                                       WARP_SIZE *
                                                       CopyElemsPerItem;
      if (subgroup_start + WARP_SIZE * CopyElemsPerItem <= hidden_size) {
        using CopyVector = sycl::vec<uint32_t, CopyWords>;
        namespace syclex = sycl::ext::oneapi::experimental;
        constexpr auto properties = syclex::properties{
            syclex::contiguous_memory, syclex::alignment<sizeof(CopyVector)>};
        CopyVector values;
        const auto* source = reinterpret_cast<const uint32_t*>(
            hidden_states + row * static_cast<int64_t>(hidden_size) +
            subgroup_start);
        auto* destination = reinterpret_cast<uint32_t*>(
            remapped_hidden_states +
            output_row * static_cast<int64_t>(hidden_size) + subgroup_start);
        syclex::group_load(subgroup, source, values, properties);
        syclex::group_store(subgroup, values, destination, properties);
        continue;
      }
      using load_type = sycl::vec<TA, ElemsPerItem>;
#pragma unroll
      for (int v = 0; v < CopyElemsPerItem / ElemsPerItem; ++v) {
        const int offset =
            subgroup_start +
            (local_id % WARP_SIZE + v * WARP_SIZE) * ElemsPerItem;
        if (offset >= hidden_size) continue;
        load_type data = *reinterpret_cast<load_type*>(
            hidden_states + row * static_cast<int64_t>(hidden_size) + offset);
        *reinterpret_cast<load_type*>(
            remapped_hidden_states +
            output_row * static_cast<int64_t>(hidden_size) + offset) = data;
      }
    }

    if (hidden_states_scales != nullptr &&
        remapped_hidden_states_scales != nullptr) {
      int64_t scaled_hidden_size = hidden_size / block_k;

      if (expert_scale_desc == nullptr) {
        loop_count = (scaled_hidden_size + stride - 1) / stride;

        for (int l = 0; l < loop_count; ++l) {
          int start_id = l * stride + local_id * ElemsPerItem;
          int remained_elems = scaled_hidden_size - start_id;

          if (remained_elems >= ElemsPerItem) {
            using load_type = sycl::vec<TS, ElemsPerItem>;
            load_type data;
            data = *(reinterpret_cast<load_type*>(
                hidden_states_scales + row * scaled_hidden_size + start_id));
            *(reinterpret_cast<load_type*>(
                remapped_hidden_states_scales +
                output_row * scaled_hidden_size + start_id)) = data;
          } else if (remained_elems > 0) {
            TS data[ElemsPerItem];
#pragma unroll
            for (int e = 0; e < remained_elems; ++e) {
              data[e] =
                  hidden_states_scales[row * scaled_hidden_size + start_id + e];
            }

#pragma unroll
            for (int e = 0; e < remained_elems; ++e) {
              remapped_hidden_states_scales
                  [output_row * scaled_hidden_size + start_id + e] = data[e];
            }
          }
        }
      }
    }
  }
}

// Fused 2-kernel path (RowsPerExpertCount + this). Computes the expert cumsum
// in SLM and scatters the padded MN-major scales directly, avoiding the
// ExpertCumsum and ScaleRemap launches of the split path. Preferred for small
// row counts where those extra launches dominate.
//
// LocalCount (up to LocalCountMaxPairs pairs, i.e. decode): a single kernel.
// Every work-group counts all num_rows * TopK pairs itself in SLM and ranks
// its own pairs within their expert in flat pair order (a stable counting
// sort, so all work-groups agree without a global pass), and work-group 0
// writes the whole rows_per_expert. This removes the RowsPerExpertCount
// launch and the zero-fill rows_per_expert needs before it.
// Above LocalCountSmallPairs one strided pass over the pairs does both: each
// work-item adds its pairs to the SLM histogram and, for each of this row's
// TopK pairs, counts the earlier pairs of the same expert into an SLM rank
// slot (SLM atomics; hits are rare, about pairs / experts per pair). Two
// barriers in total. That replaced a per-pair sub-group scan over the earlier
// pairs, which is kept for tiny batches. This path always uses a 256-work-item
// group so the pair pass is not narrowed by wide (fp8) vectors.
// CRI, 128 experts, top-8, H 2048, us (old -> new): bf16 T=62 6.18 -> 5.13,
// T=74 7.61 -> 5.83; mxfp8 T=62 7.70 -> 7.08, T=74 9.40 -> 7.94; T <= 8
// unchanged. LocalCountMaxPairs was raised from 512 to 1024 on that basis
// (T=65..128 no longer take Memset + RowsPerExpertCount + remap).
template <typename TA, typename TS, int TopK, bool LocalCount>
struct RemapHiddenStatesFusedConfig {
  static constexpr int GroupWorkItem = 256;
  static constexpr int WARP_SIZE = 16;
  static constexpr int ElemsPerItem = sizeof(float) * 4 / sizeof(TA);
  static constexpr int EXCLUSIVE_SIZE = 1024;
  static constexpr int LocalCountMaxPairs = 1024;
  // Up to this many pairs the rank pass stages every pair's expert in SLM and
  // ranks with one sub-group per pair, on the narrow work-group (cheapest at
  // tiny batches); above it, the single-pass SLM-atomic rank on a full
  // 256-work-item group.
  static constexpr int LocalCountSmallPairs = 64;

  static inline sycl::nd_range<1>
  get_nd_range(const int num_rows, const int hidden_size) {
    int local_num = GroupWorkItem;
    // LocalCount past the small-batch path keeps the full work-group, so the
    // pair pass is not narrowed by 16-byte fp8 vectors (H 2048 fp8 -> 128
    // work-items); tiny batches keep the narrow group (cheaper launch).
    const bool wide = LocalCount && num_rows * TopK > LocalCountSmallPairs;
    if (!wide && local_num * ElemsPerItem > hidden_size) {
      local_num = (hidden_size + ElemsPerItem - 1) / ElemsPerItem;
    }
    sycl::range<1> local(local_num);
    sycl::range<1> group(num_rows);
    return sycl::nd_range<1>(local * group, local);
  }

  // int32 SLM entries: the two prefix tables (LocalCount counts in place),
  // plus for LocalCount the in-expert ranks of this row's pairs.
  static inline int slm_size(const int num_rows, const int local_experts_num) {
    return 2 * (local_experts_num + 1) +
           (LocalCount ? TopK + (num_rows * TopK <= LocalCountSmallPairs
                                     ? num_rows * TopK
                                     : 0)
                       : 0);
  }

  static inline size_t
  scratch_bytes(const int num_rows, const int local_experts_num) {
    return static_cast<size_t>(slm_size(num_rows, local_experts_num)) *
           sizeof(int32_t);
  }
};

template <typename TA, typename TS, int TopK, bool LocalCount>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        RemapHiddenStatesFusedConfig<TA, TS, TopK, LocalCount>::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void RemapHiddenStatesFused(
    TA* hidden_states,
    TS* hidden_states_scales,
    TA* remapped_hidden_states,
    TS* remapped_hidden_states_scales,
    int* expert_map,
    int* unpermuted_row_to_permuted_row,
    int* rows_per_expert,
    void* topk_ids,
    bool is_topk_ids_int32,
    const int num_rows,
    const int hidden_size,
    const int block_k,
    const int total_experts_num,
    const int local_experts_num,
    int* expert_scale_desc,
    int* expert_plan) {
  constexpr int ElemsPerItem =
      RemapHiddenStatesFusedConfig<TA, TS, TopK, LocalCount>::ElemsPerItem;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  auto local_id = item.get_local_id(0);
  auto local_range = item.get_local_range(0);
  auto group_id = item.get_group(0);

  int32_t* expert_cumsum_ptr = vllm::xpu::scratch_ptr<int32_t>();

  // Second SLM region: exclusive prefix sum of round_up_4(rows_per_expert),
  // i.e. the per-expert base row of the padded MN-major scale surface. Only
  // populated when that layout is requested.
  const bool padded_scales = expert_scale_desc != nullptr;
  const int desc_len = local_experts_num + 1;
  int32_t* expert_pad_cumsum_ptr = expert_cumsum_ptr + desc_len;
  // LocalCount only: in-expert ranks of this row's pairs.
  int32_t* pair_rank = expert_pad_cumsum_ptr + desc_len;

  // Everything that does not depend on the expert prefixes (this row's
  // expert ids and in-expert ranks, the first hidden chunk and the first
  // scales) is loaded before the scan so that those loads overlap it.
  int row = group_id;
  int global_expert_id[TopK];
  int local_expert_id[TopK];

  if (is_topk_ids_int32) {
    auto topk_ids_32 = reinterpret_cast<int32_t*>(topk_ids);
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      global_expert_id[i] = topk_ids_32[row * TopK + i];
    }
  } else {
    auto topk_ids_64 = reinterpret_cast<int64_t*>(topk_ids);
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      global_expert_id[i] = topk_ids_64[row * TopK + i];
    }
  }

  int local_row[TopK];
  if constexpr (!LocalCount) {
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      local_row[i] = unpermuted_row_to_permuted_row[row * TopK + i];
    }
  }

#pragma unroll
  for (int i = 0; i < TopK; ++i) {
    local_expert_id[i] = to_local_expert_id(global_expert_id[i], expert_map);
  }

  // A row with no local expert (expert parallelism) skips the scan and copy.
  bool any_local = false;
#pragma unroll
  for (int i = 0; i < TopK; ++i) {
    any_local |= local_expert_id[i] != -1;
  }
  if (!any_local && group_id != 0) {
    if (local_id == 0) {
#pragma unroll
      for (int i = 0; i < TopK; ++i) {
        unpermuted_row_to_permuted_row[row * TopK + i] = -1;
      }
    }
    return;
  }

  using load_type = sycl::vec<TA, ElemsPerItem>;
  auto hidden_states_base = hidden_states +
                            row * static_cast<int64_t>(hidden_size) +
                            local_id * ElemsPerItem;
  const int stride = local_range * ElemsPerItem;
  const bool has_first = local_id * ElemsPerItem < hidden_size;
  load_type first;
  if (has_first) {
    first = *(reinterpret_cast<load_type*>(hidden_states_base));
  }

  const bool with_scales = hidden_states_scales != nullptr &&
                           remapped_hidden_states_scales != nullptr;
  const int64_t scaled_hidden_size = with_scales ? hidden_size / block_k : 0;
  const bool has_first_scale =
      with_scales && padded_scales && local_id < scaled_hidden_size;
  TS first_scale{};
  if (has_first_scale) {
    first_scale = hidden_states_scales[row * scaled_hidden_size + local_id];
  }

  if constexpr (LocalCount) {
    constexpr int LocalCountSmallPairs =
        RemapHiddenStatesFusedConfig<TA, TS, TopK, LocalCount>::
            LocalCountSmallPairs;
    const int pairs = num_rows * TopK;
    using slm_atomic_t = sycl::atomic_ref<
        int,
        sycl::memory_order_relaxed,
        sycl::memory_scope_work_group,
        sycl::access::address_space::local_space>;
    if (pairs <= LocalCountSmallPairs) {
      // Small batch: stage every pair's local expert, then rank each of
      // this row's pairs with one sub-group scan over the earlier pairs.
      int32_t* pair_expert = pair_rank + TopK;
      for (int i = local_id; i < local_experts_num; i += local_range) {
        expert_cumsum_ptr[i] = 0;
      }
      for (int q = local_id; q < pairs; q += local_range) {
        const int g =
            is_topk_ids_int32
                ? reinterpret_cast<int32_t*>(topk_ids)[q]
                : static_cast<int>(reinterpret_cast<int64_t*>(topk_ids)[q]);
        pair_expert[q] = to_local_expert_id(g, expert_map);
      }
      sycl::group_barrier(item.get_group());
      for (int q = local_id; q < pairs; q += local_range) {
        const int e = pair_expert[q];
        if (e != -1) slm_atomic_t(expert_cumsum_ptr[e]).fetch_add(1);
      }
      auto sg = item.get_sub_group();
      const int sg_id = sg.get_group_linear_id();
      const int n_sg = sg.get_group_linear_range();
      const int lane = sg.get_local_linear_id();
      const int lanes = sg.get_local_linear_range();
      for (int i = sg_id; i < TopK; i += n_sg) {
        const int p = row * TopK + i;
        const int e = pair_expert[p];
        int cnt = 0;
        for (int q = lane; q < p; q += lanes)
          cnt += pair_expert[q] == e;
        cnt = sycl::reduce_over_group(sg, cnt, sycl::plus<int>());
        if (lane == 0) pair_rank[i] = cnt;
      }
      sycl::group_barrier(item.get_group());
    } else {
      for (int i = local_id; i < local_experts_num + TopK; i += local_range) {
        if (i < local_experts_num) {
          expert_cumsum_ptr[i] = 0;
        } else {
          pair_rank[i - local_experts_num] = 0;
        }
      }
      sycl::group_barrier(item.get_group());
      const int my_first = row * TopK;
      for (int q = local_id; q < pairs; q += local_range) {
        const int g =
            is_topk_ids_int32
                ? reinterpret_cast<int32_t*>(topk_ids)[q]
                : static_cast<int>(reinterpret_cast<int64_t*>(topk_ids)[q]);
        const int e = to_local_expert_id(g, expert_map);
        if (e == -1) continue;
        slm_atomic_t(expert_cumsum_ptr[e]).fetch_add(1);
#pragma unroll
        for (int i = 0; i < TopK; ++i) {
          if (e == local_expert_id[i] && q < my_first + i) {
            slm_atomic_t(pair_rank[i]).fetch_add(1);
          }
        }
      }
      sycl::group_barrier(item.get_group());
    }
  }

  // LocalCount scans the SLM counts in place.
  // Group 0 also writes the plan.
  expert_prefix_scan(
      item,
      LocalCount ? expert_cumsum_ptr : rows_per_expert,
      local_experts_num,
      expert_cumsum_ptr,
      padded_scales ? expert_pad_cumsum_ptr : nullptr,
      padded_scales && group_id == 0 ? expert_plan : nullptr);

  // Every work-group computes the same prefixes; group 0 publishes them so
  // that downstream consumers need neither a scan kernel nor a reorder pass.
  // Row 0 is the source row prefix, row 1 the padded scale row prefix;
  // per-expert row counts and leading dimensions are the successive
  // differences.
  if (group_id == 0) {
    if (padded_scales) {
      for (int i = local_id; i < desc_len; i += local_range) {
        expert_scale_desc[i] = expert_cumsum_ptr[i];
        expert_scale_desc[desc_len + i] = expert_pad_cumsum_ptr[i];
      }
    }
    if constexpr (LocalCount) {
      for (int i = local_id; i < local_experts_num; i += local_range) {
        rows_per_expert[i] = expert_cumsum_ptr[i + 1] - expert_cumsum_ptr[i];
      }
    }
  }
  if constexpr (LocalCount) {
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      local_row[i] = pair_rank[i];
    }
  }

  int rows_offset[TopK];
  int scale_block_off[TopK];
  int scale_block_ld[TopK];
  int scale_block_rows[TopK];
#pragma unroll
  for (int i = 0; i < TopK; ++i) {
    const int e = local_expert_id[i];
    if (e != -1) {
      rows_offset[i] = local_row[i] + expert_cumsum_ptr[e];
      if (padded_scales) {
        scale_block_off[i] = expert_pad_cumsum_ptr[e];
        scale_block_ld[i] =
            expert_pad_cumsum_ptr[e + 1] - expert_pad_cumsum_ptr[e];
        scale_block_rows[i] = expert_cumsum_ptr[e + 1] - expert_cumsum_ptr[e];
      } else {
        scale_block_off[i] = 0;
        scale_block_ld[i] = 0;
        scale_block_rows[i] = 0;
      }
    } else {
      rows_offset[i] = -1;
      scale_block_off[i] = 0;
      scale_block_ld[i] = 0;
      scale_block_rows[i] = 0;
    }
  }

  TA* remapped_hidden_states_base[TopK];
#pragma unroll
  for (int i = 0; i < TopK; ++i) {
    remapped_hidden_states_base[i] =
        remapped_hidden_states +
        rows_offset[i] * static_cast<int64_t>(hidden_size) +
        local_id * ElemsPerItem;
  }

  if (has_first) {
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      if (rows_offset[i] == -1) continue;
      *(reinterpret_cast<load_type*>(remapped_hidden_states_base[i])) = first;
    }
  }
  int loop_count = (hidden_size + stride - 1) / stride;
  for (int l = 1; l < loop_count; ++l) {
    if (l * stride + local_id * ElemsPerItem < hidden_size) {
      load_type data =
          *(reinterpret_cast<load_type*>(hidden_states_base + l * stride));
#pragma unroll
      for (int i = 0; i < TopK; ++i) {
        if (rows_offset[i] == -1) continue;
        *(reinterpret_cast<load_type*>(
            remapped_hidden_states_base[i] + l * stride)) = data;
      }
    }
  }

  if (with_scales) {
    if (padded_scales) {
      // Scatter directly into the per-expert MN-major, M-padded-to-4 surface
      // consumed by the mxfp grouped-GEMM mainloop, so no separate reorder
      // pass is needed. Element (m_local, k) of expert e lives at
      //   pad_prefix[e] * scale_k + k * round_up_4(rows[e]) + m_local
      for (int k = local_id; k < scaled_hidden_size; k += local_range) {
        TS data = k == local_id
                      ? first_scale
                      : hidden_states_scales[row * scaled_hidden_size + k];
#pragma unroll
        for (int i = 0; i < TopK; ++i) {
          if (rows_offset[i] == -1) continue;
          int64_t dst =
              static_cast<int64_t>(scale_block_off[i]) * scaled_hidden_size +
              static_cast<int64_t>(k) * scale_block_ld[i] + local_row[i];
          remapped_hidden_states_scales[dst] = data;
          // The expert's last row also zeroes the column's M padding, so
          // the surface needs no zero fill before this kernel.
          if (local_row[i] == scale_block_rows[i] - 1) {
            for (int m = scale_block_rows[i]; m < scale_block_ld[i]; ++m) {
              remapped_hidden_states_scales[dst + (m - local_row[i])] = TS(0);
            }
          }
        }
      }
    } else {
      loop_count = (scaled_hidden_size + stride - 1) / stride;

      for (int l = 0; l < loop_count; ++l) {
        int start_id = l * stride + local_id * ElemsPerItem;
        int remained_elems = scaled_hidden_size - start_id;

        if (remained_elems >= ElemsPerItem) {
          using scale_load_type = sycl::vec<TS, ElemsPerItem>;
          scale_load_type data;
          data = *(reinterpret_cast<scale_load_type*>(
              hidden_states_scales + row * scaled_hidden_size + start_id));
#pragma unroll
          for (int i = 0; i < TopK; ++i) {
            int offset = rows_offset[i];
            if (offset == -1) continue;
            *(reinterpret_cast<scale_load_type*>(
                remapped_hidden_states_scales + offset * scaled_hidden_size +
                start_id)) = data;
          }
        } else if (remained_elems > 0) {
          TS data[ElemsPerItem];
#pragma unroll
          for (int e = 0; e < remained_elems; ++e) {
            data[e] =
                hidden_states_scales[row * scaled_hidden_size + start_id + e];
          }

#pragma unroll
          for (int i = 0; i < TopK; ++i) {
            int offset = rows_offset[i];
            if (offset == -1) continue;
#pragma unroll
            for (int e = 0; e < remained_elems; ++e) {
              remapped_hidden_states_scales
                  [offset * scaled_hidden_size + start_id + e] = data[e];
            }
          }
        }
      }
    }
  }

  if (local_id == 0) {
#pragma unroll
    for (int i = 0; i < TopK; ++i) {
      unpermuted_row_to_permuted_row[row * TopK + i] = rows_offset[i];
    }
  }
}

template <typename TS>
struct ScaleRemapConfig {
  static constexpr int GroupWorkItem = 64;
  static constexpr int WARP_SIZE = 16;
  // Rows (m) each work-item transposes per column, matches a 16-byte vector.
  static constexpr int ScaleElemsPerItem = sizeof(float) * 4 / sizeof(TS);
  // Columns (k) handled by one work-group. Reading KBlock contiguous scales of
  // a gathered row at once amortizes the per-row gather across KBlock columns
  // (the whole row shares a cache line) instead of touching it one byte per
  // pass. Kept small so the (expert, k-block) grid stays highly parallel.
  static constexpr int KBlock = 4;

  static inline sycl::nd_range<1>
  get_nd_range(const int64_t scaled_hidden_size, const int local_experts_num) {
    int64_t k_blocks = (scaled_hidden_size + KBlock - 1) / KBlock;
    sycl::range<1> local(GroupWorkItem);
    sycl::range<1> group(static_cast<size_t>(k_blocks) * local_experts_num);
    return sycl::nd_range<1>(local * group, local);
  }
};

template <typename TS>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        ScaleRemapConfig<TS>::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemap(
    TS* hidden_states_scales,
    TS* remapped_hidden_states_scales,
    int* permuted_to_unpermuted_row,
    int* rows_per_expert,
    int* expert_scale_desc,
    const int64_t scaled_hidden_size,
    const int local_experts_num) {
  constexpr int ScaleElemsPerItem = ScaleRemapConfig<TS>::ScaleElemsPerItem;
  constexpr int KBlock = ScaleRemapConfig<TS>::KBlock;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  auto local_id = item.get_local_id(0);
  auto local_range = item.get_local_range(0);
  int64_t group_id = static_cast<int64_t>(item.get_group(0));

  int64_t k_blocks = (scaled_hidden_size + KBlock - 1) / KBlock;
  int kb = static_cast<int>(group_id % k_blocks);
  int e = static_cast<int>(group_id / k_blocks);
  int k0 = kb * KBlock;
  int k_cnt = KBlock;
  if (scaled_hidden_size - k0 < KBlock) {
    k_cnt = static_cast<int>(scaled_hidden_size - k0);
  }

  const int desc_len = local_experts_num + 1;
  int raw_base = expert_scale_desc[e];
  int pad_base = expert_scale_desc[desc_len + e];
  int rows_e = rows_per_expert[e];
  int ld = (rows_e + 3) & ~3;

  if (rows_e == 0) return;

  int64_t pad_col_base = static_cast<int64_t>(pad_base) * scaled_hidden_size;
  const bool row_stride_aligned = (scaled_hidden_size % KBlock == 0);

  int m_stride = local_range * ScaleElemsPerItem;
  for (int m_start = local_id * ScaleElemsPerItem; m_start < rows_e;
       m_start += m_stride) {
    int remained = rows_e - m_start;
    int m_cnt = remained >= ScaleElemsPerItem ? ScaleElemsPerItem : remained;

    // Gather the source row indices for this m-tile once; reused by every
    // column in the k-block.
    int orig_row[ScaleElemsPerItem];
#pragma unroll
    for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
      if (mi < m_cnt) {
        orig_row[mi] = permuted_to_unpermuted_row[raw_base + m_start + mi];
      }
    }

    if (m_cnt == ScaleElemsPerItem && k_cnt == KBlock) {
      // Fast path: one wide load pulls KBlock contiguous scales per gathered
      // row (amortizing the gather), transpose in registers, then write each
      // column back coalesced along m.
      using read_type = sycl::vec<TS, KBlock>;
      using write_type = sycl::vec<TS, ScaleElemsPerItem>;
      read_type rows[ScaleElemsPerItem];
      if (row_stride_aligned) {
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          rows[mi] = *(reinterpret_cast<read_type*>(
              hidden_states_scales +
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0));
        }
      } else {
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          int64_t src =
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0;
#pragma unroll
          for (int kk = 0; kk < KBlock; ++kk) {
            rows[mi][kk] = hidden_states_scales[src + kk];
          }
        }
      }
#pragma unroll
      for (int kk = 0; kk < KBlock; ++kk) {
        write_type w;
#pragma unroll
        for (int mi = 0; mi < ScaleElemsPerItem; ++mi) {
          w[mi] = rows[mi][kk];
        }
        *(reinterpret_cast<write_type*>(
            remapped_hidden_states_scales + pad_col_base +
            static_cast<int64_t>(k0 + kk) * ld + m_start)) = w;
      }
    } else {
      // Tail: partial m-tile or partial k-block, scalar fallback.
      for (int kk = 0; kk < k_cnt; ++kk) {
        int64_t dst_col_base =
            pad_col_base + static_cast<int64_t>(k0 + kk) * ld;
        for (int mi = 0; mi < m_cnt; ++mi) {
          remapped_hidden_states_scales[dst_col_base + m_start + mi] =
              hidden_states_scales
                  [static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size +
                   k0 + kk];
        }
        // Only the tile holding the expert's last row reaches here with
        // padding after it; zero it so no fill is needed beforehand.
        if (m_start + m_cnt == rows_e) {
          for (int m = rows_e; m < ld; ++m) {
            remapped_hidden_states_scales[dst_col_base + m] = TS(0);
          }
        }
      }
    }
  }
}

// ScaleRemap for 1-byte scales whose column count is a multiple of 16: a
// work-group transposes 16 columns instead of 4 and moves 4 bytes an access
// (ScaleRemap's 16-byte column stores are emitted a byte at a time).
struct ScaleRemapWideConfig {
  static constexpr int GroupWorkItem = 64;
  static constexpr int Rows = 16;
  static constexpr int KBlock = 16;
  // ScaleRemap's finer grid is ahead until its work-group count binds it
  // (experts x columns) or the launch moves this many scale bytes.
  static constexpr int64_t MinExpertColumns = 16384;
  static constexpr int64_t MinScaleBytes = int64_t(4) << 20;

  static constexpr bool covers(
      const int64_t scaled_hidden_size,
      const int64_t local_experts_num,
      const int64_t routes) {
    return scaled_hidden_size % KBlock == 0 &&
           (local_experts_num * scaled_hidden_size >= MinExpertColumns ||
            routes * scaled_hidden_size >= MinScaleBytes);
  }

  static inline sycl::nd_range<1>
  get_nd_range(const int64_t scaled_hidden_size, const int local_experts_num) {
    sycl::range<1> local(GroupWorkItem);
    sycl::range<1> group(
        static_cast<size_t>(scaled_hidden_size / KBlock) * local_experts_num);
    return sycl::nd_range<1>(local * group, local);
  }
};

SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<16>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapWide(
    uint8_t* hidden_states_scales,
    uint8_t* remapped_hidden_states_scales,
    int* permuted_to_unpermuted_row,
    int* rows_per_expert,
    int* expert_scale_desc,
    const int64_t scaled_hidden_size,
    const int local_experts_num) {
  constexpr int Rows = ScaleRemapWideConfig::Rows;
  constexpr int KBlock = ScaleRemapWideConfig::KBlock;
  using quad = sycl::vec<uint8_t, 4>;
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int local_id = static_cast<int>(item.get_local_id(0));
  const int local_range = static_cast<int>(item.get_local_range(0));
  const int64_t group_id = static_cast<int64_t>(item.get_group(0));

  const int64_t k_blocks = scaled_hidden_size / KBlock;
  const int k0 = static_cast<int>(group_id % k_blocks) * KBlock;
  const int e = static_cast<int>(group_id / k_blocks);

  const int desc_len = local_experts_num + 1;
  const int raw_base = expert_scale_desc[e];
  const int pad_base = expert_scale_desc[desc_len + e];
  const int rows_e = rows_per_expert[e];
  const int ld = (rows_e + 3) & ~3;
  if (rows_e == 0) return;

  const int64_t pad_col_base =
      static_cast<int64_t>(pad_base) * scaled_hidden_size;

  for (int m_start = local_id * Rows; m_start < rows_e;
       m_start += local_range * Rows) {
    const int m_cnt = rows_e - m_start >= Rows ? Rows : rows_e - m_start;
    int orig_row[Rows];
#pragma unroll
    for (int mi = 0; mi < Rows; ++mi) {
      if (mi < m_cnt) {
        orig_row[mi] = permuted_to_unpermuted_row[raw_base + m_start + mi];
      }
    }

    if (m_cnt == Rows) {
      quad rows[Rows][KBlock / 4];
#pragma unroll
      for (int mi = 0; mi < Rows; ++mi) {
#pragma unroll
        for (int j = 0; j < KBlock / 4; ++j) {
          rows[mi][j] = *(reinterpret_cast<const quad*>(
              hidden_states_scales +
              static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size + k0 +
              4 * j));
        }
      }
      const int64_t dst0 =
          pad_col_base + static_cast<int64_t>(k0) * ld + m_start;
#pragma unroll
      for (int kk = 0; kk < KBlock; ++kk) {
#pragma unroll
        for (int q = 0; q < Rows / 4; ++q) {
          quad w;
#pragma unroll
          for (int b = 0; b < 4; ++b)
            w[b] = rows[4 * q + b][kk / 4][kk % 4];
          *(reinterpret_cast<quad*>(
              remapped_hidden_states_scales + dst0 +
              static_cast<int64_t>(kk) * ld + 4 * q)) = w;
        }
      }
    } else {
      // The expert's last, partial tile; the padding after it is zeroed here.
      for (int kk = 0; kk < KBlock; ++kk) {
        const int64_t dst_col_base =
            pad_col_base + static_cast<int64_t>(k0 + kk) * ld;
        for (int mi = 0; mi < m_cnt; ++mi) {
          remapped_hidden_states_scales[dst_col_base + m_start + mi] =
              hidden_states_scales
                  [static_cast<int64_t>(orig_row[mi]) * scaled_hidden_size +
                   k0 + kk];
        }
        for (int m = rows_e; m < ld; ++m) {
          remapped_hidden_states_scales[dst_col_base + m] = 0;
        }
      }
    }
  }
}

// Scatters row-major e8m0 scales [num_rows, scale_k] into the per-expert
// MN-major, M-padded-to-4 surface: element (m, k) of expert e lives at
//   pad_prefix[e] * scale_k + k * round_up_4(rows[e]) + m.
//
// The work runs in the padded row space. Every expert starts at a multiple of
// 4 padded rows, so 4 consecutive padded rows (a quad) belong to one expert,
// and the quad's 4 scales of a column are one aligned uint32. A work-item
// takes one quad and a chunk of KC columns: it loads the 4 source rows'
// KC-byte slices (row indices from permuted_to_unpermuted_row), transposes
// them in registers and writes KC dwords; padding rows write 0, so the
// surface needs no zero fill. Consecutive lanes take consecutive quads of the
// same chunk, so every column store is a coalesced run of dwords. A quad finds
// its expert by a binary search over the padded prefix, staged in SLM.
//
// The previous kernel (one work-group per (expert, 4-column block), 16 rows
// per work-item) left most work-items idle at ~256 rows per expert and issued
// 16 dependent 4-byte gathers per work-item: 15.8 -> 5.2 us at m = 4096,
// 128 experts, top-8, scale_k 64 on Xe3p.
//
// A: load width in bytes. 4 when scale_k % KC == 0 (one vector load per row);
// 2 or 1 when scale_k % 4 != 0 (rows not dword aligned): KC / A narrow loads
// per row and the last chunk is masked.
struct ScaleRemapQuadConfig {
  static constexpr int GroupWorkItem = 256;
  static constexpr int WARP_SIZE = 16;
  static constexpr int MaxExperts = 1024;

  static inline int quads_bound(const int64_t num_routes, const int experts) {
    // Padded rows <= routes + 3 per expert.
    return static_cast<int>((num_routes + 3 * int64_t(experts) + 3) / 4);
  }
  static inline size_t scratch_bytes(const int experts) {
    return 2 * static_cast<size_t>(experts + 1) * sizeof(int);
  }
};

template <int KC, int A>
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::sub_group_size<
        ScaleRemapQuadConfig::WARP_SIZE>))
SYCL_EXT_ONEAPI_FUNCTION_PROPERTY((vllm::xpu::syclexp::nd_range_kernel<1>))
void ScaleRemapQuad(
    const uint8_t* __restrict__ hidden_states_scales,
    uint8_t* __restrict__ remapped_hidden_states_scales,
    const int* __restrict__ permuted_to_unpermuted_row,
    const int* __restrict__ expert_scale_desc,
    const int scale_k,
    const int local_experts_num,
    const int quads_bound,
    const int k_chunks) {
  static_assert(KC % 4 == 0 && (A == 1 || A == 2 || A == 4));
  const auto item = sycl::ext::oneapi::this_work_item::get_nd_item<1>();
  const int desc_len = local_experts_num + 1;
  int* pad = vllm::xpu::scratch_ptr<int>();
  int* raw = pad + desc_len;
  for (int i = item.get_local_id(0); i < desc_len;
       i += item.get_local_range(0)) {
    raw[i] = expert_scale_desc[i];
    pad[i] = expert_scale_desc[desc_len + i];
  }
  sycl::group_barrier(item.get_group());

  const int64_t gid = item.get_global_id(0);
  const int kc = static_cast<int>(gid / quads_bound);
  const int p = static_cast<int>(gid - int64_t(kc) * quads_bound) * 4;
  if (kc >= k_chunks || p >= pad[local_experts_num]) return;

  // Largest e with pad[e] <= p; empty experts (pad[e] == pad[e + 1]) are
  // skipped because the search goes to the last equal entry.
  int lo = 0, hi = local_experts_num - 1;
  while (lo < hi) {
    const int mid = (lo + hi + 1) >> 1;
    if (pad[mid] <= p) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  const int e = lo;
  const int m = p - pad[e];
  const int rows_e = raw[e + 1] - raw[e];
  const int ld = pad[e + 1] - pad[e];
  const int k0 = kc * KC;

  constexpr int W = KC / 4;
  using word_vec = sycl::vec<uint32_t, W>;
  word_vec r[4];
#pragma unroll
  for (int i = 0; i < 4; ++i) {
    r[i] = word_vec(0u);
    if (m + i < rows_e) {
      const int row = permuted_to_unpermuted_row[raw[e] + m + i];
      const uint8_t* s =
          hidden_states_scales + static_cast<int64_t>(row) * scale_k + k0;
      if constexpr (A < 4) {
        using load_t = std::conditional_t<A == 2, uint16_t, uint8_t>;
        const auto* sa = reinterpret_cast<const load_t*>(s);
#pragma unroll
        for (int j = 0; j < KC / A; ++j) {
          if (k0 + j * A < scale_k) {
            r[i][j * A / 4] |= uint32_t(sa[j]) << (8 * ((j * A) % 4));
          }
        }
      } else {
        r[i] = *reinterpret_cast<const word_vec*>(s);
      }
    }
  }
  // pad[e] * scale_k, k * ld and m are multiples of 4: dword aligned.
  uint32_t* out = reinterpret_cast<uint32_t*>(
      remapped_hidden_states_scales + static_cast<int64_t>(pad[e]) * scale_k +
      static_cast<int64_t>(k0) * ld + m);
  const int ldw = ld >> 2;
#pragma unroll
  for (int w = 0; w < W; ++w) {
#pragma unroll
    for (int b = 0; b < 4; ++b) {
      if constexpr (A < 4) {
        if (k0 + 4 * w + b >= scale_k) break;
      }
      const int sh = 8 * b;
      out[(4 * w + b) * ldw] =
          ((r[0][w] >> sh) & 0xFFu) | (((r[1][w] >> sh) & 0xFFu) << 8) |
          (((r[2][w] >> sh) & 0xFFu) << 16) | (((r[3][w] >> sh) & 0xFFu) << 24);
    }
  }
}

// True when ScaleRemapQuad can serve the launch; otherwise keep ScaleRemap.
inline bool scale_remap_quad_supported(
    const void* remapped_hidden_states_scales, const int local_experts_num) {
  return reinterpret_cast<uintptr_t>(remapped_hidden_states_scales) % 4 == 0 &&
         local_experts_num <= ScaleRemapQuadConfig::MaxExperts;
}

template <int N>
using scale_remap_int = std::integral_constant<int, N>;

// Columns per work-item when scale_k % 4 != 0.
constexpr int KCUnaligned = 16;

inline void ScaleRemapQuadLauncher(
    const uint8_t* hidden_states_scales,
    uint8_t* remapped_hidden_states_scales,
    const int* permuted_to_unpermuted_row,
    const int* expert_scale_desc,
    const int64_t num_routes,
    const int scale_k,
    const int local_experts_num,
    sycl::queue& queue) {
  using Cfg = ScaleRemapQuadConfig;
  const int quads_bound = Cfg::quads_bound(num_routes, local_experts_num);
  const auto submit = [&](auto kc_tag, auto width_tag) {
    constexpr int KC = decltype(kc_tag)::value;
    constexpr int A = decltype(width_tag)::value;
    const int k_chunks = (scale_k + KC - 1) / KC;
    const int64_t items = int64_t(quads_bound) * k_chunks;
    const int64_t groups =
        (items + Cfg::GroupWorkItem - 1) / Cfg::GroupWorkItem;
    constexpr auto kfn = ScaleRemapQuad<KC, A>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        sycl::nd_range<1>(groups * Cfg::GroupWorkItem, Cfg::GroupWorkItem),
        Cfg::scratch_bytes(local_experts_num),
        hidden_states_scales,
        remapped_hidden_states_scales,
        permuted_to_unpermuted_row,
        expert_scale_desc,
        scale_k,
        local_experts_num,
        quads_bound,
        k_chunks);
  };
  scale_remap_int<4> w4;
  if (scale_k % 32 == 0) {
    submit(scale_remap_int<32>{}, w4);
  } else if (scale_k % 16 == 0) {
    submit(scale_remap_int<16>{}, w4);
  } else if (scale_k % 8 == 0) {
    submit(scale_remap_int<8>{}, w4);
  } else if (scale_k % 4 == 0) {
    submit(scale_remap_int<4>{}, w4);
  } else if (scale_k % 2 == 0) {
    submit(scale_remap_int<KCUnaligned>{}, scale_remap_int<2>{});
  } else {
    submit(scale_remap_int<KCUnaligned>{}, scale_remap_int<1>{});
  }
}

template <typename TA, typename TS, int TopK>
void RemapHiddenStatesLauncher(
    TA* hidden_states,
    TS* hidden_states_scales,
    TA* remapped_hidden_states,
    TS* remapped_hidden_states_scales,
    int* expert_map,
    int* rows_per_expert,
    int* expert_cumsum,
    int* unpermuted_row_to_permuted_row,
    int* permuted_to_unpermuted_row,
    void* topk_ids,
    bool is_topk_ids_int32,
    const int num_rows,
    const int hidden_size,
    const int block_k,
    const int total_experts_num,
    const int local_experts_num,
    int* expert_scale_desc,
    int* expert_plan,
    bool use_split,
    bool ordered,
    bool inline_scales,
    sycl::queue& queue) {
  TORCH_CHECK(
      (local_experts_num <= ExpertCumsumConfig::EXCLUSIVE_SIZE),
      "local_experts_num exceeds the maximum supported number");
  TORCH_CHECK(
      (hidden_size % RemapHiddenStatesConfig<TA, TS, TopK>::ElemsPerItem == 0),
      "hidden_size must be divisible by ElemsPerItem");

  // rows_per_expert is an output: every path below writes all of it, so the
  // caller need not zero it.
  if (num_rows == 0) {
    queue.memset(rows_per_expert, 0, local_experts_num * sizeof(int));
    if (expert_scale_desc != nullptr) {
      queue.memset(
          expert_scale_desc, 0, 2 * (local_experts_num + 1) * sizeof(int));
    }
    if (expert_plan != nullptr) {
      queue.memset(expert_plan + 4 * local_experts_num, 0, 2 * sizeof(int));
    }
    return;
  }

  using LocalCountCfg = RemapHiddenStatesFusedConfig<TA, TS, TopK, true>;
  if (!use_split && num_rows * TopK <= LocalCountCfg::LocalCountMaxPairs) {
    constexpr auto kfn = RemapHiddenStatesFused<TA, TS, TopK, true>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        LocalCountCfg::get_nd_range(num_rows, hidden_size),
        LocalCountCfg::scratch_bytes(num_rows, local_experts_num),
        hidden_states,
        hidden_states_scales,
        remapped_hidden_states,
        remapped_hidden_states_scales,
        expert_map,
        unpermuted_row_to_permuted_row,
        rows_per_expert,
        topk_ids,
        is_topk_ids_int32,
        num_rows,
        hidden_size,
        block_k,
        total_experts_num,
        local_experts_num,
        expert_scale_desc,
        expert_plan);
    return;
  }

  // inline_scales: the ranks go to the spare inverse buffer, the copy kernel
  // reads them from there and writes the final rows.
  queue.memset(rows_per_expert, 0, local_experts_num * sizeof(int));
  {
    constexpr auto kfn = RowsPerExpertCount;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        RowsPerExpertCountConfig::get_nd_range(num_rows, TopK),
        RowsPerExpertCountConfig::scratch_bytes(local_experts_num),
        expert_map,
        rows_per_expert,
        topk_ids,
        is_topk_ids_int32,
        inline_scales ? permuted_to_unpermuted_row
                      : unpermuted_row_to_permuted_row,
        num_rows,
        TopK,
        local_experts_num);
  }

  if (!use_split) {
    // Fused 2-kernel path: compute the cumsum in SLM and scatter scales inline,
    // avoiding the split path's prefix, mapping, and scale-remap launches.
    using FusedCfg = RemapHiddenStatesFusedConfig<TA, TS, TopK, false>;
    constexpr auto kfn = RemapHiddenStatesFused<TA, TS, TopK, false>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        FusedCfg::get_nd_range(num_rows, hidden_size),
        FusedCfg::scratch_bytes(num_rows, local_experts_num),
        hidden_states,
        hidden_states_scales,
        remapped_hidden_states,
        remapped_hidden_states_scales,
        expert_map,
        unpermuted_row_to_permuted_row,
        rows_per_expert,
        topk_ids,
        is_topk_ids_int32,
        num_rows,
        hidden_size,
        block_k,
        total_experts_num,
        local_experts_num,
        expert_scale_desc,
        expert_plan);
    return;
  }

  {
    constexpr auto kfn = ExpertCumsum;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        ExpertCumsumConfig::get_nd_range(local_experts_num),
        ExpertCumsumConfig::scratch_bytes(local_experts_num),
        rows_per_expert,
        expert_cumsum,
        local_experts_num,
        expert_scale_desc,
        expert_plan);
  }

  if constexpr (sizeof(TA) == 1) {
    if (inline_scales) {
      using Cfg = RemapHiddenStatesConfig<TA, TS, TopK, false>;
      constexpr auto kfn = RemapHiddenStates<TA, TS, TopK, false, true>;
      vllm::xpu::sycl_kernel_submit<kfn>(
          queue,
          Cfg::get_nd_range(num_rows, hidden_size),
          0,
          hidden_states,
          hidden_states_scales,
          remapped_hidden_states,
          remapped_hidden_states_scales,
          unpermuted_row_to_permuted_row,
          static_cast<const int*>(nullptr),
          num_rows,
          hidden_size,
          block_k,
          expert_scale_desc,
          static_cast<const int*>(permuted_to_unpermuted_row),
          static_cast<const void*>(topk_ids),
          is_topk_ids_int32,
          static_cast<const int*>(expert_map),
          local_experts_num);
      return;
    }
  }

  {
    const int64_t num_routes = static_cast<int64_t>(num_rows) * TopK;
    const int64_t num_groups = (num_routes + FinalizeRowMappingGroupSize - 1) /
                               FinalizeRowMappingGroupSize;
    constexpr auto kfn = FinalizeRowMapping;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        num_groups * FinalizeRowMappingGroupSize,
        FinalizeRowMappingGroupSize,
        0,
        expert_map,
        unpermuted_row_to_permuted_row,
        permuted_to_unpermuted_row,
        expert_cumsum,
        topk_ids,
        is_topk_ids_int32,
        TopK,
        num_routes);
  }

  const auto submit_remap = [&](auto ordered_tag) {
    constexpr bool kOrdered = decltype(ordered_tag)::value;
    using Cfg = RemapHiddenStatesConfig<TA, TS, TopK, kOrdered>;
    constexpr auto kfn = RemapHiddenStates<TA, TS, TopK, kOrdered, false>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        Cfg::get_nd_range(num_rows, hidden_size),
        0,
        hidden_states,
        hidden_states_scales,
        remapped_hidden_states,
        remapped_hidden_states_scales,
        unpermuted_row_to_permuted_row,
        permuted_to_unpermuted_row,
        num_rows,
        hidden_size,
        block_k,
        expert_scale_desc,
        static_cast<const int*>(nullptr),
        static_cast<const void*>(nullptr),
        false,
        static_cast<const int*>(nullptr),
        0);
  };
  // bf16/fp16 stays in token order: walking permuted rows there turns the
  // cache-friendly sibling re-reads into scattered reads and was 2x slower.
  // FinalizeRowMapping has already filled permuted_to_unpermuted_row for the
  // ordered gather either way.
  if constexpr (sizeof(TA) == 1) {
    // Measured on the mx recipes, whose scales go to the padded surface (the
    // copy kernel places them otherwise). With an expert map most routes of
    // a token leave the rank, and the block copy needs the fan-out. It is
    // also ahead of the ordered copy.
    if (expert_map == nullptr && expert_scale_desc != nullptr &&
        remap_byte_row_blocks_covers(queue, hidden_size, TopK)) {
      launch_remap_byte_row_blocks(
          queue,
          reinterpret_cast<const uint8_t*>(hidden_states),
          reinterpret_cast<uint8_t*>(remapped_hidden_states),
          unpermuted_row_to_permuted_row,
          num_rows,
          hidden_size,
          TopK);
    } else if (ordered) {
      submit_remap(std::true_type{});
    } else {
      submit_remap(std::false_type{});
    }
  } else {
    submit_remap(std::false_type{});
  }

  if (expert_scale_desc != nullptr) {
    int64_t scaled_hidden_size = hidden_size / block_k;
    // The padded surface is e8m0 only (checked by remap_hidden_states).
    if constexpr (std::is_same_v<TS, uint8_t>) {
      // ScaleRemapQuad is ahead of ScaleRemapWide and ScaleRemap on every
      // launch measured (7 model shapes, 513 to 32768 tokens); those two stay
      // for surfaces it does not take.
      if (scale_remap_quad_supported(
              remapped_hidden_states_scales, local_experts_num)) {
        ScaleRemapQuadLauncher(
            hidden_states_scales,
            remapped_hidden_states_scales,
            permuted_to_unpermuted_row,
            expert_scale_desc,
            static_cast<int64_t>(num_rows) * TopK,
            static_cast<int>(scaled_hidden_size),
            local_experts_num,
            queue);
        return;
      }
      // Routes that stay on this rank.
      const int64_t routes = static_cast<int64_t>(num_rows) * TopK *
                             local_experts_num / total_experts_num;
      if (ScaleRemapWideConfig::covers(
              scaled_hidden_size, local_experts_num, routes)) {
        constexpr auto kfn = ScaleRemapWide;
        vllm::xpu::sycl_kernel_submit<kfn>(
            queue,
            ScaleRemapWideConfig::get_nd_range(
                scaled_hidden_size, local_experts_num),
            0,
            hidden_states_scales,
            remapped_hidden_states_scales,
            permuted_to_unpermuted_row,
            rows_per_expert,
            expert_scale_desc,
            scaled_hidden_size,
            local_experts_num);
        return;
      }
    }
    constexpr auto kfn = ScaleRemap<TS>;
    vllm::xpu::sycl_kernel_submit<kfn>(
        queue,
        ScaleRemapConfig<TS>::get_nd_range(
            scaled_hidden_size, local_experts_num),
        0,
        hidden_states_scales,
        remapped_hidden_states_scales,
        permuted_to_unpermuted_row,
        rows_per_expert,
        expert_scale_desc,
        scaled_hidden_size,
        local_experts_num);
  }
}

}  // namespace moe
}  // namespace vllm

void remap_hidden_states(
    torch::Tensor& hidden_states,  // [num_rows, hidden_size]
    const c10::optional<torch::Tensor>&
        hidden_states_scales,  // [num_rows, hidden_size // block_k] or empty
    torch::Tensor& remapped_hidden_states,  // [num_rows * TopK,
                                            // hidden_size]
    const c10::optional<torch::Tensor>&
        remapped_hidden_states_scales,  // [num_rows, hidden_size // block_k] or
                                        // empty
    const c10::optional<torch::Tensor>& expert_map,  // [total_experts_num]
    torch::Tensor& rows_per_expert,                  // [local_experts_num]
    torch::Tensor& unpermuted_row_to_permuted_row,   // [num_rows, TopK]
    torch::Tensor& topk_ids,                         // [num_rows, TopK]
    int64_t total_experts_num,
    int64_t local_experts_num,
    const c10::optional<torch::Tensor>& expert_scale_desc,
    const c10::optional<torch::Tensor>& expert_plan,
    const c10::optional<torch::Tensor>&
        permuted_to_unpermuted_row_out) {  // [num_rows * TopK] or none
  // The GEMMs' decode plan, written with the scale prefixes.
  if (expert_plan.has_value()) {
    TORCH_CHECK(
        expert_scale_desc.has_value(),
        "expert_plan needs expert_scale_desc (the padded MX scale layout)");
    TORCH_CHECK(
        expert_plan->device() == hidden_states.device(),
        "expert_plan must be on the same device as hidden_states");
    TORCH_CHECK(
        expert_plan->scalar_type() == torch::kInt32 &&
            expert_plan->is_contiguous() &&
            expert_plan->numel() >= 4 * (local_experts_num + 1) &&
            reinterpret_cast<uintptr_t>(expert_plan->data_ptr()) % 16 == 0,
        "expert_plan must be a contiguous, 16-byte aligned int32 tensor of at "
        "least 4 * (local_experts_num + 1) elements");
    TORCH_CHECK(
        hidden_states.size(0) * topk_ids.size(1) + 3 * local_experts_num <
            (int64_t(1) << vllm::moe::kPlanRowBits),
        "expert_plan is for decode-sized routing (too many rows)");
  }
  // dtype check
  TORCH_CHECK(
      hidden_states.scalar_type() == remapped_hidden_states.scalar_type(),
      "hidden_states and remapped_hidden_states must have save dtype");
  if (hidden_states_scales.has_value()) {
    TORCH_CHECK(
        remapped_hidden_states_scales.has_value(),
        "if hidden_states_scales is provided, remapped_hidden_states_scales "
        "must also be provided");
    TORCH_CHECK(
        hidden_states_scales->scalar_type() ==
            remapped_hidden_states_scales->scalar_type(),
        "hidden_states_scales and remapped_hidden_states_scales must have save "
        "dtype");
  }

  if (expert_map.has_value()) {
    TORCH_CHECK(
        expert_map->scalar_type() == torch::kInt32, "expert_map must be int32");
  }

  TORCH_CHECK(
      rows_per_expert.scalar_type() == torch::kInt32,
      "rows_per_expert must be int32");

  TORCH_CHECK(
      topk_ids.scalar_type() == torch::kInt64 ||
          topk_ids.scalar_type() == torch::kInt32,
      "topk_ids must be int64 or int32");

  int num_rows = hidden_states.size(0);
  int hidden_size = hidden_states.size(1);
  int TopK = topk_ids.size(1);
  int block_k = 1;
  // shape check
  TORCH_CHECK(
      remapped_hidden_states.size(0) == num_rows * TopK &&
          hidden_states.size(1) == remapped_hidden_states.size(1),
      "remapped_hidden_states must be [num_rows * TopK, "
      "hidden_size]");
  if (hidden_states_scales.has_value()) {
    block_k = hidden_size / hidden_states_scales->size(1);
    if (expert_scale_desc.has_value()) {
      // Padded MN-major surface: [total_padded_rows, scale_k] with
      // total_padded_rows >= num_rows * TopK + 3 * local_experts_num, since
      // each expert's M is rounded up to a multiple of 4.
      TORCH_CHECK(
          remapped_hidden_states_scales->scalar_type() == at::kFloat8_e8m0fnu,
          "the padded MN-major scale layout requires float8_e8m0fnu scales");
      TORCH_CHECK(
          remapped_hidden_states_scales->size(0) >=
                  num_rows * TopK + 3 * local_experts_num &&
              hidden_states_scales->size(1) ==
                  remapped_hidden_states_scales->size(1),
          "remapped_hidden_states_scales must be [num_rows * TopK + 3 * "
          "local_experts_num, hidden_size // block_k] when "
          "expert_scale_desc is given");
    } else {
      TORCH_CHECK(
          remapped_hidden_states_scales->size(0) == num_rows * TopK &&
              hidden_states_scales->size(1) ==
                  remapped_hidden_states_scales->size(1),
          "remapped_hidden_states_scales must be [num_rows * "
          "TopK, hidden_size // block_k]");
    }
  } else {
    TORCH_CHECK(
        !expert_scale_desc.has_value(),
        "expert_scale_desc requires hidden_states_scales");
  }

  if (expert_scale_desc.has_value()) {
    TORCH_CHECK(
        expert_scale_desc->scalar_type() == torch::kInt32 &&
            expert_scale_desc->is_contiguous() &&
            expert_scale_desc->dim() == 2 && expert_scale_desc->size(0) == 2 &&
            expert_scale_desc->size(1) == local_experts_num + 1,
        "expert_scale_desc must be a contiguous int32 [2, local_experts_num + "
        "1] tensor");
  }

  if (expert_map.has_value()) {
    TORCH_CHECK(
        expert_map->size(0) == total_experts_num,
        "expert_map must be [total_experts_num]");
  }
  TORCH_CHECK(
      rows_per_expert.size(0) == local_experts_num,
      "rows_per_expert must be [local_experts_num]");
  TORCH_CHECK(
      topk_ids.size(0) == num_rows && topk_ids.size(1) == TopK,
      "topk_ids must be [num_rows, TopK]");

  const at::DeviceGuard device_guard(hidden_states.device());
  auto& queue = vllm::xpu::vllmGetQueue();

  // Small row counts don't have enough rows per expert to amortize the split
  // path's prefix, mapping, and scale-remap launches (plus the inverse-map
  // allocation), so use the fused 2-kernel implementation there. Large row
  // counts benefit from independent route copies and ScaleRemap's coalesced
  // MN-major transpose.
  constexpr int kSplitRowThreshold = 512;
  const bool use_split = num_rows > kSplitRowThreshold;

  // A caller-provided permuted -> source row map is filled for moe_gather on
  // every launch its ordered gate may take (ordered_remap_gather.h). Only live
  // routes are written, so padding routes (topk id -1) leave -1 entries.
  // Smaller launches leave the map untouched. fp8/mx copies of wide rows also
  // run in permuted-row order (see RemapHiddenStates).
  static_assert(vllm::moe::kOrderedMinTokens > kSplitRowThreshold);
  const bool fills_inverse = permuted_to_unpermuted_row_out.has_value() &&
                             num_rows >= vllm::moe::kOrderedMinTokens;
  // mxfp4 packs two values a byte.
  const int64_t logical_hidden_size =
      hidden_states.scalar_type() == torch::kFloat4_e2m1fn_x2
          ? 2 * int64_t(hidden_size)
          : int64_t(hidden_size);
  const bool ordered = fills_inverse && vllm::moe::ordered_remap_gather(
                                            num_rows, logical_hidden_size);

  // Under expert parallelism most routes go to other ranks. While the routes
  // expected here carry at most kInlineScaleMaxBytes of scales, the copy
  // kernel finalizes the row mapping and scatters the scales itself, without
  // the FinalizeRowMapping and ScaleRemap launches. Above that its per-byte
  // scatter loses to ScaleRemap's coalesced transpose (six EP model shapes:
  // gains up to 250 KiB of scales, level or slower from 290 KiB on).
  constexpr int64_t kInlineScaleMaxBytes = int64_t(1) << 18;
  const bool byte_elements =
      hidden_states.scalar_type() == torch::kFloat8_e4m3fn ||
      hidden_states.scalar_type() == torch::kFloat4_e2m1fn_x2;
  const bool inline_scales =
      use_split && expert_map.has_value() && byte_elements &&
      hidden_states_scales.has_value() && expert_scale_desc.has_value() &&
      int64_t(num_rows) * TopK * local_experts_num / total_experts_num *
              (hidden_size / block_k) <=
          kInlineScaleMaxBytes;
  if (permuted_to_unpermuted_row_out.has_value()) {
    TORCH_CHECK(
        !expert_map.has_value(),
        "permuted_to_unpermuted_row_out is not supported with expert_map");
    TORCH_CHECK(
        permuted_to_unpermuted_row_out->scalar_type() == torch::kInt32 &&
            permuted_to_unpermuted_row_out->is_contiguous() &&
            permuted_to_unpermuted_row_out->numel() >= num_rows * TopK &&
            permuted_to_unpermuted_row_out->device() == hidden_states.device(),
        "permuted_to_unpermuted_row_out must be a contiguous int32 tensor of "
        "at least num_rows * TopK elements on the hidden_states device");
  }

  auto expert_cumsum = torch::empty_like(rows_per_expert);
  auto permuted_to_unpermuted_row =
      fills_inverse ? *permuted_to_unpermuted_row_out
      : (use_split && expert_scale_desc.has_value())
          ? torch::empty({num_rows * TopK}, rows_per_expert.options())
          : torch::Tensor();
  if (fills_inverse) permuted_to_unpermuted_row.fill_(-1);

#define LAUNCH_REMAP_HIDDEN_STATES(TA, TS, TopK)                              \
  vllm::moe::RemapHiddenStatesLauncher<TA, TS, TopK>(                         \
      reinterpret_cast<TA*>(hidden_states.data_ptr()),                        \
      hidden_states_scales.has_value()                                        \
          ? reinterpret_cast<TS*>(hidden_states_scales->data_ptr())           \
          : nullptr,                                                          \
      reinterpret_cast<TA*>(remapped_hidden_states.data_ptr()),               \
      remapped_hidden_states_scales.has_value()                               \
          ? reinterpret_cast<TS*>(remapped_hidden_states_scales->data_ptr())  \
          : nullptr,                                                          \
      expert_map.has_value() ? reinterpret_cast<int*>(expert_map->data_ptr()) \
                             : nullptr,                                       \
      reinterpret_cast<int*>(rows_per_expert.data_ptr()),                     \
      reinterpret_cast<int*>(expert_cumsum.data_ptr()),                       \
      reinterpret_cast<int*>(unpermuted_row_to_permuted_row.data_ptr()),      \
      permuted_to_unpermuted_row.defined()                                    \
          ? reinterpret_cast<int*>(permuted_to_unpermuted_row.data_ptr())     \
          : nullptr,                                                          \
      reinterpret_cast<void*>(topk_ids.data_ptr()),                           \
      topk_ids.scalar_type() == torch::kInt32,                                \
      num_rows,                                                               \
      hidden_size,                                                            \
      block_k,                                                                \
      total_experts_num,                                                      \
      local_experts_num,                                                      \
      expert_scale_desc.has_value()                                           \
          ? reinterpret_cast<int*>(expert_scale_desc->data_ptr())             \
          : nullptr,                                                          \
      expert_plan.has_value() ? expert_plan->data_ptr<int>() : nullptr,       \
      use_split,                                                              \
      ordered,                                                                \
      inline_scales,                                                          \
      queue);

#define DISPATCH_TOPK_LAUNCH(TA, TS, TopK)              \
  if (TopK == 1) {                                      \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 1);              \
  } else if (TopK == 2) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 2);              \
  } else if (TopK == 3) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 3);              \
  } else if (TopK == 4) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 4);              \
  } else if (TopK == 6) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 6);              \
  } else if (TopK == 7) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 7);              \
  } else if (TopK == 8) {                               \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 8);              \
  } else if (TopK == 10) {                              \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 10);             \
  } else if (TopK == 16) {                              \
    LAUNCH_REMAP_HIDDEN_STATES(TA, TS, 16);             \
  } else {                                              \
    throw std::runtime_error("Unsupported TopK value"); \
  }

  if (hidden_states.scalar_type() == torch::kFloat16) {
    using scalar_t = sycl::half;
    DISPATCH_TOPK_LAUNCH(scalar_t, float, TopK);
  } else if (hidden_states.scalar_type() == torch::kBFloat16) {
    using scalar_t = sycl::ext::oneapi::bfloat16;
    DISPATCH_TOPK_LAUNCH(scalar_t, float, TopK);
  } else if (hidden_states.scalar_type() == torch::kFloat32) {
    using scalar_t = float;
    DISPATCH_TOPK_LAUNCH(scalar_t, float, TopK);
  } else if (hidden_states.scalar_type() == torch::kFloat8_e4m3fn) {
    using scalar_t = uint8_t;
    if (!hidden_states_scales.has_value() ||
        hidden_states_scales->scalar_type() == torch::kFloat32) {
      DISPATCH_TOPK_LAUNCH(scalar_t, float, TopK);
    } else if (hidden_states_scales->scalar_type() == torch::kFloat8_e8m0fnu) {
      DISPATCH_TOPK_LAUNCH(scalar_t, uint8_t, TopK);
    } else {
      throw std::runtime_error("Unsupported data type in hidden_states_scales");
    }
  } else if (hidden_states.scalar_type() == torch::kFloat4_e2m1fn_x2) {
    using scalar_t = uint8_t;
    if (hidden_states_scales->scalar_type() == torch::kFloat8_e8m0fnu) {
      DISPATCH_TOPK_LAUNCH(scalar_t, uint8_t, TopK);
    } else {
      throw std::runtime_error("Unsupported data type in hidden_states_scales");
    }
  } else {
    throw std::runtime_error("Unsupported data type in hidden_states");
  }
}

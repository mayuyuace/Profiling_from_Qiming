#include <sycl/sycl.hpp>
#include <cstdio>
int main() {
  sycl::queue q{sycl::gpu_selector_v};
  auto d = q.get_device();
  namespace ie = sycl::ext::intel::info::device;
  std::printf("name %s\n", d.get_info<sycl::info::device::name>().c_str());
  std::printf("max_compute_units %u\n", d.get_info<sycl::info::device::max_compute_units>());
  std::printf("max_work_group_size %zu\n", d.get_info<sycl::info::device::max_work_group_size>());
  std::printf("local_mem_size %llu\n", (unsigned long long)d.get_info<sycl::info::device::local_mem_size>());
  std::printf("global_mem_cache_size %llu\n", (unsigned long long)d.get_info<sycl::info::device::global_mem_cache_size>());
  std::printf("global_mem_cache_line %u\n", d.get_info<sycl::info::device::global_mem_cache_line_size>());
  if (d.has(sycl::aspect::ext_intel_gpu_eu_count)) std::printf("eu_count %u\n", d.get_info<ie::gpu_eu_count>());
  if (d.has(sycl::aspect::ext_intel_gpu_slices)) std::printf("slices %u\n", d.get_info<ie::gpu_slices>());
  if (d.has(sycl::aspect::ext_intel_gpu_subslices_per_slice)) std::printf("subslices_per_slice %u\n", d.get_info<ie::gpu_subslices_per_slice>());
  if (d.has(sycl::aspect::ext_intel_gpu_eu_count_per_subslice)) std::printf("eu_per_subslice %u\n", d.get_info<ie::gpu_eu_count_per_subslice>());
  if (d.has(sycl::aspect::ext_intel_gpu_hw_threads_per_eu)) std::printf("hw_threads_per_eu %u\n", d.get_info<ie::gpu_hw_threads_per_eu>());
  if (d.has(sycl::aspect::ext_intel_gpu_eu_simd_width)) std::printf("eu_simd_width %u\n", d.get_info<ie::gpu_eu_simd_width>());
  if (d.has(sycl::aspect::ext_intel_memory_bus_width)) std::printf("memory_bus_width %u\n", d.get_info<ie::memory_bus_width>());
  if (d.has(sycl::aspect::ext_intel_memory_clock_rate)) std::printf("memory_clock_rate %u MHz\n", d.get_info<ie::memory_clock_rate>());
  if (d.has(sycl::aspect::ext_intel_max_mem_bandwidth)) std::printf("max_mem_bandwidth %llu\n", (unsigned long long)d.get_info<ie::max_mem_bandwidth>());
  return 0;
}

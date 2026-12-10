# [MoE] Faster ScaleRemap for the padded MN-major mxfp scale layout (−58 to −92%)

## Summary
On large launches, `remap_hidden_states` scatters the e8m0 activation scales into the per-expert
MN-major, M-padded-to-4 surface with `ScaleRemap`. That kernel is latency-bound. It moves ~2.4 MB at
m = 4096 (Qwen3-30B-A3B) but takes ~16.5 µs, about 15% of the whole op:
- Its grid is (expert, 4-column block), and each work-item handles 16 rows. At ~256 rows per expert,
  48 of the 64 work-items in a group have no rows.
- Each active work-item first loads 16 row indices, then makes 16 dependent 4-byte gathers.

This PR adds `ScaleRemapQuad`:
- It works in the padded row space. Every expert starts at a multiple of 4 padded rows, so 4
  consecutive padded rows (a quad) belong to one expert, and the quad's 4 scales of a column form
  one aligned uint32.
- A work-item takes one quad and a chunk of KC columns (KC = 32 / 16 / 8 / 4, the largest that
  divides `scale_k`). It loads the 4 source rows' KC-byte slices, transposes them in registers, and
  writes KC dwords. Consecutive lanes take consecutive quads, so every column store is a coalesced
  run of dwords.
- Padding rows store 0, so the surface still needs no zero fill.
- A quad finds its expert by a binary search over the padded prefix (`expert_scale_desc` row 1),
  which is staged in SLM per work-group. The kernel no longer needs `rows_per_expert`.
- When `scale_k % 4 != 0` (e.g. hidden 2880 → 90, or odd values like 45), source rows are not
  dword aligned. The kernel then uses 2-byte or 1-byte loads, KC = 16, and masks the last chunk.

`ScaleRemap` stays as the fallback if the scale surface pointer is not 4-byte aligned. Only the
split path is affected (`num_rows > 512`, `expert_scale_desc` set, and the copy kernel does not
take the scales inline). The output is bit-identical.

**Relation to `ScaleRemapWide` (#718, already on main).** That kernel is picked when `scale_k` is a
multiple of 16 and the launch has ≥ 16384 expert-columns or ≥ 4 MiB of scales. ScaleRemapQuad is
faster than it on every launch measured, including all of those it covers: DeepSeek-V3 at 513
tokens 27.1 → 4.8 µs, Qwen3-235B at 32768 tokens 54.0 → 42.6 µs (`perf_sweep.py`, clean L2).
ScaleRemapQuad is therefore tried first. ScaleRemapWide and ScaleRemap keep their rule and serve
the surfaces it does not take.

## Performance
Xe3p (0x674f), µs per call.

**Qwen3-30B-A3B, m = 4096, the 48 layers of a real prefill step (real routing):**

| | clean L2 | warm | after post layernorm (model state) |
|---|---|---|---|
| ScaleRemap → ScaleRemapQuad | 16.5 → 6.9 | 16.6 → 6.9 | 16.6 → 6.9 |
| whole `remap_hidden_states` | 80.8 → 71.1 | 101.2 → 91.5 | 105.7 → 95.9 |

That is −9.7 µs per MoE layer, ≈ −0.47 ms per 4096-token prefill step (48 layers).

**Kernel only, synthetic routing** (zipf over the local experts, clean L2), old → new
(`results/perf_sweep.log` also has uniform routing and a warm L2):

| shape (hidden, experts, top-k) | 513 | 1024 | 2048 | 4096 | 8192 | 16384 |
|---|---|---|---|---|---|---|
| Qwen3-30B-A3B (2048, 128, 8) | 14.6 → 3.8 | 14.9 → 4.2 | 13.7 → 4.7 | 18.0 → 5.3 | 33.1 → 8.1 | 54.8 → 12.1 |
| Qwen3-235B (4096, 128, 8) | 22.3 → 4.3 | 24.0 → 4.7 | 24.0 → 5.6 | 25.2 → 8.3 | 42.0 → 12.2 | 73.7 → 20.3 |
| gpt-oss (2880, 128, 4) | 15.2 → 6.7 | 18.2 → 6.9 | 23.0 → 7.2 | 25.8 → 7.8 | 42.8 → 12.1 | 82.1 → 20.7 |
| gpt-oss-20b (2880, 32, 4) | 8.9 → 6.4 | 9.4 → 6.8 | 13.4 → 7.0 | 25.1 → 7.5 | 48.0 → 11.8 | 91.6 → 19.5 |
| DeepSeek-V3 (7168, 256, 8) | 49.4 → 4.5 | 56.5 → 5.2 | 63.0 → 6.9 | 66.8 → 10.8 | 68.4 → 18.7 | 118.8 → 33.2 |
| DeepSeek-V3 EP8 (32 of 256 local) | 10.8 → 3.9 | 11.2 → 4.4 | 11.7 → 5.8 | 11.8 → 6.1 | 14.1 → 6.5 | 23.8 → 9.5 |
| Llama4-Maverick (5120, 128, 1) | 16.3 → 4.1 | 19.3 → 4.3 | 22.0 → 4.6 | 25.3 → 5.0 | 25.4 → 5.5 | 24.3 → 6.8 |

The new kernel is faster in every measured cell (both routings, clean and warm). The worst
new/old ratio is 0.83 (gpt-oss-20b, uniform routing, 16384 tokens).

## Testing
- `tests/fused_moe/test_remap_hidden_states.py` (rebased on `78210311`): 322 passed, including the new cases below.
  - `test_remap_hidden_states_split_padded`: hidden 2048 added (scale_k 64).
  - `test_remap_hidden_states_expert_map_padded`: scale_k 90 (mxfp8, hidden 2880), 45 (odd;
    mxfp4, 720 bytes, with dead ids) and 224 (mxfp8, hidden 7168, EP 32 of 256).
- Standalone, against the previous kernel: 1187 synthetic launches, all bit-identical over the
  whole output buffer. They cover scale_k 1…256 (including 1, 2, 3, 5, 45, 90), 1…1024 local
  experts, top-k 1…16, 513…8192 tokens, uniform / zipf / sparse / single-expert / no-padding /
  one-row-per-expert routing, and EP with 1–50% local routes.

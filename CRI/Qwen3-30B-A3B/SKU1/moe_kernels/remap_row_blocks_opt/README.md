# RemapByteRowBlocks (main #718): what limits it

Standalone probes for `csrc/moe/remap_row_blocks.cpp`, the uncached block copy that main uses for the
fp8 remap. The repo is only read. `build.sh` builds `librbb_probe.so` with `-DRBB_CC9`. The `.st`
store cache controls (variants 7, 8) make IGC crash, so they are left out.

```bash
bash build.sh
python bench_probe.py --device 0 --layers 8
```

`rbb_probe.cpp` variant 0 is the repo kernel verbatim. The variants that do the full copy (0, 1, 9,
4, 5, 6) match the installed remap's output byte for byte. Results (`results/probe_8layers.log`)
and conclusion: [`../../dirty_l2_analysis.md`](../../dirty_l2_analysis.md), section "Open item".

In short: the kernel is already at the ceiling of uncached stores. Uncached stores reach about
1.1 TB/s, against 1.26 TB/s for cached ones in steady state. Cached stores only look faster with a
clean L2, because their writeback lands on the next kernel. The kernel's extra time over a
store-only copy is its own reads. Nothing at kernel level is worth taking.

#!/usr/bin/env python3
import argparse
import csv
from datetime import datetime
from pathlib import Path


def read_csv(path):
    with path.open(newline="") as f:
        return list(csv.DictReader(f))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output-dir", required=True)
    args = parser.parse_args()
    out = Path(args.output_dir)
    rows = []
    for tp in (2, 4):
        path = out / f"collective_tp{tp}.csv"
        if path.exists():
            rows.extend(read_csv(path))

    report = out / "REPORT.md"
    lines = []
    lines.append("# Qwen3-30B-A3B TP2/TP4 Collective Validation")
    lines.append("")
    lines.append(f"Generated: {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}")
    lines.append("")
    lines.append("## Scope")
    lines.append("")
    lines.append("- BF16 all_reduce `[M, 2048]`: per-layer attention / MoE output, M = step tokens "
                 "(decode batch 52-74, full chunked-prefill step 4096).")
    lines.append("- BF16 lm_head all_gather `[M, vocab/tp] -> [M, 151936]`: M = requests sampled in "
                 "the step (decode batch, or a few to ~70 in mixed steps); vLLM never gathers "
                 "4096 rows here.")
    lines.append("- LMProj: `allreduce_latency_s` / `allgather_latency_s`, hardware preset "
                 "`CRIWS-128G` (`cri4`). LMProj is a hardware-peak (roofline) value.")
    lines.append("- Measured: XPU profiler device time per call, min over ranks (`dev_min`); "
                 "host wall time per call, max over ranks (`e2e_max`).")
    lines.append("- Gap: `Measured/LMProj` (100% = equal to the projection) and "
                 "`LMProj/Measured` (share of the projection achieved).")
    lines.append("")
    lines.append("## Results")
    for op in ("all_reduce", "all_gather"):
        sub = sorted((r for r in rows if r["op"] == op), key=lambda r: (int(r["tp"]), int(r["m"])))
        if not sub:
            continue
        lines.append("")
        lines.append(f"### {op}")
        lines.append("")
        lines.append("| TP | M | Shape | Message (MB) | Measured dev_min (us) | Measured e2e max (us) "
                     "| LMProj (us) | Measured/LMProj | LMProj/Measured | Impl |")
        lines.append("|---:|---:|---|---:|---:|---:|---:|---:|---:|---|")
        for row in sub:
            shape = (f"{row['input_shape']} -> {row['output_shape']}" if op == "all_gather"
                     else row["input_shape"])
            lines.append(
                f"| {row['tp']} | {row['m']} | {shape} | {float(row['message_mb']):.2f} | "
                f"{float(row['measured_dev_min_us']):.2f} | {float(row['measured_e2e_max_us']):.2f} | "
                f"{float(row['lmproj_us']):.2f} | {float(row['measured_to_lmproj_pct']):.1f}% | "
                f"{float(row['lmproj_to_measured_pct']):.1f}% | {row.get('impl', '')} |"
            )
    lines.append("")

    report.write_text("\n".join(lines) + "\n")
    print(report)


if __name__ == "__main__":
    main()

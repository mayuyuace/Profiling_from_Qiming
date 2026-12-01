#!/bin/bash
set -euo pipefail

# Run inside the qiming container. Uses 2 and then 4 XPUs.
OUT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source /mnt/disk1/qiming/my_envs/qiming_2969/bin/activate
export HTTPS_PROXY=http://proxy.ims.intel.com:911
export HTTP_PROXY=http://proxy.ims.intel.com:911
export http_proxy=http://proxy.ims.intel.com:911
export https_proxy=http://proxy.ims.intel.com:911
export no_proxy=.intel.com,intel.com,localhost,127.0.0.1,0.0.0.0

LMPROJ=/mnt/disk1/qiming/LMProj

mpirun --allow-run-as-root -n 2 python -u "$OUT/bench_collective_projection.py" \
  --lmproj-root "$LMPROJ" --output-dir "$OUT"

mpirun --allow-run-as-root -n 4 python -u "$OUT/bench_collective_projection.py" \
  --lmproj-root "$LMPROJ" --output-dir "$OUT"

python "$OUT/generate_report.py" --output-dir "$OUT"

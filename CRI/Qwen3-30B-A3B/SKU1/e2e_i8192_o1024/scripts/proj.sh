#!/bin/bash
# LMProj projection for the same 4 configs (question.txt), one batch size per run.
# -b is the prefill chunk the model projects (it always prefills a full -b chunk),
# so keep it = ISL (8192) even though the server budget is 10240.
LMPROJ_DIR=${LMPROJ_DIR:-/home/gta/qiming/LMProj/reference/projection/llama3}
OUT_DIR=${OUT_DIR:-"$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/results"}
mkdir -p "${OUT_DIR}"
cd "${LMPROJ_DIR}" || exit 1
for bs in ${CONCS:-2 8 32 128}; do
    AGGRESSIVE_ATTENTION=1 LOW_LATENCY_ADJUSTMENT=1 \
    python3 -B main.py -m qwen3-30b -d cri -g 1 -p '1 -1' -f -e 0.8 \
      -c 0 -i 8192 -o 1024 -q -b 8192 "${bs}" 2>&1 | tee "${OUT_DIR}/proj_c${bs}.log"
done

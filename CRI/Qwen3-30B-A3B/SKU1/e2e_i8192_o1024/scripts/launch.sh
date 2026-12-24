#!/bin/bash
# Full run: env from question.txt, then proj.sh + run.sh (all 4 concurrencies x 3 modes).
# Usage (host): docker exec -d qiming bash -lc "DEVICE=4 nohup bash <this dir>/launch.sh"
# Optional: CONCS="2 8" MODES="perf" (passed through to run.sh), VENV, VLLM_XPU.
cd /home/gta/qiming || exit 1
source ${VENV:-/home/gta/qiming/uv_envs/qiming_3484}/bin/activate
export HTTPS_PROXY=http://proxy.ims.intel.com:911
export HTTP_PROXY=http://proxy.ims.intel.com:911
export http_proxy=http://proxy.ims.intel.com:911
export https_proxy=http://proxy.ims.intel.com:911
export no_proxy=.intel.com,intel.com,localhost,127.0.0.1,0.0.0.0
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export VLLM_XPU=${VLLM_XPU:-/home/gta/qiming/vllm-xpu}
export ZE_AFFINITY_MASK=${DEVICE:-4}
mkdir -p $D/results
bash $D/proj.sh > $D/results/proj_stdout.log 2>&1
bash $D/run.sh > $D/results/run_all.log 2>&1
echo DONE >> $D/results/run_all.log

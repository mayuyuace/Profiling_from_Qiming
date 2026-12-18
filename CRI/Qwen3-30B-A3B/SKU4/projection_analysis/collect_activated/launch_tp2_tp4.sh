#!/bin/bash
# Container-side launcher: TP2 on cards 6,7, then TP4 on cards 4-7.
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd /mnt/disk1/qiming && source uv_envs/qiming_3484/bin/activate
export HTTPS_PROXY=http://proxy.ims.intel.com:911 HTTP_PROXY=http://proxy.ims.intel.com:911
export http_proxy=http://proxy.ims.intel.com:911 https_proxy=http://proxy.ims.intel.com:911
export no_proxy=.intel.com,intel.com,localhost,127.0.0.1,0.0.0.0
CASES='bf16:2:64 mxfp8:2:70' PORT=8312 ZE_AFFINITY_MASK=6,7 GPU_UTIL=0.85 \
    bash $D/run_collect.sh > $D/run_collect_tp2.out 2>&1
CASES='bf16:4:70 mxfp8:4:82' PORT=8313 ZE_AFFINITY_MASK=4,5,6,7 GPU_UTIL=${TP4_GPU_UTIL:-0.55} \
    bash $D/run_collect.sh > $D/run_collect_tp4.out 2>&1

#!/bin/bash
# Common environment for all runs. Usage: source env.sh
# Override before sourcing if your layout differs:
#   VENV=<python venv with torch-xpu + deep_symm + vllm-xpu>
#   DEEPSYMM_DIR=<deepsymm source checkout, only needed for run_moe.sh>
export BENCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV=${VENV:-/mnt/disk1/qiming/uv_envs/qiming_2969}
export DEEPSYMM_DIR=${DEEPSYMM_DIR:-/mnt/disk1/qiming/deepsymm}
source "$VENV/bin/activate"
export no_proxy=${no_proxy:-.intel.com,intel.com,localhost,127.0.0.1,0.0.0.0}
export OMPI_ALLOW_RUN_AS_ROOT=1 OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1

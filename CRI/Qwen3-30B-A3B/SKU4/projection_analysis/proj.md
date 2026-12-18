Quick Projection 侧：直接实跑了 Cong 的 projection 脚本（纯 Python、不依赖 GPU，几秒就能出结果），精确复现了 599.50 tok/s（AGGR=0）和 638.54 tok/s（AGGR=1），对比 Nightly #11332 实测 879.26 tok/s 刚好是 146.7% / 137.7%。
实测 Profiling 侧：45.9/128 active experts、MoE GEMM 8.03 ms、DeepSymm AR 2.45 ms、Attention 2.19 ms 这些数字都是之前在机器上跑真实 ShareGPT trace + VLLM_XPU_FUSED_MOE_PRINT_ACTIVATED_EXPERTS 实测出来的，并且和 LMProj 逐 kernel 对齐过。
跑 Cong 的 Quick Projection 其实很简单，不需要 GPU，拉下代码直接跑 main.py 就行：
1. 拉取代码
源码从 12/16 起已迁移到 LMProj 仓库的 reference/projection/ 目录（原仓库在 licongintel/frameworks.ai.pytorch.torch-ccl 的 smallallreduceforLLM 分支 src/test/gpu/projection/）：
Plain Text
git clone https://github.com/intel-sandbox/LMProj.git cd LMProj/reference/projection/llama3
(如果用旧仓库：git clone -b smallallreduceforLLM https://github.com/licongintel/frameworks.ai.pytorch.torch-ccl.git && cd frameworks.ai.pytorch.torch-ccl/src/test/gpu/projection/llama3)
2. 运行命令（SKU4 Qwen3-235B MXFP4 TP4, C=20, 3500/1500）
Case A：未开 AGGRESSIVE_ATTENTION（复现 599.50 tok/s → 146.7%）
Plain Text
LOW_LATENCY_ADJUSTMENT=1 QUANT_MOE_ONLY=1 AGGRESSIVE_ATTENTION=0 \   python3 main.py -d criws -e 0.8 -m qwen3-235b -u -i 3500 -o 1500 -q -b 3500 -g 4 -p "4 -1" 20
输出末尾：
Plain Text
Stationary requests: 20 TPOT: 33.20ms TTFT (1 iterations): 0.28s Output tokens per second: 599.50
Case B：开启 AGGRESSIVE_ATTENTION=1（对齐 FP8 KV Cache，638.54 tok/s → 137.7%）
Plain Text
LOW_LATENCY_ADJUSTMENT=1 QUANT_MOE_ONLY=1 AGGRESSIVE_ATTENTION=1 \   python3 main.py -d criws -e 0.8 -m qwen3-235b -u -i 3500 -o 1500 -q -b 3500 -g 4 -p "4 -1" 20
输出末尾：
Plain Text
Stationary requests: 20 TPOT: 31.17ms TTFT (1 iterations): 0.27s Output tokens per second: 638.54


3. 常用参数速查
环境变量：
LOW_LATENCY_ADJUSTMENT=1：低延迟模式（Cong 的 .bat 默认开）
QUANT_MOE_ONLY=1：仅量化 MoE（BF16 跑的话设为 0 并去掉 -u）
AGGRESSIVE_ATTENTION=1：按 FP8 KV cache 建模（设为 0 则是 BF16 KV）
CLI 参数：
-d criws：目标硬件（CRI SKU4 / workstation）
-e 0.8：efficiency factor
-m qwen3-235b：模型名
-u：MXFP4（FP4）量化标志（BF16 去掉此参数）
-i 3500 -o 1500 -q -b 3500：ISL=3500, OSL=1500, chunked prefill budget=3500
-g 4 -p "4 -1"：4 卡，TP=4（TP8 改成 -g 8 -p "8 -1"）
末尾的 20：并发数（concurrency / batch size，直接改数字即可 sweep）
(Windows 下把环境变量换成 set XXX=1、路径参考同级 CRIPRC/qwen3-235b.bat 即可。)
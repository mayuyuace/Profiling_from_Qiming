Model	Test Mode	SLA	Dtype Quant	TP	Conc	Input / Output	TPS
(tok/s)	TTFT
(ms)	TPOT
(ms)	Perf vs RTX
Pro 5000	vs
Projection


Qwen3-30B-A3B	E2E	TTFT ≤ 1 s,
TPOT ≤ 50 ms (mean)	BF16	1	54	3500/1500	1126.0	966.4	45.5	188.4%	161.8%
				2	64	3500/1500	2048.7	997.3	29.2	128.9%	not yet
				4	70	3500/1500	3285.4	890.6	20.0	123.7%	132.1%
			MXFP8	1	74	3500/1500	2295.9	937.1	29.9	144.4%	140.6%
				2	70	3500/1500	3349.8	862.6	19.6	125.1%	130.1%

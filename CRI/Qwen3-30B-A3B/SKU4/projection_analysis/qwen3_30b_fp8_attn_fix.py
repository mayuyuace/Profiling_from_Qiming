import subprocess,re,os
# MXFP8 only (FP8 attention). Prefill-chunk FMHA (3500 tok, ctx 0): measured us vs projection roofline (pre-eff) us,
# from Profiling_from_Qiming/CRI/Qwen3-30B-A3B/data/mxfp8/tp*/kernel_vs_projection.xlsx (len_3500)
D='/mnt/disk1/qiming/LMProj/reference/projection/llama3'
K={1:(254.6,173.3),2:(129.2,86.7),4:(66.0,43.3)}
C=[('MXFP8 TP1',1,74,2295.9,53),('MXFP8 TP2',2,70,3349.8,57),('MXFP8 TP4',4,82,4843.9,57)]
def run(tp,c,P=None):
    env=dict(os.environ,LOW_LATENCY_ADJUSTMENT='1',AGGRESSIVE_ATTENTION='1')
    if P: env['ROUTED_EXPERTS']=f'{P}:512'
    cmd=['python3','main.py','-d','criws','-e','0.8','-m','qwen3-30b','-f','-i','3500','-o','1500','-q','-b','3500']+(['-g',str(tp),'-p',f'{tp} -1'] if tp>1 else [])+[str(c)]
    o=subprocess.run(cmd,cwd=D,capture_output=True,text=True,env=env).stdout
    pre,dec=[float(x) for x in re.findall(r'total time:\s+([\d.]+)',o)]
    effs=re.findall(r'(?:Adjusted|Provided) efficiency: ([\d.]+)',o)
    tps=float(re.search(r'Output tokens per second: ([\d.]+)',o).group(1))
    return pre,dec,tps,effs
for n,tp,c,meas,P in C:
    m,r=K[tp]
    for lab,p in (('default',None),('real-routing',P)):
        pre,dec,tps,effs=run(tp,c,p)
        d=48*(m-r/float(effs[0]))*1e-6   # replace projected prefill-chunk attn (roofline/eff) with measured
        O=1500; T=O
        t2=c*O/((T-c)*dec+c*(pre+d))
        print(f'{n} {lab:13s} prefill-eff {effs[0]} pre {pre*1e3:.2f}ms +{d*1e3:.2f}ms dec {dec*1e3:.2f}ms  tps {tps:.1f} -> {t2:.1f}  vs {100*meas/tps:.1f}% -> {100*meas/t2:.1f}%')

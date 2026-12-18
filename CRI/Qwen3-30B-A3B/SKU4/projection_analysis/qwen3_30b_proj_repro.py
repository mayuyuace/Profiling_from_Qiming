import subprocess,re,os,math
D='/mnt/disk1/qiming/LMProj/reference/projection/llama3'
# name, fp8, tp, conc, measured tps, measured TPOT, measured avg active (decode, collect_activated/logs), aggr default
C=[('BF16 TP1',0,1,54,1126.0,45.5,58.39,0),('BF16 TP2',0,2,64,2048.7,29.2,66.7,0),('BF16 TP4',0,4,70,3285.4,20.0,72.43,0),
   ('MXFP8 TP1',1,1,74,2295.9,29.9,53.3,1),('MXFP8 TP2',1,2,70,3349.8,19.6,56.89,1),('MXFP8 TP4',1,4,82,4843.9,16.0,57.43,1)]
def pool(target,m):
    best=None
    for P in range(8,129):
        a=P*(1-(1-8/P)**m) if P>8 else 8
        if best is None or abs(a-target)<abs(best[1]-target): best=(P,a)
    return best[0]
def run(fp8,tp,c,aggr,re_=None,eff='0.8'):
    env=dict(os.environ,LOW_LATENCY_ADJUSTMENT='1',AGGRESSIVE_ATTENTION=str(aggr))
    if re_: env['ROUTED_EXPERTS']=f'{re_}:512'
    cmd=['python3','main.py','-d','criws','-e',eff,'-m','qwen3-30b']+(['-f'] if fp8 else [])+['-i','3500','-o','1500','-q','-b','3500']
    if tp>1: cmd+=['-g',str(tp),'-p',f'{tp} -1']
    cmd+=[str(c)]
    o=subprocess.run(cmd,cwd=D,env=env,capture_output=True,text=True).stdout
    dec=o.split('Median decoding step')[1]
    g=lambda k:float(re.search(k+r' time: ([\d.]+)us',dec).group(1))*48/1e3
    return dict(tps=float(re.search(r'Output tokens per second: ([\d.]+)',o).group(1)),tpot=float(re.search(r'TPOT: ([\d.]+)',o).group(1)),
        moe=g('MoE'),mha=g('MHA'),comm=g('Communication'),raw=float(re.search(r'Before adjustment: ([\d.]+)',dec).group(1))*1e3,
        eff=(re.search(r'(Adjusted|Provided) efficiency: ([\d.]+)',dec).group(2)))
for n,f,tp,c,tps,tpot,act,ag in C:
    P=pool(act,c)
    b=run(f,tp,c,ag); r=run(f,tp,c,ag,P); x=run(f,tp,c,1-ag); rx=run(f,tp,c,1-ag,P)
    print(f'== {n} C={c} meas {tps} tok/s TPOT {tpot}  pool={P}')
    for lab,v in [('default',b),('real-routing',r),(f'AGGR={1-ag}',x),(f'real-routing+AGGR={1-ag}',rx)]:
        print(f'  {lab:24s} tps {v["tps"]:8.1f} vs {(100*tps/v["tps"] if tps else float('nan')):6.1f}%  TPOT {v["tpot"]:6.2f}  raw-dec {v["raw"]:6.2f}ms eff {v["eff"]}  MoE {v["moe"]:6.2f} MHA {v["mha"]:6.2f} comm {v["comm"]:5.2f} (ms/step, pre-eff)')

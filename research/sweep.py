import glob, numpy as np, pandas as pd, sys
def load(files):
    dfs=[]
    for f in files:
        d=pd.read_csv(f,sep=';',dtype=str)
        for c in ['open','high','low','close']: d[c]=pd.to_numeric(d[c],errors='coerce')
        d=d.dropna(); d['t']=pd.to_datetime(d['datetime'],format='mixed'); dfs.append(d[['t','open','high','low','close']])
    d=pd.concat(dfs).drop_duplicates('t').sort_values('t').reset_index(drop=True); return d
def atr(h,l,c,n=14):
    pc=np.r_[c[0],c[:-1]]; tr=np.maximum(h-l,np.maximum(abs(h-pc),abs(l-pc)))
    return pd.Series(tr).ewm(alpha=1/n,adjust=False).mean().values
def run(d, k=3, look=100, mind=0.05, maxd=1.5, wick=0.5, rr2=2.0, tp1=1.0, trend=0, spread=0.25, slbuf=0.1, minR=0.3, maxR=3.0):
    h,l,c,o=[d[x].values for x in ('high','low','close','open')]; t=d['t'].values
    a=atr(h,l,c); ema=pd.Series(c).ewm(span=200,adjust=False).mean().values
    n=len(c); trades=[]; i=look+k+1; used=set(); pos=None
    # fractal levels confirmed k bars later
    while i<n-1:
        if pos is None:
            A=a[i]
            if A<=0: i+=1; continue
            # swing highs/lows in [i-look, i-k-1] not yet swept before bar i
            lo_i=i-look
            sig=None
            for j in range(i-k-1, lo_i, -1):
                if j-k<0: break
                if h[j]==h[j-k:j+k+1].max() and ('H',j) not in used:
                    lvl=h[j]
                    if h[j+1:i].max(initial=-1e9) > lvl: used.add(('H',j)); continue
                    rng=h[i]-l[i]
                    if h[i]>lvl+mind*A and h[i]-lvl<maxd*A and c[i]<lvl and rng>0 and (h[i]-max(o[i],c[i]))/rng>=wick:
                        if trend==0 or (trend==1 and c[i]<ema[i]) or (trend==-1 and c[i]>ema[i]):
                            sig=(-1,h[i]); used.add(('H',j)); break
                if l[j]==l[j-k:j+k+1].min() and ('L',j) not in used:
                    lvl=l[j]
                    if l[j+1:i].min(initial=1e9) < lvl: used.add(('L',j)); continue
                    rng=h[i]-l[i]
                    if l[i]<lvl-mind*A and lvl-l[i]<maxd*A and c[i]>lvl and rng>0 and (min(o[i],c[i])-l[i])/rng>=wick:
                        if trend==0 or (trend==1 and c[i]>ema[i]) or (trend==-1 and c[i]<ema[i]):
                            sig=(1,l[i]); used.add(('L',j)); break
            if sig:
                s,ext=sig; e=c[i]+(spread if s>0 else 0); stop=ext-s*slbuf*A - (0 if s>0 else -spread)
                R=abs(e-stop)
                if minR*A<=R<=maxR*A:
                    pos=dict(s=s,e=e,sl=stop,R=R,t1=e+s*tp1*R,t2=e+s*rr2*R,half=False,pnl=0.0,i=i)
            i+=1; continue
        # manage on bar i (worst case: SL first)
        s=pos['s']; hi,lo=h[i],l[i]
        bidlo, bidhi = lo, hi
        hitsl = (bidlo<=pos['sl']) if s>0 else (bidhi+spread>=pos['sl'])
        if hitsl:
            pos['pnl'] += (0.5 if pos['half'] else 1.0)*(pos['sl']-pos['e'])*s/pos['R']; trades.append((t[pos['i']],pos['pnl'])); pos=None; i+=1; continue
        ex_hi = bidhi if s>0 else None
        if not pos['half'] and ((s>0 and hi>=pos['t1']) or (s<0 and lo+spread<=pos['t1'])):
            pos['half']=True; pos['pnl']+=0.5*tp1; pos['sl']=pos['e']
        if (s>0 and hi>=pos['t2']) or (s<0 and lo+spread<=pos['t2']):
            pos['pnl']+= (0.5 if pos['half'] else 1.0)*rr2; trades.append((t[pos['i']],pos['pnl'])); pos=None
        elif i-pos['i']>96:
            px=c[i]; pos['pnl']+=(0.5 if pos['half'] else 1.0)*(px-pos['e'])*s/pos['R']; trades.append((t[pos['i']],pos['pnl'])); pos=None
        i+=1
    return trades
def stats(tr):
    if not tr: return dict(n=0)
    p=np.array([x[1] for x in tr]); h=len(p)//2
    srt=np.sort(p); trim=srt[:max(1,int(len(p)*0.98))]
    return dict(n=len(p),avgR=round(p.mean(),3),win=round((p>0).mean()*100),PF=round(p[p>0].sum()/max(1e-9,-p[p<0].sum()),2),h1=round(p[:h].sum(),1),h2=round(p[h:].sum(),1),trim=round(trim.mean(),3))
if __name__=="__main__":
    m15=load(glob.glob('/home/claude/bidir_ana/data/xauyear/m15_*.txt')+['/home/claude/live/data/xau_m15.txt'])
    print('M15 bars',len(m15),m15.t.iloc[0],m15.t.iloc[-1])
    m1=load(['/home/claude/bidir_ana/data/xau_m1_all.txt']).set_index('t')
    m5=m1.resample('5min').agg({'open':'first','high':'max','low':'min','close':'last'}).dropna().reset_index()
    print('M5 bars',len(m5))
    rows=[]
    for tfname,d in (('M15',m15),('M5',m5)):
        for trend in (0,1,-1):
            for wick in (0.4,0.6):
                for rr2 in (2.0,3.0):
                    s=stats(run(d,wick=wick,rr2=rr2,trend=trend)); rows.append(dict(tf=tfname,trend={0:'none',1:'with EMA200',-1:'against'}[trend],wick=wick,tp2=rr2,**s))
    print(pd.DataFrame(rows).to_string())

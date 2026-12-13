import numpy as np, pandas as pd, glob
from sweep import load, atr, stats
def run2(d,k=3,look=100,mind=0.05,maxd=1.5,wick=0.4,rr2=2.0,tp1=1.0,trend=0,spread=0.25,slbuf=0.1,wait=4,minR=0.3,maxR=3.0,tp1on=True):
    h,l,c,o=[d[x].values for x in ('high','low','close','open')]; t=d['t'].values
    a=atr(h,l,c); ema=pd.Series(c).ewm(span=200,adjust=False).mean().values
    n=len(c); trades=[]; used=set(); pos=None; pend=None; i=look+k+1
    while i<n-1:
        if pos is None and pend is not None:
            s,trig,ext,i0=pend
            if i-i0>wait: pend=None
            else:
                hit = (h[i]+spread>=trig) if s>0 else (l[i]<=trig)
                if hit:
                    e=trig+(0 if s<0 else 0); A=a[i0]
                    stop = ext - s*slbuf*A + (spread if s<0 else 0)
                    R=abs(e-stop)
                    if minR*A<=R<=maxR*A:
                        pos=dict(s=s,e=e,sl=stop,R=R,t1=e+s*tp1*R,t2=e+s*rr2*R,half=False,pnl=0.0,i=i)
                        pend=None
                        # same-bar SL check worst case
                        if (s>0 and l[i]<=pos['sl']) or (s<0 and h[i]+spread>=pos['sl']):
                            trades.append((t[i],-1.0)); pos=None
                        i+=1; continue
                    pend=None
        if pos is None:
            A=a[i]
            for j in range(i-k-1, i-look, -1):
                if j-k<0: break
                if h[j]==h[j-k:j+k+1].max() and ('H',j) not in used:
                    lvl=h[j]
                    if h[j+1:i].max(initial=-1e9)>lvl: used.add(('H',j)); continue
                    rng=h[i]-l[i]
                    if h[i]>lvl+mind*A and h[i]-lvl<maxd*A and c[i]<lvl and rng>0 and (h[i]-max(o[i],c[i]))/rng>=wick and (trend==0 or (trend==-1 and c[i]>ema[i]) or (trend==1 and c[i]<ema[i])):
                        pend=(-1,l[i],h[i],i); used.add(('H',j)); break
                if l[j]==l[j-k:j+k+1].min() and ('L',j) not in used:
                    lvl=l[j]
                    if l[j+1:i].min(initial=1e9)<lvl: used.add(('L',j)); continue
                    rng=h[i]-l[i]
                    if l[i]<lvl-mind*A and lvl-l[i]<maxd*A and c[i]>lvl and rng>0 and (min(o[i],c[i])-l[i])/rng>=wick and (trend==0 or (trend==-1 and c[i]<ema[i]) or (trend==1 and c[i]>ema[i])):
                        pend=(1,h[i]+spread,l[i],i); used.add(('L',j)); break
            i+=1; continue
        s=pos['s']
        if (s>0 and l[i]<=pos['sl']) or (s<0 and h[i]+spread>=pos['sl']):
            pos['pnl']+=(0.5 if pos['half'] else 1.0)*(pos['sl']-pos['e'])*s/pos['R']; trades.append((t[pos['i']],pos['pnl'])); pos=None; i+=1; continue
        if tp1on and not pos['half'] and ((s>0 and h[i]>=pos['t1']) or (s<0 and l[i]+spread<=pos['t1'])):
            pos['half']=True; pos['pnl']+=0.5*tp1; pos['sl']=pos['e']
        if (s>0 and h[i]>=pos['t2']) or (s<0 and l[i]+spread<=pos['t2']):
            pos['pnl']+=(0.5 if pos['half'] else 1.0)*rr2; trades.append((t[pos['i']],pos['pnl'])); pos=None
        elif i-pos['i']>96:
            pos['pnl']+=(0.5 if pos['half'] else 1.0)*(c[i]-pos['e'])*s/pos['R']; trades.append((t[pos['i']],pos['pnl'])); pos=None
        i+=1
    return trades
if __name__=="__main__" or True:
  pass
m15=load(glob.glob('/home/claude/bidir_ana/data/xauyear/m15_*.txt')+['/home/claude/live/data/xau_m15.txt'])
if __name__=="__main__":
    h1=m15.set_index('t').resample('1h').agg({'open':'first','high':'max','low':'min','close':'last'}).dropna().reset_index()
    rows=[]
    for name,d in (('M15',m15),('H1',h1)):
      for trend in (0,1,-1):
        for wick in (0.3,0.5):
          for rr2 in (2.0,3.0):
            for tp1on in (True,False):
              s=stats(run2(d,wick=wick,rr2=rr2,trend=trend,tp1on=tp1on)); rows.append(dict(tf=name,trend={0:'none',1:'with',-1:'against'}[trend],wick=wick,tp2=rr2,tp1_50=tp1on,**s))
    df=pd.DataFrame(rows); print(df.sort_values('avgR',ascending=False).head(14).to_string()); print('robust (both halves +, trim>0):', ((df.h1>0)&(df.h2>0)&(df.trim>0)).sum(),'of',len(df))

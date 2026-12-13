import pandas as pd, glob, numpy as np
from sweep import load, stats
from confirm import run2, m15
rows=[]
for k in (2,3,4):
  for look in (50,100,150):
    for wait in (2,4,6):
      for slbuf in (0.05,0.2):
        s=stats(run2(m15,k=k,look=look,wait=wait,slbuf=slbuf,wick=0.5,rr2=3.0,trend=1,tp1on=False)); rows.append(dict(k=k,look=look,wait=wait,slbuf=slbuf,**s))
df=pd.DataFrame(rows); print(df.describe().loc[['mean','min','max'],['n','avgR','PF','trim']].round(3))
print('positive avgR:',(df.avgR>0).sum(),'/',len(df),' robust:',((df.h1>0)&(df.h2>0)&(df.trim>0)).sum())
# spread stress + quarters on best
t=run2(m15,wick=0.5,rr2=3.0,trend=1,tp1on=False,spread=0.40); print('spread 0.40:',stats(t))
t=run2(m15,wick=0.5,rr2=3.0,trend=1,tp1on=False); q=pd.Series([x[1] for x in t],index=pd.to_datetime([x[0] for x in t])).resample('QE').agg(['count','sum']); print(q)

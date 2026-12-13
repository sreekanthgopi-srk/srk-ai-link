import json, glob, numpy as np, pandas as pd, itertools
def jload(files):
    c=[]
    for f in files: c+=json.load(open(f))
    d=pd.DataFrame(c).drop_duplicates('timestamp').sort_values('timestamp').reset_index(drop=True)
    d['t']=pd.to_datetime(d.timestamp,unit='s'); return d[['t','open','high','low','close']]
def csvload(files):
    out=[]
    for f in files:
        x=pd.read_csv(f,sep=';',dtype=str)
        for k in ['open','high','low','close']: x[k]=pd.to_numeric(x[k],errors='coerce')
        x=x.dropna(); x['t']=pd.to_datetime(x['datetime'],format='mixed'); out.append(x[['t','open','high','low','close']])
    return pd.concat(out).drop_duplicates('t').sort_values('t').reset_index(drop=True)
def rsi(c,n):
    d=pd.Series(c).diff(); g=d.clip(lower=0).ewm(alpha=1/n,adjust=False).mean(); l=(-d.clip(upper=0)).ewm(alpha=1/n,adjust=False).mean()
    return (100-100/(1+g/l)).values
def lotk(k,mode):
    return {'fixed':0.01,'linear':0.01*k,'marti':0.01*1.5**(k-1)}[mode]
def sim(d,rT=250,rE=10,lo=30,hi=70,entry='stop',arm=5,gap=10.0,legs=6,mode='linear',tp001=2.0,sp=0.25,both=True,warm=260):
    O,H,L,C=[d[x].values for x in ('open','high','low','close')]; n=len(C)
    RT=rsi(C,rT); RE=rsi(C,rE)
    bask=None; armed=0; armside=0; res=[]; maxdd=0.0; maxlegs=0; eq=0.0; curve=[]
    for i in range(warm,n):
        # manage open basket on bar i
        if bask:
            s=bask['s']; path=[(L[i],H[i]) if C[i]>=O[i] else (H[i],L[i])][0]
            for px in path:
                # add legs on adverse
                while len(bask['pos'])<legs:
                    last=bask['pos'][-1][0]
                    lvl=last-gap if s>0 else last+gap
                    if (s>0 and px<=lvl) or (s<0 and px+sp>=lvl):
                        k=len(bask['pos'])+1; bask['pos'].append((lvl,lotk(k,mode)))
                    else: break
                lots=sum(v for _,v in bask['pos']); 
                pl=sum(((px-e) if s>0 else (e-(px+sp)))*v*100 for e,v in bask['pos'])
                maxdd=min(maxdd,pl); maxlegs=max(maxlegs,len(bask['pos']))
                tgt=tp001*lots/0.01
                if pl>=tgt:
                    res.append((d.t.iloc[bask['i']],tgt,len(bask['pos']))); eq+=tgt; bask=None; break
            if bask: 
                curve.append(eq+sum(((C[i]-e) if s>0 else (e-(C[i]+sp)))*v*100 for e,v in bask['pos'])); continue
            curve.append(eq); continue
        curve.append(eq)
        # pending stop from armed setup (placed at previous bar high/low)
        if armed>0 and entry=='stop':
            trig=H[i-1]+sp if armside>0 else L[i-1]
            if (armside>0 and H[i]+sp>=trig) or (armside<0 and L[i]<=trig):
                e=max(trig,O[i]+sp) if armside>0 else min(trig,O[i])
                bask=dict(s=armside,i=i,pos=[(e if armside>0 else e,0.01)]); armed=0; continue
            armed-=1
        # new setup at close of bar i
        up=RT[i]>50; dn=RT[i]<50
        if up and RE[i]<lo: armed=arm; armside=1
        elif both and dn and RE[i]>hi: armed=arm; armside=-1
        if entry=='candle' and armed>0:
            if armside>0 and C[i]>O[i] and RE[i]>RE[i-1] and i+1<n: bask=dict(s=1,i=i+1,pos=[(O[i+1]+sp,0.01)]); armed=0
            elif armside<0 and C[i]<O[i] and RE[i]<RE[i-1] and i+1<n: bask=dict(s=-1,i=i+1,pos=[(O[i+1],0.01)]); armed=0
    openpl=curve[-1]-eq if curve else 0
    cv=np.array(curve); peak=np.maximum.accumulate(cv) if len(cv) else cv; eqdd=(cv-peak).min() if len(cv) else 0
    return dict(baskets=len(res),net_closed=round(eq,1),open_pl=round(openpl,1),max_float=round(maxdd,1),max_eq_dd=round(eqdd,1),max_legs=maxlegs,
                avg_legs=round(np.mean([r[2] for r in res]),1) if res else 0)
if __name__=="__main__":
    d1=jload(['data/d1.json']); h4=jload(['data/h4_b.json','data/h4_a.json'])
    m15=csvload(glob.glob('/home/claude/bidir_ana/data/xauyear/m15_*.txt')+['/home/claude/live/data/xau_m15.txt'])
    h1=m15.set_index('t').resample('1h').agg({'open':'first','high':'max','low':'min','close':'last'}).dropna().reset_index()
    print('D1',d1.t.iloc[0].date(),d1.t.iloc[-1].date(),len(d1),'| H4',h4.t.iloc[0].date(),h4.t.iloc[-1].date(),len(h4),'| H1',h1.t.iloc[0].date(),h1.t.iloc[-1].date(),len(h1))
    rows=[]
    for name,d,gaps in (('D1',d1,[30,60,100]),('H4',h4,[10,20,40]),('H1',h1,[5,10,20])):
        for entry in ('stop','candle'):
            for gap in gaps:
                for legs in (4,6,8):
                    for tp in (2.0,5.0):
                        for both in (False,True):
                            r=sim(d,entry=entry,gap=gap,legs=legs,tp001=tp,both=both,warm=260 if name!='D1' else 260)
                            rows.append(dict(tf=name,entry=entry,gap=gap,legs=legs,tp_per001=tp,sells=both,**r))
    df=pd.DataFrame(rows); df.to_csv('results.csv',index=False)
    pd.set_option('display.width',250)
    for tf in ('D1','H4','H1'):
        x=df[df.tf==tf]; x=x.assign(total=x.net_closed+x.open_pl)
        print(f'\n== {tf}: best 6 by total (closed + open) ==')
        print(x.sort_values('total',ascending=False).head(6).to_string(index=False))
        print(f'{tf}: settings with total>0: {(x.total>0).sum()}/{len(x)} | worst max floating: {x.max_float.min()}')

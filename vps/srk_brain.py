"""
SRK AI Brain - pure analysis functions (no MT5 import, so it can be tested offline).
Used by srk_ai_live.py on the VPS.

Inputs are pandas DataFrames of CLOSED candles (columns: time, open, high, low, close),
oldest first. All prices are the broker's own prices (read from MT5).

v2 - MULTI-AGENT. Each step is its own agent; the Coordinator combines them:
  1 Regime agent      H4 regime (trend side) + grid-timeframe regime (gold M15 / BTC H1)
  2 Bias agent        H4 direction (DI + EMA50 slope) -> UP / DOWN / FLAT
  3 Volatility agent  H1 ATR vs 100-bar median -> risk 1.0x or 0.5x (spike)
  4 Style selector    TREND -> single trade + trailing | RANGE -> LINEAR 4-stage grid | else none
  5 Timing agents     trend breakout stop  /  grid seed (EMA50 stretch + RSI 45/55)
  6 SL/TP planner     trend: SL 3 ATR, TP1 2.5R, runner trail 10-bar low/high
  7 Grid planner      lots 1-2-3-4, gap 1.5 ATR, basket TP avg+0.5 ATR (gold) / 0.8 ATR (BTC), last SL 1.5 ATR
  8 Coordinator       final orders + close instructions (risk veto + execution stay in the Executor EA)
  Tested (Twelve Data, walk-forward): trend H4 gold +0.23R BTC +0.48R; grid gold M15 +199 / BTC H1 +244 units.
  Tested and REJECTED (made results worse): H4-trend block on grids, volatility block on grids,
  Williams %R grid entry, >4 grid stages, martingale x2 / fixed lots.

v1 strategies (tested on Twelve Data, Oct 2025 - Dec 2026):
  TREND (H4 regime TREND)  -> Trend breakout: stop order beyond 20-candle H4 high/low + 0.1 ATR,
                              SL 3 ATR, TP1 2.5R on pos1, pos2 runner trails 10-candle H4 low/high after TP1
  RANGE (H1 regime RANGE)  -> Range reversal on M15: Bollinger 20/2.5 pierce + RSI 35/65 + close back inside,
                              SL swing - 0.5 ATR (0.8..2.5 ATR), TP1 middle band, TP2 opposite band
  otherwise                -> PAUSE (no new trades)
"""
import numpy as np, pandas as pd

NAMES = {0: "NEUTRAL", 1: "TREND", 2: "RANGE"}

def _tr(h, l, c):
    return np.r_[h[0] - l[0], np.maximum(h[1:], c[:-1]) - np.minimum(l[1:], c[:-1])]

def indicators(df):
    h, l, c = df.high.values, df.low.values, df.close.values
    tr = _tr(h, l, c)
    up = np.r_[0, h[1:] - h[:-1]]; dn = np.r_[0, l[:-1] - l[1:]]
    pdm = np.where((up > dn) & (up > 0), up, 0.0); mdm = np.where((dn > up) & (dn > 0), dn, 0.0)
    a = 1 / 14
    atrw = pd.Series(tr).ewm(alpha=a, adjust=False).mean().values
    pdi = 100 * pd.Series(pdm).ewm(alpha=a, adjust=False).mean().values / atrw
    mdi = 100 * pd.Series(mdm).ewm(alpha=a, adjust=False).mean().values / atrw
    adx = pd.Series(100 * np.abs(pdi - mdi) / np.maximum(pdi + mdi, 1e-9)).ewm(alpha=a, adjust=False).mean().values
    atr = pd.Series(tr).rolling(14).mean().values            # MT5 iATR (SMA of true range)
    ema = pd.Series(c).ewm(span=50, adjust=False).mean().values
    chop = (100 * np.log10(pd.Series(tr).rolling(14).sum() /
            (pd.Series(h).rolling(14).max() - pd.Series(l).rolling(14).min())) / np.log10(14)).values
    slope = (ema - np.r_[np.full(5, np.nan), ema[:-5]]) / atr
    return dict(adx=adx, pdi=pdi, mdi=mdi, atr=atr, chop=chop, slope=slope)

def regime(df, confirm=2, tA=25, rA=20, tC=45, rC=55, tS=0.30, rS=0.20):
    I = indicators(df)
    adx, chop, slope = I["adx"], I["chop"], I["slope"]
    raw = np.zeros(len(adx), int)
    raw[(adx >= tA) & ((chop <= tC) | (np.abs(slope) >= tS))] = 1
    raw[(adx <= rA) & ((chop >= rC) | (np.abs(slope) <= rS))] = 2
    raw[np.isnan(chop) | np.isnan(slope)] = 0
    i = len(adx) - 1
    reg = raw[i] if all(raw[i - k] == raw[i] for k in range(confirm)) else 0
    d = 1 if (I["pdi"][i] > I["mdi"][i] and slope[i] > 0) else (-1 if (I["mdi"][i] > I["pdi"][i] and slope[i] < 0) else 0)
    atr = I["atr"]
    return dict(reg=int(reg), dir=d, adx=float(adx[i]), chop=float(chop[i]), slope=float(slope[i]),
                atr=float(atr[i]), atr_med=float(np.nanmedian(atr[max(0, i - 100):i + 1])), I=I)

def trend_order(h4, r4, bid, ask, brk=20, trail=10, buf=0.10, sl_atr=3.0, tp1_r=2.5, adx_min=25):
    """Breakout stop order for the TREND bot (or None). r4 = regime(h4)."""
    I = r4["I"]; i = len(h4) - 1
    adx = I["adx"]; atr = I["atr"][i]
    if np.isnan(atr) or adx[i] < adx_min or adx[i] <= adx[i - 2]:
        return None, "Trend: ADX not >= %d and rising" % adx_min
    side = 1 if I["pdi"][i] > I["mdi"][i] else (-1 if I["mdi"][i] > I["pdi"][i] else 0)
    if side == 0:
        return None, "Trend: DI flat"
    hh = h4.high.values[-brk:].max(); ll = h4.low.values[-brk:].min()
    lvl = hh + buf * atr if side == 1 else ll - buf * atr
    if (side == 1 and ask >= lvl) or (side == -1 and bid <= lvl):
        return None, "Trend: price already beyond level (no chase)"
    R = sl_atr * atr
    sl = lvl - side * R; tp1 = lvl + side * R * tp1_r
    return dict(strat="T", side="BUY" if side == 1 else "SELL", type="STOP", price=lvl, sl=sl, tp1=tp1, tp2=0.0,
                bar=int(h4.time.values[-1])), "Trend: %s stop %.2f" % ("BUY" if side == 1 else "SELL", lvl)

def trend_trail(h4, trail=10):
    return dict(T_BUY=float(h4.low.values[-trail:].min()), T_SELL=float(h4.high.values[-trail:].max()))

def range_order(m15, h1, bid, ask, bbp=20, dev=2.5, rlo=35, rhi=65, slbuf=0.5, minsl=0.8, maxsl=2.5, min_tp=0.5, box=30):
    """Market entry for the RANGE bot on the last CLOSED M15 candle (or None)."""
    H, L, C, O = m15.high.values, m15.low.values, m15.close.values, m15.open.values
    tr = _tr(H, L, C); atr = pd.Series(tr).rolling(14).mean().values
    s = pd.Series(C); mid = s.rolling(bbp).mean().values; sd = s.rolling(bbp).std(ddof=0).values
    up = mid + dev * sd; lo = mid - dev * sd
    d = s.diff(); g = d.clip(lower=0).ewm(alpha=1 / 14, adjust=False).mean(); ls = (-d.clip(upper=0)).ewm(alpha=1 / 14, adjust=False).mean()
    rsi = (100 - 100 / (1 + g / ls)).values
    j = len(C) - 1
    if np.isnan(atr[j]) or np.isnan(lo[j]):
        return None, "Range: not enough data"
    boxH = h1.high.values[-box:].max(); boxL = h1.low.values[-box:].min()
    for side in (1, -1):
        if side == 1:
            sig = (L[j] < lo[j] or L[j - 1] < lo[j - 1]) and min(rsi[j], rsi[j - 1]) <= rlo and C[j] > lo[j] and C[j] >= boxL
        else:
            sig = (H[j] > up[j] or H[j - 1] > up[j - 1]) and max(rsi[j], rsi[j - 1]) >= rhi and C[j] < up[j] and C[j] <= boxH
        if not sig:
            continue
        e = ask if side == 1 else bid
        swing = min(L[j], L[j - 1]) if side == 1 else max(H[j], H[j - 1])
        sl = swing - slbuf * atr[j] if side == 1 else swing + slbuf * atr[j]
        R = side * (e - sl)
        if R < minsl * atr[j]:
            R = minsl * atr[j]; sl = e - side * R
        if R > maxsl * atr[j]:
            return None, "Range: SL too wide - skipped"
        if side * (mid[j] - e) < min_tp * R:
            return None, "Range: too close to middle band - skipped"
        return dict(strat="R", side="BUY" if side == 1 else "SELL", type="MARKET", price=e, sl=sl, tp1=mid[j],
                    tp2=(up[j] if side == 1 else lo[j]), bar=int(m15.time.values[-1])), \
               "Range: %s band reversal RSI %.0f" % ("BUY" if side == 1 else "SELL", rsi[j] if side == 1 else rsi[j])
    return None, "Range: waiting for band pierce + RSI"

def analyse(h1, h4, m15, bid, ask):
    """Full decision for one symbol. Returns dict with mode, sides, risk, note, orders, trail, close."""
    r1, r4 = regime(h1), regime(h4)
    risk = 0.5 if r1["atr_med"] > 0 and r1["atr"] > 2 * r1["atr_med"] else 1.0
    orders, close, why = [], [], ""
    if r4["reg"] == 1:
        mode = "TREND"; buy = int(r4["dir"] >= 0); sell = int(r4["dir"] <= 0)
        o, why = trend_order(h4, r4, bid, ask)
        if o and ((o["side"] == "BUY" and buy) or (o["side"] == "SELL" and sell)):
            orders.append(o)
        close.append("R")                                   # market trending: no range trades
    elif r1["reg"] == 2:
        mode = "RANGE"; buy = sell = 1
        o, why = range_order(m15, h1, bid, ask)
        if o: orders.append(o)
        close.append("TP")                                  # cancel trend pending stops (open trend trades keep trailing)
    else:
        mode = "PAUSE"; buy = sell = 0
        close.append("TP")
        why = "PAUSE: market neither trending nor ranging"
    note = (f"H4 {NAMES[r4['reg']]} ADX {r4['adx']:.0f} CHOP {r4['chop']:.0f} dir {r4['dir']:+d} | "
            f"H1 {NAMES[r1['reg']]} ADX {r1['adx']:.0f} CHOP {r1['chop']:.0f}" + (" | vol spike" if risk < 1 else ""))
    return dict(mode=mode, buy=buy, sell=sell, risk=risk, note=note, why=why, orders=orders,
                trail=trend_trail(h4), close=close)


# ---------------------------------------------------------------- v2 agents
GRID_CFG = {  # tested defaults per symbol family
    "GOLD": dict(tf="M15", k=1.5, rsi=45, gap=1.5, tp=0.5, lastsl=1.5, stages=4, lots=[1, 2, 3, 4]),
    "BTC":  dict(tf="H1",  k=0.75, rsi=45, gap=1.5, tp=0.8, lastsl=1.5, stages=4, lots=[1, 2, 3, 4]),
}

def bias_agent(r4):
    return {1: "UP", -1: "DOWN", 0: "FLAT"}[r4["dir"]]

def volatility_agent(r1):
    if r1["atr_med"] > 0 and r1["atr"] > 2 * r1["atr_med"]:
        return 0.5, "SPIKE %.1fx" % (r1["atr"] / r1["atr_med"])
    return 1.0, "normal %.1fx" % (r1["atr"] / r1["atr_med"] if r1["atr_med"] > 0 else 0)

def style_selector(r4, rg):
    trend = "SINGLE+TRAIL" if r4["reg"] == 1 else "none"
    grid = "GRID" if rg["reg"] == 2 else "none"
    return trend, grid

def grid_seed_agent(g, cfg):
    """Grid seed on the last CLOSED candle of the grid timeframe (or None)."""
    C = g.close.values; H = g.high.values; L = g.low.values
    atr = pd.Series(_tr(H, L, C)).rolling(14).mean().values
    ema = pd.Series(C).ewm(span=50, adjust=False).mean().values
    d = pd.Series(C).diff(); gg = d.clip(lower=0).ewm(alpha=1 / 14, adjust=False).mean(); ls = (-d.clip(upper=0)).ewm(alpha=1 / 14, adjust=False).mean()
    rsi = (100 - 100 / (1 + gg / ls)).values
    j = len(C) - 1; A = atr[j]
    if np.isnan(A):
        return None, "Grid: not enough data"
    for s in (1, -1):
        stretch = C[j] <= ema[j] - cfg["k"] * A if s == 1 else C[j] >= ema[j] + cfg["k"] * A
        rs = rsi[j] <= cfg["rsi"] if s == 1 else rsi[j] >= 100 - cfg["rsi"]
        if stretch and rs:
            tp1 = ema[j]
            if s * (tp1 - C[j]) < 0.2 * A:
                tp1 = C[j] + s * 0.5 * A
            return dict(side="BUY" if s == 1 else "SELL", ref=float(C[j]), tp1=float(tp1), gap=cfg["gap"] * A, tpd=cfg["tp"] * A,
                        sld=cfg["lastsl"] * A, stages=cfg["stages"], lots=cfg["lots"], bar=int(g.time.values[-1])), \
                   "Grid: %s seed (%.1f ATR from EMA50, RSI %.0f)" % ("BUY" if s == 1 else "SELL", abs(C[j] - ema[j]) / A, rsi[j])
    return None, "Grid: waiting for stretch %.2f ATR + RSI %d/%d" % (cfg["k"], cfg["rsi"], 100 - cfg["rsi"])

def analyse_v2(h1, h4, m15, bid, ask, family):
    """Coordinator: runs all agents for one symbol. family = 'GOLD' or 'BTC'."""
    cfg = GRID_CFG[family]
    g = m15 if cfg["tf"] == "M15" else h1
    r1, r4, rg = regime(h1), regime(h4), regime(g)
    bias = bias_agent(r4)
    risk, vol = volatility_agent(r1)
    st_trend, st_grid = style_selector(r4, rg)
    orders, grids, close, why = [], [], [], []
    # TREND style: single breakout trade with trailing runner
    if st_trend != "none":
        o, w = trend_order(h4, r4, bid, ask)
        if o and ((o["side"] == "BUY" and bias != "DOWN") or (o["side"] == "SELL" and bias != "UP")):
            orders.append(o)
        why.append(w)
    else:
        close.append("TP")                                   # no trend: cancel pending trend stops
    # RANGE style: grid basket on its own timeframe
    if st_grid != "none":
        s, w = grid_seed_agent(g, cfg)
        if s: grids.append(s)
        why.append(w)
    elif rg["reg"] == 1:
        close.append("G")                                    # grid timeframe trending: close open grid (tested)
    if st_trend == "none" and st_grid == "none":
        why.append("PAUSE: no trend, no range")
    mode = "TREND" if st_trend != "none" else ("RANGE" if st_grid != "none" else "PAUSE")
    if st_trend != "none" and st_grid != "none":
        mode = "TREND+GRID"
    buy = int(mode != "PAUSE" and bias != "DOWN" or st_grid != "none")
    sell = int(mode != "PAUSE" and bias != "UP" or st_grid != "none")
    agents = (f"Regime H4 {NAMES[r4['reg']]} (ADX {r4['adx']:.0f}) / {cfg['tf']} {NAMES[rg['reg']]} (ADX {rg['adx']:.0f}) | "
              f"Bias {bias} | Vol {vol} | Style {st_trend} / {st_grid}")
    note = (f"H4 {NAMES[r4['reg']]} ADX {r4['adx']:.0f} CHOP {r4['chop']:.0f} dir {r4['dir']:+d} | "
            f"{cfg['tf']} {NAMES[rg['reg']]} ADX {rg['adx']:.0f} CHOP {rg['chop']:.0f}" + (" | vol spike" if risk < 1 else ""))
    return dict(mode=mode, buy=buy, sell=sell, risk=risk, note=note, why=" ; ".join(why), orders=orders, grids=grids,
                trail=trend_trail(h4), close=close, agents=agents, grid_tf=cfg["tf"])

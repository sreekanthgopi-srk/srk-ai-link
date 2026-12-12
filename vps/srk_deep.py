"""
SRK DEEP ANALYSIS - multi-agent market analyst (pure Python, no MT5 import).
Input: closed candles (DataFrame: time/datetime, open, high, low, close), oldest first.
Every agent returns: vote (-1 sell .. +1 buy), weight, and its findings (text).
The Coordinator only allows a trade when the CORE agents agree (strict mode) and the
Risk agent approves the reward:risk. Supporting agents raise or lower confidence.

Agents (17):
  CORE        1 Market structure (HH/HL/LH/LL, BOS, CHoCH) per timeframe
              2 Multi-timeframe alignment (D1 -> H4 -> H1)
              3 Trend indicators (EMA 20/50/200 stack, SuperTrend, Ichimoku, MACD, PSAR)
              4 Momentum (RSI, Stochastic, CCI, Williams %R, ROC, MACD histogram, divergence)
              5 Regime / strength (ADX, DI, Choppiness)
  SUPPORT     6 Candle patterns (16 patterns, weighted higher at key levels)
              7 Chart patterns (double top/bottom, H&S, triangles, channels, flags, wedges, range box)
              8 Support / resistance + liquidity sweeps
              9 Fibonacci (retracement zone + extension targets)
             10 Pivot points (daily + weekly classic)
             11 Volatility (ATR percentile, Bollinger squeeze / expansion)
             12 Extension / mean distance (over-stretched warning)
             13 Entry timing (M15 trigger in the trade direction)
  CONTEXT    14 Session / market-open state
             15 Macro & event risk (fed in as text from news / calendar)
  DECISION   16 Coordinator (strict confluence vote)
             17 Risk planner (entry, structure SL, TP1/TP2 at levels, R:R gate, size)
Volume is not used: the data feed has no reliable volume for spot gold / BTC CFDs.
"""
import numpy as np, pandas as pd

# ------------------------------------------------------------------ helpers
def prep(df):
    d = df.copy()
    if "datetime" not in d.columns:
        d["datetime"] = pd.to_datetime(d["time"], unit="s")
    d = d[["datetime", "open", "high", "low", "close"]].astype({"open": float, "high": float, "low": float, "close": float})
    d = d.sort_values("datetime").drop_duplicates("datetime").reset_index(drop=True)
    rng = d.high - d.low
    med = rng.rolling(200, min_periods=20).median()
    return d[(rng > 0) & ~(rng < 0.05 * med)].reset_index(drop=True)   # drop closed-market flat bars

def resample(d, rule):
    r = d.set_index("datetime").resample(rule, label="left", closed="left").agg(
        {"open": "first", "high": "max", "low": "min", "close": "last"}).dropna().reset_index()
    return r[(r.high - r.low) > 0].reset_index(drop=True)

def atr(d, n=14):
    h, l, c = d.high.values, d.low.values, d.close.values
    tr = np.r_[h[0] - l[0], np.maximum(h[1:], c[:-1]) - np.minimum(l[1:], c[:-1])]
    return pd.Series(tr).rolling(n).mean().values, tr

def ema(x, n): return pd.Series(x).ewm(span=n, adjust=False).mean().values

def rsi(c, n=14):
    d = pd.Series(c).diff(); g = d.clip(lower=0).ewm(alpha=1 / n, adjust=False).mean(); l = (-d.clip(upper=0)).ewm(alpha=1 / n, adjust=False).mean()
    return (100 - 100 / (1 + g / l)).values

def adx_di(d, n=14):
    h, l, c = d.high.values, d.low.values, d.close.values
    tr = np.r_[h[0] - l[0], np.maximum(h[1:], c[:-1]) - np.minimum(l[1:], c[:-1])]
    up = np.r_[0, h[1:] - h[:-1]]; dn = np.r_[0, l[:-1] - l[1:]]
    pdm = np.where((up > dn) & (up > 0), up, 0.0); mdm = np.where((dn > up) & (dn > 0), dn, 0.0)
    a = 1 / n; w = pd.Series(tr).ewm(alpha=a, adjust=False).mean().values
    pdi = 100 * pd.Series(pdm).ewm(alpha=a, adjust=False).mean().values / w
    mdi = 100 * pd.Series(mdm).ewm(alpha=a, adjust=False).mean().values / w
    adx = pd.Series(100 * np.abs(pdi - mdi) / np.maximum(pdi + mdi, 1e-9)).ewm(alpha=a, adjust=False).mean().values
    chop = (100 * np.log10(pd.Series(tr).rolling(n).sum() / (pd.Series(h).rolling(n).max() - pd.Series(l).rolling(n).min())) / np.log10(n)).values
    return adx, pdi, mdi, chop

def swings(d, k=3):
    """Fractal swing points (confirmed: k closed bars each side). Returns lists of (index, price)."""
    h, l = d.high.values, d.low.values; hs, ls = [], []
    for i in range(k, len(d) - k):
        if h[i] == h[i - k:i + k + 1].max() and h[i] > h[i - k:i].max(): hs.append((i, h[i]))
        if l[i] == l[i - k:i + k + 1].min() and l[i] < l[i - k:i].min(): ls.append((i, l[i]))
    return hs, ls

def R(name, vote, weight, notes, core=False, **extra):
    return dict(name=name, vote=float(np.clip(vote, -1, 1)), weight=weight, notes=notes, core=core, **extra)

# ------------------------------------------------------------------ 1 structure
def agent_structure(d, tf, k=3):
    hs, ls = swings(d, k); c = d.close.values; A = atr(d)[0][-1]
    if len(hs) < 3 or len(ls) < 3: return R(f"Structure {tf}", 0, 2, ["not enough swings"], True, trend="?")
    h1, h2, h3 = hs[-3][1], hs[-2][1], hs[-1][1]; l1, l2, l3 = ls[-3][1], ls[-2][1], ls[-1][1]
    lab_h = "HH" if h3 > h2 else "LH"; lab_l = "HL" if l3 > l2 else "LL"
    prev_h = "HH" if h2 > h1 else "LH"; prev_l = "HL" if l2 > l1 else "LL"
    notes = [f"swings: highs {prev_h}->{lab_h} ({h2:.2f}->{h3:.2f}), lows {prev_l}->{lab_l} ({l2:.2f}->{l3:.2f})"]
    if lab_h == "HH" and lab_l == "HL": trend, v = "UPTREND", 1
    elif lab_h == "LH" and lab_l == "LL": trend, v = "DOWNTREND", -1
    else: trend, v = "MIXED", 0
    last = c[-1]
    # BOS / CHoCH against the last swings
    if trend == "DOWNTREND" and last > h3: notes.append(f"bullish CHoCH: close {last:.2f} above last lower high {h3:.2f}"); v = 0.5
    elif trend == "UPTREND" and last < l3: notes.append(f"bearish CHoCH: close {last:.2f} below last higher low {l3:.2f}"); v = -0.5
    elif trend == "UPTREND" and last > h3: notes.append(f"bullish BOS above {h3:.2f}")
    elif trend == "DOWNTREND" and last < l3: notes.append(f"bearish BOS below {l3:.2f}")
    elif trend == "MIXED":
        v = 0.4 if lab_l == "HL" and last > (h3 + l3) / 2 else (-0.4 if lab_h == "LH" and last < (h3 + l3) / 2 else 0)
        notes.append("mixed structure (" + ("leaning up" if v > 0 else "leaning down" if v < 0 else "no lean") + ")")
    notes.insert(0, trend)
    return R(f"Structure {tf}", v, 2, notes, True, trend=trend, swing_hi=h3, swing_lo=l3, hs=hs, ls=ls, atr=A)

# ------------------------------------------------------------------ 2 multi-timeframe
def agent_mtf(structs, trends):
    w = {"D1": 0.40, "H4": 0.35, "H1": 0.25}
    v = sum(w[t] * (0.5 * structs[t]["vote"] + 0.5 * trends[t]) for t in w)
    lab = " | ".join(f"{t}: {structs[t]['trend']}, EMA {'up' if trends[t] > 0 else 'down' if trends[t] < 0 else 'flat'}" for t in w)
    agree = all(np.sign(structs[t]["vote"]) == np.sign(v) and np.sign(trends[t]) == np.sign(v) for t in w) and v != 0
    return R("Multi-timeframe", v, 3, [lab, "ALL TIMEFRAMES ALIGNED" if agree else "timeframes NOT fully aligned"], True, aligned=agree)

# ------------------------------------------------------------------ 3 trend indicators
def supertrend(d, n=10, m=3.0):
    a, _ = atr(d, n); h, l, c = d.high.values, d.low.values, d.close.values
    hl2 = (h + l) / 2; up = hl2 - m * a; dn = hl2 + m * a; dirn = np.ones(len(c)); fu, fd = up.copy(), dn.copy()
    for i in range(1, len(c)):
        if np.isnan(a[i]): continue
        fu[i] = max(up[i], fu[i - 1]) if c[i - 1] > fu[i - 1] else up[i]
        fd[i] = min(dn[i], fd[i - 1]) if c[i - 1] < fd[i - 1] else dn[i]
        dirn[i] = 1 if c[i] > fd[i - 1] else (-1 if c[i] < fu[i - 1] else dirn[i - 1])
    return dirn, np.where(dirn > 0, fu, fd)

def agent_trend_ind(d, tf):
    c, h, l = d.close.values, d.high.values, d.low.values
    e20, e50, e200 = ema(c, 20), ema(c, 50), ema(c, 200)
    st, stl = supertrend(d)
    tenkan = (pd.Series(h).rolling(9).max() + pd.Series(l).rolling(9).min()).values / 2
    kijun = (pd.Series(h).rolling(26).max() + pd.Series(l).rolling(26).min()).values / 2
    spanA = np.r_[np.full(26, np.nan), ((tenkan + kijun) / 2)[:-26]]
    spanB = np.r_[np.full(26, np.nan), ((pd.Series(h).rolling(52).max() + pd.Series(l).rolling(52).min()).values / 2)[:-26]]
    macd = e12 = ema(c, 12) - ema(c, 26); sig = ema(macd, 9)
    x = c[-1]; votes, notes = [], []
    stack = 1 if e20[-1] > e50[-1] > e200[-1] else (-1 if e20[-1] < e50[-1] < e200[-1] else 0)
    votes.append(stack); notes.append(f"EMA stack 20/50/200: {'bullish' if stack > 0 else 'bearish' if stack < 0 else 'mixed'} ({e20[-1]:.2f}/{e50[-1]:.2f}/{e200[-1]:.2f})")
    pv = 1 if x > e50[-1] else -1; votes.append(pv); notes.append(f"price {'above' if pv > 0 else 'below'} EMA50")
    votes.append(st[-1]); notes.append(f"SuperTrend(10,3) {'UP' if st[-1] > 0 else 'DOWN'} line {stl[-1]:.2f}")
    top, bot = np.nanmax([spanA[-1], spanB[-1]]), np.nanmin([spanA[-1], spanB[-1]])
    ich = 1 if x > top else (-1 if x < bot else 0); votes.append(ich)
    notes.append(f"Ichimoku: price {'above' if ich > 0 else 'below' if ich < 0 else 'inside'} cloud ({bot:.2f}-{top:.2f}), TK {'bull' if tenkan[-1] > kijun[-1] else 'bear'}")
    votes.append(1 if tenkan[-1] > kijun[-1] else -1)
    mv = 1 if macd[-1] > sig[-1] and macd[-1] > 0 else (-1 if macd[-1] < sig[-1] and macd[-1] < 0 else 0.5 * np.sign(macd[-1] - sig[-1]))
    votes.append(mv); notes.append(f"MACD {macd[-1]:.2f} vs signal {sig[-1]:.2f}")
    v = float(np.mean(votes)); slope = np.sign(e50[-1] - e50[-6])
    return R(f"Trend indicators {tf}", v, 2, notes, True, ema_dir=int(np.sign(stack + slope + pv)) if abs(stack + slope + pv) >= 2 else 0)

# ------------------------------------------------------------------ 4 momentum
def agent_momentum(d, tf):
    c, h, l = d.close.values, d.high.values, d.low.values
    r = rsi(c); hh = pd.Series(h).rolling(14).max().values; ll = pd.Series(l).rolling(14).min().values
    k = pd.Series(100 * (c - ll) / np.maximum(hh - ll, 1e-9)).rolling(3).mean().values; dd = pd.Series(k).rolling(3).mean().values
    tp = (h + l + c) / 3; cci = ((tp - pd.Series(tp).rolling(20).mean()) / (0.015 * pd.Series(tp).rolling(20).apply(lambda x: np.mean(np.abs(x - x.mean())), raw=True))).values
    wpr = -100 * (hh - c) / np.maximum(hh - ll, 1e-9); roc = (c / np.r_[np.full(10, np.nan), c[:-10]] - 1) * 100
    macd = ema(c, 12) - ema(c, 26); hist = macd - ema(macd, 9)
    votes, notes = [], []
    rv = (r[-1] - 50) / 25; votes.append(np.clip(rv, -1, 1)); notes.append(f"RSI {r[-1]:.1f}" + (" OVERSOLD" if r[-1] < 30 else " OVERBOUGHT" if r[-1] > 70 else ""))
    sv = 1 if k[-1] > dd[-1] else -1; votes.append(sv * 0.5 + (0.5 if k[-1] < 20 and sv > 0 else -0.5 if k[-1] > 80 and sv < 0 else 0))
    notes.append(f"Stoch %K {k[-1]:.0f} / %D {dd[-1]:.0f} ({'cross up' if sv > 0 else 'cross down'})")
    votes.append(np.clip(cci[-1] / 150, -1, 1)); notes.append(f"CCI {cci[-1]:.0f}")
    votes.append(np.clip((wpr[-1] + 50) / 40, -1, 1)); notes.append(f"Williams %R {wpr[-1]:.0f}")
    votes.append(np.sign(roc[-1])); notes.append(f"ROC(10) {roc[-1]:+.2f}%")
    hv = np.sign(hist[-1] - hist[-2]); votes.append(hv * 0.7); notes.append(f"MACD histogram {'rising' if hv > 0 else 'falling'}")
    # RSI divergence on the last two swings
    hs, ls = swings(d, 3); div = 0
    if len(ls) >= 2 and ls[-1][1] < ls[-2][1] and r[ls[-1][0]] > r[ls[-2][0]] + 2: div = 1; notes.append("BULLISH RSI divergence (lower low, higher RSI)")
    if len(hs) >= 2 and hs[-1][1] > hs[-2][1] and r[hs[-1][0]] < r[hs[-2][0]] - 2: div = -1; notes.append("BEARISH RSI divergence (higher high, lower RSI)")
    if div: votes.append(div)
    return R(f"Momentum {tf}", float(np.mean(votes)), 1.5, notes, True, rsi=r[-1], div=div)

# ------------------------------------------------------------------ 5 regime
def agent_regime(d, tf):
    adx, pdi, mdi, chop = adx_di(d)
    if adx[-1] >= 25 and chop[-1] <= 50: reg = "TREND"
    elif adx[-1] <= 20 and chop[-1] >= 55: reg = "RANGE"
    else: reg = "NEUTRAL"
    v = (1 if pdi[-1] > mdi[-1] else -1) * (1 if reg == "TREND" else 0.3)
    return R(f"Regime {tf}", v, 1.5, [f"{reg}: ADX {adx[-1]:.1f} {'rising' if adx[-1] > adx[-3] else 'falling'}, +DI {pdi[-1]:.1f} / -DI {mdi[-1]:.1f}, CHOP {chop[-1]:.1f}"], True, regime=reg, adx=adx[-1])

# ------------------------------------------------------------------ 6 candle patterns
def candle_patterns(d):
    o, h, l, c = d.open.values, d.high.values, d.low.values, d.close.values
    A = atr(d)[0][-1]; found = []
    def body(i): return abs(c[i] - o[i])
    def rng(i): return max(h[i] - l[i], 1e-9)
    def up(i): return h[i] - max(o[i], c[i])
    def lo(i): return min(o[i], c[i]) - l[i]
    def bull(i): return c[i] > o[i]
    i = len(c) - 1
    if body(i) < 0.1 * rng(i): found.append(("Doji", 0))
    if lo(i) > 2 * body(i) and up(i) < 0.3 * rng(i) and rng(i) > 0.6 * A: found.append(("Hammer / bullish pin bar", 1))
    if up(i) > 2 * body(i) and lo(i) < 0.3 * rng(i) and rng(i) > 0.6 * A: found.append(("Shooting star / bearish pin bar", -1))
    if bull(i) and not bull(i - 1) and c[i] >= o[i - 1] and o[i] <= c[i - 1] and body(i) > body(i - 1): found.append(("Bullish engulfing", 1))
    if not bull(i) and bull(i - 1) and c[i] <= o[i - 1] and o[i] >= c[i - 1] and body(i) > body(i - 1): found.append(("Bearish engulfing", -1))
    if h[i] < h[i - 1] and l[i] > l[i - 1]: found.append(("Inside bar (compression)", 0))
    if h[i] > h[i - 1] and l[i] < l[i - 1]: found.append(("Outside bar", 1 if bull(i) else -1))
    if body(i) > 0.9 * rng(i) and rng(i) > A: found.append(("Bullish marubozu" if bull(i) else "Bearish marubozu", 1 if bull(i) else -1))
    if not bull(i - 2) and body(i - 1) < 0.3 * body(i - 2) and bull(i) and c[i] > (o[i - 2] + c[i - 2]) / 2: found.append(("Morning star", 1))
    if bull(i - 2) and body(i - 1) < 0.3 * body(i - 2) and not bull(i) and c[i] < (o[i - 2] + c[i - 2]) / 2: found.append(("Evening star", -1))
    if all(bull(j) and c[j] > c[j - 1] and body(j) > 0.5 * rng(j) for j in (i - 2, i - 1, i)): found.append(("Three white soldiers", 1))
    if all((not bull(j)) and c[j] < c[j - 1] and body(j) > 0.5 * rng(j) for j in (i - 2, i - 1, i)): found.append(("Three black crows", -1))
    if abs(l[i] - l[i - 1]) < 0.1 * A and not bull(i - 1) and bull(i): found.append(("Tweezer bottom", 1))
    if abs(h[i] - h[i - 1]) < 0.1 * A and bull(i - 1) and not bull(i): found.append(("Tweezer top", -1))
    if bull(i) and not bull(i - 1) and o[i] < c[i - 1] and c[i] > (o[i - 1] + c[i - 1]) / 2 and c[i] < o[i - 1]: found.append(("Piercing line", 1))
    if not bull(i) and bull(i - 1) and o[i] > c[i - 1] and c[i] < (o[i - 1] + c[i - 1]) / 2 and c[i] > o[i - 1]: found.append(("Dark cloud cover", -1))
    if body(i) < 0.5 * body(i - 1) and h[i] < max(o[i - 1], c[i - 1]) and l[i] > min(o[i - 1], c[i - 1]):
        found.append(("Bullish harami" if not bull(i - 1) else "Bearish harami", 1 if not bull(i - 1) else -1))
    return found

def agent_candles(frames, levels_by_tf):
    votes, notes = [], []
    for tf in ("D1", "H4", "H1"):
        d = frames[tf]; f = candle_patterns(d); A = atr(d)[0][-1]; x = d.close.values[-1]
        near = any(abs(x - lv) < 0.7 * A for lv in levels_by_tf.get(tf, []))
        for name, s in f:
            w = (1.5 if near else 0.7) * {"D1": 1.2, "H4": 1.0, "H1": 0.7}[tf]
            if s: votes.append(s * w)
            notes.append(f"{tf}: {name}" + (" AT KEY LEVEL" if near and s else ""))
    v = float(np.clip(np.sum(votes) / 3, -1, 1)) if votes else 0
    return R("Candle patterns", v, 1.0, notes or ["no significant candle pattern on the last closed candles"])

# ------------------------------------------------------------------ 7 chart patterns
def agent_chart(d, tf):
    hs, ls = swings(d, 3); c = d.close.values; A = atr(d)[0][-1]; x = c[-1]; notes, votes = [], []
    if len(hs) >= 3 and len(ls) >= 3:
        (ih1, a1), (ih2, a2), (ih3, a3) = hs[-3:]; (il1, b1), (il2, b2), (il3, b3) = ls[-3:]
        # double top / bottom
        if abs(a3 - a2) < 0.6 * A:
            neck = min(p for i, p in ls if ih2 < i < ih3) if any(ih2 < i < ih3 for i, _ in ls) else b3
            st = "CONFIRMED (below neckline)" if x < neck else "forming"
            notes.append(f"Double top {a2:.2f}/{a3:.2f}, neckline {neck:.2f} - {st}"); votes.append(-1 if x < neck else -0.4)
        if abs(b3 - b2) < 0.6 * A:
            neck = max(p for i, p in hs if il2 < i < il3) if any(il2 < i < il3 for i, _ in hs) else a3
            st = "CONFIRMED (above neckline)" if x > neck else "forming"
            notes.append(f"Double bottom {b2:.2f}/{b3:.2f}, neckline {neck:.2f} - {st}"); votes.append(1 if x > neck else 0.4)
        # head & shoulders
        if a2 > a1 + 0.5 * A and a2 > a3 + 0.5 * A and abs(a1 - a3) < 1.0 * A:
            neck = (b2 + b3) / 2; notes.append(f"Head & shoulders (head {a2:.2f}), neckline ~{neck:.2f}" + (" BROKEN" if x < neck else "")); votes.append(-1 if x < neck else -0.5)
        if b2 < b1 - 0.5 * A and b2 < b3 - 0.5 * A and abs(b1 - b3) < 1.0 * A:
            neck = (a2 + a3) / 2; notes.append(f"Inverse head & shoulders (head {b2:.2f}), neckline ~{neck:.2f}" + (" BROKEN" if x > neck else "")); votes.append(1 if x > neck else 0.5)
        # triangles / channels / wedges
        hi_slope = (a3 - a1) / max(ih3 - ih1, 1); lo_slope = (b3 - b1) / max(il3 - il1, 1); flat = 0.02 * A
        if abs(hi_slope) < flat and lo_slope > flat: notes.append(f"Ascending triangle (flat top ~{a3:.2f})"); votes.append(0.6 if x < a3 else 1)
        elif abs(lo_slope) < flat and hi_slope < -flat: notes.append(f"Descending triangle (flat base ~{b3:.2f})"); votes.append(-0.6 if x > b3 else -1)
        elif hi_slope < -flat and lo_slope > flat: notes.append(f"Symmetrical triangle {b3:.2f}-{a3:.2f} (wait for break)")
        elif hi_slope > flat and lo_slope > flat:
            if lo_slope > hi_slope * 1.3: notes.append("Rising wedge (bearish bias)"); votes.append(-0.5)
            else: notes.append("Rising channel"); votes.append(0.5)
        elif hi_slope < -flat and lo_slope < -flat:
            if hi_slope < lo_slope * 1.3: notes.append("Falling wedge (bullish bias)"); votes.append(0.5)
            else: notes.append("Falling channel"); votes.append(-0.5)
    # flag: strong impulse then shallow counter-drift
    n = len(c)
    for L in (8, 12):
        imp = c[n - L - 10] if n > L + 10 else c[0]
        move = c[n - 10] - imp
        if abs(move) > 4 * A:
            seg = c[n - 10:]; retr = (seg.max() - seg.min()) / abs(move)
            if retr < 0.5:
                bull = move > 0; notes.append(f"{'Bull' if bull else 'Bear'} flag (impulse {move:+.2f}, pullback {retr * 100:.0f}% of it)"); votes.append(0.7 if bull else -0.7); break
    # range box
    box = d.tail(30); w = box.high.max() - box.low.min()
    if w < 5 * A: notes.append(f"Range box {box.low.min():.2f}-{box.high.max():.2f} ({w / A:.1f} ATR)")
    return R(f"Chart patterns {tf}", float(np.clip(np.mean(votes), -1, 1)) if votes else 0, 1.5, notes or ["no clear chart pattern"])

# ------------------------------------------------------------------ 8 S/R + liquidity
def sr_levels(d, k=3, tol=0.5):
    hs, ls = swings(d, k); A = atr(d)[0][-1]; pts = sorted([p for _, p in hs] + [p for _, p in ls]); zones = []
    for p in pts:
        if zones and abs(p - zones[-1][0]) < tol * A: zones[-1] = ((zones[-1][0] * zones[-1][1] + p) / (zones[-1][1] + 1), zones[-1][1] + 1)
        else: zones.append((p, 1))
    return zones

def agent_sr(d, tf):
    zones = sr_levels(d); A = atr(d)[0][-1]; x = d.close.values[-1]; h, l, c = d.high.values, d.low.values, d.close.values
    sup = [z for z in zones if z[0] < x]; res = [z for z in zones if z[0] > x]
    s = max(sup, key=lambda z: z[0]) if sup else None; r = min(res, key=lambda z: z[0]) if res else None
    notes, v = [], 0
    if s: notes.append(f"support {s[0]:.2f} ({(x - s[0]) / A:.1f} ATR below, touched {s[1]}x)")
    if r: notes.append(f"resistance {r[0]:.2f} ({(r[0] - x) / A:.1f} ATR above, touched {r[1]}x)")
    if s and (x - s[0]) < 0.8 * A: v += 0.5; notes.append("price AT support")
    if r and (r[0] - x) < 0.8 * A: v -= 0.5; notes.append("price AT resistance")
    # liquidity sweep on last closed candle
    hs, ls = swings(d.iloc[:-1], 3)
    if ls and l[-1] < ls[-1][1] and c[-1] > ls[-1][1]: v += 0.7; notes.append(f"LIQUIDITY SWEEP below {ls[-1][1]:.2f} and close back above (bullish)")
    if hs and h[-1] > hs[-1][1] and c[-1] < hs[-1][1]: v -= 0.7; notes.append(f"LIQUIDITY SWEEP above {hs[-1][1]:.2f} and close back below (bearish)")
    rn = 10 ** max(0, int(np.log10(x)) - 1) * (5 if x > 10000 else 1)
    notes.append(f"nearest round number {round(x / rn) * rn:.0f}")
    return R(f"Support/Resistance {tf}", v, 1.5, notes, sup=s[0] if s else None, res=r[0] if r else None,
             levels=[z[0] for z in zones])

# ------------------------------------------------------------------ 9 Fibonacci
def agent_fib(d, tf, lookback=120):
    seg = d.tail(lookback); hi_i = seg.high.idxmax(); lo_i = seg.low.idxmin(); hi, lo = seg.high.max(), seg.low.min()
    x = d.close.values[-1]; A = atr(d)[0][-1]; up_leg = lo_i < hi_i; rngp = hi - lo
    lv = {f: (hi - f * rngp if up_leg else lo + f * rngp) for f in (0.236, 0.382, 0.5, 0.618, 0.786)}
    ext = {f: (lo + f * rngp if up_leg else hi - f * rngp) for f in (1.272, 1.618)}
    near = [f for f, p in lv.items() if abs(x - p) < 0.6 * A]
    retr = (hi - x) / rngp if up_leg else (x - lo) / rngp
    notes = [f"last major leg {'UP' if up_leg else 'DOWN'} {lo:.2f} -> {hi:.2f}" if up_leg else f"last major leg DOWN {hi:.2f} -> {lo:.2f}",
             f"price has retraced {retr * 100:.0f}% of it",
             "levels " + ", ".join(f"{int(f * 1000) / 10}%={p:.2f}" for f, p in lv.items()),
             "extension targets " + ", ".join(f"{f}={p:.2f}" for f, p in ext.items())]
    v = 0
    if near:
        notes.append(f"price AT fib {', '.join(str(int(f * 1000) / 10) + '%' for f in near)} (golden zone)" if any(f in (0.5, 0.618) for f in near) else f"price at fib {near}")
        v = (0.6 if up_leg else -0.6) if any(f in (0.382, 0.5, 0.618) for f in near) else 0.2 * (1 if up_leg else -1)
    if retr > 0.786: notes.append("retrace beyond 78.6% - the leg is failing"); v = -0.4 if up_leg else 0.4
    return R(f"Fibonacci {tf}", v, 1.0, notes, levels=list(lv.values()), ext=ext, up_leg=up_leg)

# ------------------------------------------------------------------ 10 pivots
def agent_pivots(d1):
    p = d1.iloc[-2]; P = (p.high + p.low + p.close) / 3
    lv = dict(P=P, R1=2 * P - p.low, S1=2 * P - p.high, R2=P + (p.high - p.low), S2=P - (p.high - p.low))
    w = d1.tail(8).iloc[:-1].tail(5); WP = (w.high.max() + w.low.min() + w.close.values[-1]) / 3
    x = d1.close.values[-1]; v = 0.4 if x > P else -0.4; v += 0.3 if x > WP else -0.3
    return R("Pivot points", v, 0.8, ["daily " + ", ".join(f"{k} {val:.2f}" for k, val in lv.items()), f"weekly pivot {WP:.2f}",
             f"price {'above' if x > P else 'below'} daily P, {'above' if x > WP else 'below'} weekly P"], levels=list(lv.values()) + [WP])

# ------------------------------------------------------------------ 11 volatility
def agent_vol(d, tf):
    a, _ = atr(d); c = d.close.values; s = pd.Series(c); m = s.rolling(20).mean(); sd = s.rolling(20).std(ddof=0)
    bw = (4 * sd / m).values; pct = (pd.Series(a).rank(pct=True).values[-1]) * 100
    sq = bw[-1] <= np.nanpercentile(bw[-120:], 15)
    notes = [f"ATR {a[-1]:.2f} = {pct:.0f}th percentile of history", f"Bollinger width {bw[-1] * 100:.2f}%" + (" - SQUEEZE (breakout coming)" if sq else "")]
    risk = 0.5 if pct > 90 else 1.0
    if pct > 90: notes.append("EXTREME volatility - half size")
    return R(f"Volatility {tf}", 0, 0, notes, risk=risk, squeeze=sq)

# ------------------------------------------------------------------ 12 extension
def agent_extension(d, tf):
    c = d.close.values; e50 = ema(c, 50); A = atr(d)[0][-1]; z = (c[-1] - e50[-1]) / A
    s = pd.Series(c); m = s.rolling(20).mean().values; sd = s.rolling(20).std(ddof=0).values; bpos = (c[-1] - m[-1]) / (2 * sd[-1])
    notes = [f"{z:+.1f} ATR from EMA50, Bollinger position {bpos:+.2f} (+1 = upper band)"]
    v = 0
    if z > 3: v = -0.6; notes.append("OVER-EXTENDED UP - do not chase buys")
    if z < -3: v = 0.6; notes.append("OVER-EXTENDED DOWN - do not chase sells")
    return R(f"Extension {tf}", v, 1.0, notes, z=z)

# ------------------------------------------------------------------ 13 entry timing (M15)
def agent_timing(m15, side):
    c = m15.close.values; e9, e21 = ema(c, 9), ema(c, 21); r = rsi(c); f = candle_patterns(m15)
    notes = [f"M15 EMA9 {'>' if e9[-1] > e21[-1] else '<'} EMA21, RSI {r[-1]:.0f}"] + [f"M15: {n}" for n, _ in f]
    if side == 0: return R("Entry timing M15", 0, 1.0, notes)
    ok = (e9[-1] > e21[-1] and r[-1] > 50) if side > 0 else (e9[-1] < e21[-1] and r[-1] < 50)
    pat = any(s == side for _, s in f)
    notes.append("M15 trigger READY" if ok else "M15 trigger NOT ready - wait")
    return R("Entry timing M15", side * (1 if ok else -0.3) + (0.3 * side if pat else 0), 1.0, notes, ready=ok)

# ------------------------------------------------------------------ 14 session
def agent_session(last_time, market):
    h = last_time.hour; wd = last_time.weekday()
    if market == "GOLD" and (wd == 5 or (wd == 6 and h < 22) or (wd == 4 and h >= 21)):
        return R("Session", 0, 0, ["MARKET CLOSED (weekend) - analysis is for the Monday open; expect a gap"], closed=True)
    s = "Asia" if h < 7 else ("London" if h < 12 else ("London/NY overlap" if h < 16 else ("New York" if h < 21 else "late NY")))
    return R("Session", 0, 0, [f"{s} session (UTC {h:02d}:00)" + (" - weekend: thin crypto liquidity" if wd >= 5 else "")], closed=False)

# ------------------------------------------------------------------ 15 macro
def agent_macro(text, risk_flag=False):
    return R("Macro & events", 0, 0, [text] + (["HIGH EVENT RISK - half size / wait"] if risk_flag else []), risk=0.5 if risk_flag else 1.0)

# ------------------------------------------------------------------ 16+17 coordinator + risk
def analyse(h1, m15, market, macro_text="", event_risk=False, strict=True):
    H1 = prep(h1); M15 = prep(m15); H4 = resample(H1, "4h"); D1 = resample(H1, "1D")
    fr = {"D1": D1, "H4": H4, "H1": H1}
    ag = []
    st = {tf: agent_structure(fr[tf], tf, k=2 if tf == "D1" else 3) for tf in fr}
    ti = {tf: agent_trend_ind(fr[tf], tf) for tf in fr}
    ag += list(st.values()); ag.append(agent_mtf(st, {tf: ti[tf]["ema_dir"] for tf in fr})); ag += list(ti.values())
    mo = {tf: agent_momentum(fr[tf], tf) for tf in ("H4", "H1")}; ag += list(mo.values())
    rg = {tf: agent_regime(fr[tf], tf) for tf in ("D1", "H4", "H1")}; ag += list(rg.values())
    sr = {tf: agent_sr(fr[tf], tf) for tf in ("D1", "H4", "H1")}
    fb = agent_fib(H4, "H4"); pv = agent_pivots(D1)
    lv = {tf: sr[tf]["levels"] + fb["levels"] + pv["levels"] for tf in fr}
    ag.append(agent_candles(fr, lv)); ag += [agent_chart(fr[tf], tf) for tf in ("D1", "H4")]
    ag += list(sr.values()); ag += [fb, pv]
    vol = agent_vol(H4, "H4"); ex = agent_extension(H4, "H4"); ag += [vol, ex]
    se = agent_session(H1.datetime.iloc[-1], market); ma = agent_macro(macro_text or "no macro input", event_risk); ag += [se, ma]
    # -------- coordinator
    core = [a for a in ag if a["core"]]; sup = [a for a in ag if not a["core"] and a["weight"] > 0]
    cs = sum(a["vote"] * a["weight"] for a in core) / sum(a["weight"] for a in core)
    ss = sum(a["vote"] * a["weight"] for a in sup) / sum(a["weight"] for a in sup)
    score = 0.7 * cs + 0.3 * ss; side = int(np.sign(score)) if abs(score) >= 0.25 else 0
    agree_core = sum(1 for a in core if np.sign(a["vote"]) == side and abs(a["vote"]) >= 0.2) if side else 0
    against_core = [a["name"] for a in core if side and np.sign(a["vote"]) == -side and abs(a["vote"]) >= 0.2]
    mtf = next(a for a in ag if a["name"] == "Multi-timeframe")
    reasons = []
    if side == 0: reasons.append(f"total score {score:+.2f} too weak (need |score| >= 0.25)")
    if strict and side and not mtf["aligned"]: reasons.append("timeframes not all aligned")
    if strict and against_core: reasons.append("core agents against: " + ", ".join(against_core))
    if side and rg["H4"]["regime"] == "RANGE": reasons.append("H4 is RANGE - trend trade not allowed (use the range grid)")
    if side and ((side > 0 and ex["z"] > 3) or (side < 0 and ex["z"] < -3)): reasons.append("price over-extended in the trade direction")
    if se.get("closed"): reasons.append("market closed now")
    tm = agent_timing(M15, side); ag.append(tm)
    # -------- risk planner
    x = H1.close.values[-1]; A4 = atr(H4)[0][-1]; plan = None
    if side:
        swing = st["H4"]["swing_lo"] if side > 0 else st["H4"]["swing_hi"]
        sl = swing - side * 0.25 * A4
        if abs(x - sl) < 1.0 * A4: sl = x - side * 1.0 * A4
        if abs(x - sl) > 3.0 * A4: sl = x - side * 3.0 * A4; reasons_sl = "SL capped at 3 ATR"
        Rd = abs(x - sl)
        lvls = sorted(set(sr["H4"]["levels"] + sr["D1"]["levels"] + pv["levels"] + list(fb["ext"].values())))
        tgt = [p for p in lvls if side * (p - x) >= 1.5 * Rd]
        tp1 = (min(tgt) if side > 0 else max(tgt)) if tgt else x + side * 2 * Rd
        tgt2 = [p for p in lvls if side * (p - tp1) > 0.5 * Rd]
        tp2 = (min(tgt2) if side > 0 else max(tgt2)) if tgt2 else x + side * 3.5 * Rd
        block = [p for p in lvls if 0 < side * (p - x) < 1.0 * Rd]
        rr = abs(tp1 - x) / Rd
        if block: reasons.append(f"opposite level {block[0]:.2f} sits inside 1R - path not clear")
        if rr < 1.5: reasons.append(f"R:R {rr:.2f} below 1.5")
        size = min(vol["risk"], ma["risk"])
        plan = dict(side="BUY" if side > 0 else "SELL", entry=x, sl=sl, tp1=tp1, tp2=tp2, rr1=rr, rr2=abs(tp2 - x) / Rd, size=size,
                    trigger_ready=tm.get("ready", False))
        if not tm.get("ready", False): reasons.append("M15 entry trigger not ready - set alert / wait")
    conf = 0 if side == 0 else min(99, int(50 + 50 * abs(score) * (agree_core / max(len(core), 1)) * 1.6))
    verdict = "NO TRADE" if (side == 0 or reasons) else plan["side"]
    if side and reasons and not any(k in " ".join(reasons) for k in ("not all aligned", "core agents against", "RANGE", "over-extended", "closed")) \
            and all(("trigger" in r_) for r_ in reasons):
        verdict = f"{plan['side']} - WAIT FOR TRIGGER"
    return dict(market=market, price=x, time=str(H1.datetime.iloc[-1]), agents=ag, score=score, core=cs, support=ss, side=side,
                verdict=verdict, confidence=conf, reasons=reasons, plan=plan, agree=f"{agree_core}/{len(core)} core agents agree")

def report(res, dg=2):
    out = [f"=== {res['market']} @ {res['price']:.{dg}f}  ({res['time']} UTC data) ===",
           f"VERDICT: {res['verdict']} | score {res['score']:+.2f} (core {res['core']:+.2f}, support {res['support']:+.2f}) | {res['agree']} | confidence {res['confidence']}%"]
    for r_ in res["reasons"]: out.append(f"  - blocked: {r_}")
    if res["plan"]:
        p = res["plan"]
        out.append(f"PLAN if taken: {p['side']} {p['entry']:.{dg}f} | SL {p['sl']:.{dg}f} | TP1 {p['tp1']:.{dg}f} ({p['rr1']:.1f}R) | TP2 {p['tp2']:.{dg}f} ({p['rr2']:.1f}R) | size {p['size']}x")
    out.append("")
    for a in res["agents"]:
        tag = "CORE" if a["core"] else ("info" if a["weight"] == 0 else "supp")
        arrow = "BUY " if a["vote"] >= 0.2 else ("SELL" if a["vote"] <= -0.2 else " -- ")
        out.append(f"[{tag}] {arrow} {a['vote']:+.2f}  {a['name']}: " + " ; ".join(a["notes"]))
    return "\n".join(out)

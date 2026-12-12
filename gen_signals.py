#!/usr/bin/env python3
"""SRK Live AI Link - signal generator.
Usage: python3 gen_signals.py --xau <XAU/USD 1h file> --btc <BTC/USD 1h file> [--out signals.json]
Input files: Twelve Data time_series output (datetime;open;high;low;close, any order).
Rules = same regime as the EAs (ADX 14, Choppiness 14, EMA50 slope over 5 bars / ATR14, confirm 2 bars):
  H4 TREND               -> mode TREND (Trend Core), sides from H4 direction
  else H1 RANGE          -> mode RANGE (Range Core), both sides
  else                   -> mode PAUSE (neither bot opens new trades)
  risk 0.5x when H1 ATR is > 2x its 100-bar median (volatility spike), else 1.0x
"""
import argparse, json, sys, datetime as dt
import numpy as np, pandas as pd

def load(path):
    txt = open(path, encoding="utf-8").read()
    if txt.lstrip().startswith("["):              # tool-result JSON wrapper
        txt = "".join(x.get("text", "") for x in json.loads(txt))
    rows = [l.split(";") for l in txt.strip().splitlines() if l and l[0].isdigit()]
    df = pd.DataFrame(rows, columns=["datetime", "open", "high", "low", "close"][:len(rows[0])])
    df["datetime"] = pd.to_datetime(df.datetime)
    for c in ["open", "high", "low", "close"]: df[c] = df[c].astype(float)
    df = df.drop_duplicates("datetime").sort_values("datetime").reset_index(drop=True)
    return df[(df.high - df.low) > 0].reset_index(drop=True)

def resample(df, rule):
    d = df.set_index("datetime").resample(rule, label="left", closed="left").agg(
        {"open": "first", "high": "max", "low": "min", "close": "last"}).dropna().reset_index()
    return d[(d.high - d.low) > 0].reset_index(drop=True)

def regime(df, confirm=2, tA=25, rA=20, tC=45, rC=55, tS=0.30, rS=0.20):
    h, l, c = df.high.values, df.low.values, df.close.values
    tr = np.r_[h[0] - l[0], np.maximum(h[1:], c[:-1]) - np.minimum(l[1:], c[:-1])]
    up = np.r_[0, h[1:] - h[:-1]]; dn = np.r_[0, l[:-1] - l[1:]]
    pdm = np.where((up > dn) & (up > 0), up, 0.0); mdm = np.where((dn > up) & (dn > 0), dn, 0.0)
    a = 1 / 14
    atrw = pd.Series(tr).ewm(alpha=a, adjust=False).mean().values
    pdi = 100 * pd.Series(pdm).ewm(alpha=a, adjust=False).mean().values / atrw
    mdi = 100 * pd.Series(mdm).ewm(alpha=a, adjust=False).mean().values / atrw
    adx = pd.Series(100 * np.abs(pdi - mdi) / np.maximum(pdi + mdi, 1e-9)).ewm(alpha=a, adjust=False).mean().values
    atr = pd.Series(tr).rolling(14).mean().values
    ema = pd.Series(c).ewm(span=50, adjust=False).mean().values
    chop = (100 * np.log10(pd.Series(tr).rolling(14).sum() / (pd.Series(h).rolling(14).max() - pd.Series(l).rolling(14).min())) / np.log10(14)).values
    slope = (ema - np.r_[np.full(5, np.nan), ema[:-5]]) / atr
    raw = np.zeros(len(c), int)
    raw[(adx >= tA) & ((chop <= tC) | (np.abs(slope) >= tS))] = 1
    raw[(adx <= rA) & ((chop >= rC) | (np.abs(slope) <= rS))] = 2
    raw[np.isnan(chop) | np.isnan(slope)] = 0
    i = len(c) - 2                                 # last CLOSED bar (last row may still be forming)
    reg = raw[i] if all(raw[i - k] == raw[i] for k in range(confirm)) else 0
    d = 1 if (pdi[i] > mdi[i] and slope[i] > 0) else (-1 if (mdi[i] > pdi[i] and slope[i] < 0) else 0)
    return dict(reg=int(reg), dir=d, adx=float(adx[i]), chop=float(chop[i]), slope=float(slope[i]), atr=float(atr[i]),
                atr_med=float(np.nanmedian(atr[max(0, i - 100):i + 1])), bar=str(df.datetime.iloc[i]))

NAMES = {0: "NEUTRAL", 1: "TREND", 2: "RANGE"}

def decide(h1):
    h4 = resample(h1, "4h")
    r1, r4 = regime(h1), regime(h4)
    risk = 0.5 if r1["atr_med"] > 0 and r1["atr"] > 2 * r1["atr_med"] else 1.0
    if r4["reg"] == 1:
        mode = "TREND"; buy = int(r4["dir"] >= 0); sell = int(r4["dir"] <= 0)
    elif r1["reg"] == 2:
        mode = "RANGE"; buy = sell = 1
    else:
        mode = "PAUSE"; buy = sell = 0
    note = (f"H4 {NAMES[r4['reg']]} ADX {r4['adx']:.0f} CHOP {r4['chop']:.0f} dir {r4['dir']:+d} | "
            f"H1 {NAMES[r1['reg']]} ADX {r1['adx']:.0f} CHOP {r1['chop']:.0f}" + (" | vol spike" if risk < 1 else ""))
    return dict(mode=mode, buy=buy, sell=sell, risk=risk, note=note, h1_bar=r1["bar"], h4_bar=r4["bar"])

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--xau"); ap.add_argument("--btc"); ap.add_argument("--out", default="signals.json")
    a = ap.parse_args()
    out = {"updated_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "source": "Twelve Data H1 (H4 resampled)"}
    for key, path in (("XAUUSD", a.xau), ("BTCUSD", a.btc)):
        if not path: continue
        try: out[key] = decide(load(path))
        except Exception as e: print(f"{key}: FAILED {e}", file=sys.stderr)
    if not any(k in out for k in ("XAUUSD", "BTCUSD")): sys.exit("no symbol produced - signals.json NOT written")
    json.dump(out, open(a.out, "w"), indent=1)
    print(json.dumps(out, indent=1))

if __name__ == "__main__":
    main()

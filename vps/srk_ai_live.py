#!/usr/bin/env python3
"""
SRK Live AI - per-minute market regime for SRK Trend Core / Range Core EAs.
Runs on the Windows VPS next to MT5. Reads candles straight from MT5 (no API limits),
writes  <MT5 Common>\\Files\\srk_signals.json  every minute. The EAs read it locally.

Setup (once):  pip install MetaTrader5 pandas numpy
Run:           python srk_ai_live.py
Options:       --gold XAUUSDc  --btc BTCUSDm   (symbol names as in your Market Watch; auto-detected if omitted)
               --every 60      (seconds between updates)
               --terminal "C:\\Program Files\\MetaTrader 5\\terminal64.exe"  (only if several MT5 are installed)

Rules (same as the EAs):
  H4 TREND  -> mode TREND (Trend Core), sides from H4 direction
  H1 RANGE  -> mode RANGE (Range Core)
  otherwise -> mode PAUSE (no new trades)
  risk 0.5x when H1 ATR > 2x its 100-bar median (volatility spike)
"""
import argparse, json, os, sys, time, datetime as dt
import numpy as np, pandas as pd

try:
    import MetaTrader5 as mt5
except ImportError:
    sys.exit("MetaTrader5 package missing. Run:  pip install MetaTrader5 pandas numpy")

NAMES = {0: "NEUTRAL", 1: "TREND", 2: "RANGE"}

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
    chop = (100 * np.log10(pd.Series(tr).rolling(14).sum() /
            (pd.Series(h).rolling(14).max() - pd.Series(l).rolling(14).min())) / np.log10(14)).values
    slope = (ema - np.r_[np.full(5, np.nan), ema[:-5]]) / atr
    raw = np.zeros(len(c), int)
    raw[(adx >= tA) & ((chop <= tC) | (np.abs(slope) >= tS))] = 1
    raw[(adx <= rA) & ((chop >= rC) | (np.abs(slope) <= rS))] = 2
    raw[np.isnan(chop) | np.isnan(slope)] = 0
    i = len(c) - 1                                   # rates passed in are CLOSED bars only
    reg = raw[i] if all(raw[i - k] == raw[i] for k in range(confirm)) else 0
    d = 1 if (pdi[i] > mdi[i] and slope[i] > 0) else (-1 if (mdi[i] > pdi[i] and slope[i] < 0) else 0)
    return dict(reg=int(reg), dir=d, adx=float(adx[i]), chop=float(chop[i]), slope=float(slope[i]),
                atr=float(atr[i]), atr_med=float(np.nanmedian(atr[max(0, i - 100):i + 1])))

def closed_rates(sym, tf, n=600):
    r = mt5.copy_rates_from_pos(sym, tf, 1, n)       # start at 1 = skip the forming candle
    if r is None or len(r) < 300:
        raise RuntimeError(f"{sym}: not enough history ({mt5.last_error()})")
    df = pd.DataFrame(r)
    return df[(df.high - df.low) > 0].reset_index(drop=True)

def decide(sym):
    r1 = regime(closed_rates(sym, mt5.TIMEFRAME_H1))
    r4 = regime(closed_rates(sym, mt5.TIMEFRAME_H4))
    risk = 0.5 if r1["atr_med"] > 0 and r1["atr"] > 2 * r1["atr_med"] else 1.0
    if r4["reg"] == 1:
        mode, buy, sell = "TREND", int(r4["dir"] >= 0), int(r4["dir"] <= 0)
    elif r1["reg"] == 2:
        mode, buy, sell = "RANGE", 1, 1
    else:
        mode, buy, sell = "PAUSE", 0, 0
    note = (f"H4 {NAMES[r4['reg']]} ADX {r4['adx']:.0f} CHOP {r4['chop']:.0f} dir {r4['dir']:+d} | "
            f"H1 {NAMES[r1['reg']]} ADX {r1['adx']:.0f} CHOP {r1['chop']:.0f}" + (" | vol spike" if risk < 1 else ""))
    return dict(mode=mode, buy=buy, sell=sell, risk=risk, note=note, symbol=sym)

def find_symbol(prefix):
    syms = [s for s in (mt5.symbols_get() or []) if s.name.upper().startswith(prefix)]
    vis = [s.name for s in syms if s.visible]        # prefer Market Watch symbols
    if vis: return vis[0]
    return syms[0].name if syms else None

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gold"); ap.add_argument("--btc")
    ap.add_argument("--every", type=int, default=60)
    ap.add_argument("--terminal")
    ap.add_argument("--out", default="srk_signals.json")
    a = ap.parse_args()

    ok = mt5.initialize(path=a.terminal) if a.terminal else mt5.initialize()
    if not ok:
        sys.exit(f"Could not connect to MT5 ({mt5.last_error()}). Open MT5 and log in first.")
    gold = a.gold or find_symbol("XAUUSD"); btc = a.btc or find_symbol("BTCUSD")
    folder = os.path.join(mt5.terminal_info().commondata_path, "Files")
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, a.out)
    print(f"SRK Live AI started | gold={gold} btc={btc} | every {a.every}s\nwriting {path}")

    while True:
        try:
            if not mt5.terminal_info():
                mt5.shutdown(); mt5.initialize(path=a.terminal) if a.terminal else mt5.initialize()
            out = {"updated_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                   "source": "VPS MT5 live (per minute)"}
            for key, sym in (("XAUUSD", gold), ("BTCUSD", btc)):
                if not sym: continue
                try:
                    mt5.symbol_select(sym, True)
                    out[key] = decide(sym)
                except Exception as e:
                    print(f"{key}: {e}")
            if "XAUUSD" in out or "BTCUSD" in out:
                tmp = path + ".tmp"
                with open(tmp, "w", encoding="ascii") as f:
                    json.dump(out, f, indent=1)
                os.replace(tmp, path)                 # atomic: EA never reads a half file
                line = " | ".join(f"{k} {out[k]['mode']}" + (f" r{out[k]['risk']}" if out[k]['risk'] != 1 else "")
                                  for k in ("XAUUSD", "BTCUSD") if k in out)
                print(f"{dt.datetime.now():%H:%M:%S}  {line}")
        except Exception as e:
            print(f"{dt.datetime.now():%H:%M:%S}  error: {e}")
        time.sleep(max(10, a.every))

if __name__ == "__main__":
    main()

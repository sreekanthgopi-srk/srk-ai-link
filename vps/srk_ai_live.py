#!/usr/bin/env python3
"""
SRK Live AI - VPS brain. Every minute: reads candles straight from MT5, analyses the market
(srk_brain.py) and writes into <MT5 Common>\\Files :
  srk_orders.csv    -> trade orders for SRK_AI_Executor_EA (entry / SL / TP / trail / close)
  srk_signals.json  -> mode TREND / RANGE / PAUSE for SRK Trend Core / Range Core EAs

Setup (once):  pip install MetaTrader5 pandas numpy
Run:           python srk_ai_live.py          (or double-click start_srk_ai.bat)
Options:       --gold XAUUSDm --btc BTCUSDm   (Market Watch names; auto-detected if omitted)
               --every 60                     (seconds between updates)
               --terminal "C:\\...\\terminal64.exe"   (only if several MT5 are installed)
Keep srk_brain.py in the same folder.
"""
import argparse, json, os, sys, time, datetime as dt
import pandas as pd

try:
    import MetaTrader5 as mt5
except ImportError:
    sys.exit("MetaTrader5 package missing. Run:  pip install MetaTrader5 pandas numpy")
import srk_brain as brain

def closed_rates(sym, tf, n):
    r = mt5.copy_rates_from_pos(sym, tf, 1, n)            # start at 1 = closed candles only
    if r is None or len(r) < 120:
        raise RuntimeError(f"{sym}: not enough history ({mt5.last_error()})")
    df = pd.DataFrame(r)
    return df[(df.high - df.low) > 0].reset_index(drop=True)

def find_symbol(prefix):
    syms = [s for s in (mt5.symbols_get() or []) if s.name.upper().startswith(prefix)]
    vis = [s.name for s in syms if s.visible]
    if vis: return vis[0]
    return syms[0].name if syms else None

def clean(t):
    return str(t).replace(",", ";").replace("\n", " ")

def write_atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="ascii", errors="replace") as f:
        f.write(text)
    os.replace(tmp, path)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gold"); ap.add_argument("--btc")
    ap.add_argument("--every", type=int, default=60)
    ap.add_argument("--terminal")
    a = ap.parse_args()
    ok = mt5.initialize(path=a.terminal) if a.terminal else mt5.initialize()
    if not ok:
        sys.exit(f"Could not connect to MT5 ({mt5.last_error()}). Open MT5 and log in first.")
    gold = a.gold or find_symbol("XAUUSD"); btc = a.btc or find_symbol("BTCUSD")
    folder = os.path.join(mt5.terminal_info().commondata_path, "Files")
    os.makedirs(folder, exist_ok=True)
    f_sig = os.path.join(folder, "srk_signals.json"); f_ord = os.path.join(folder, "srk_orders.csv")
    print(f"SRK Live AI brain started | gold={gold} btc={btc} | every {a.every}s\n{f_ord}\n{f_sig}")

    while True:
        try:
            if not mt5.terminal_info():
                mt5.shutdown(); mt5.initialize(path=a.terminal) if a.terminal else mt5.initialize()
            now_utc = dt.datetime.now(dt.timezone.utc)
            sig = {"updated_utc": now_utc.strftime("%Y-%m-%dT%H:%M:%SZ"), "source": "VPS brain (per minute)"}
            lines = [f"UPDATED,{int(now_utc.timestamp())}"]
            shown = []
            for key, sym in (("XAUUSD", gold), ("BTCUSD", btc)):
                if not sym: continue
                try:
                    mt5.symbol_select(sym, True)
                    info = mt5.symbol_info(sym); tick = mt5.symbol_info_tick(sym)
                    if info is None or tick is None: raise RuntimeError("no price")
                    dg = info.digits
                    h1 = closed_rates(sym, mt5.TIMEFRAME_H1, 600)
                    h4 = closed_rates(sym, mt5.TIMEFRAME_H4, 400)
                    m15 = closed_rates(sym, mt5.TIMEFRAME_M15, 300)
                    d = brain.analyse(h1, h4, m15, tick.bid, tick.ask)
                    sig[key] = dict(mode=d["mode"], buy=d["buy"], sell=d["sell"], risk=d["risk"], note=d["note"], symbol=sym)
                    lines.append(f"MODE,{sym},{d['mode']},{d['buy']},{d['sell']},{d['risk']},{clean(d['note'])} | {clean(d['why'])}")
                    for o in d["orders"]:
                        tf_sec = 4 * 3600 if o["strat"] == "T" else 15 * 60
                        valid = o["bar"] + 2 * tf_sec                       # server time: until the next candle closes
                        oid = f"{o['strat']}{o['side'][0]}{o['bar']}"
                        lines.append(",".join(["ORDER", sym, oid, o["strat"], o["side"], o["type"],
                                               f"{o['price']:.{dg}f}", f"{o['sl']:.{dg}f}", f"{o['tp1']:.{dg}f}",
                                               f"{o['tp2']:.{dg}f}", str(valid)]))
                    lines.append(f"TRAIL,{sym},T,BUY,{d['trail']['T_BUY']:.{dg}f}")
                    lines.append(f"TRAIL,{sym},T,SELL,{d['trail']['T_SELL']:.{dg}f}")
                    for c in d["close"]:
                        lines.append(f"CLOSE,{sym},{c}")
                    shown.append(f"{sym} {d['mode']}" + (f" +{len(d['orders'])} order" if d["orders"] else "") + f" ({d['why']})")
                except Exception as e:
                    print(f"{key}: {e}")
            write_atomic(f_ord, "\n".join(lines) + "\n")
            write_atomic(f_sig, json.dumps(sig, indent=1))
            print(f"{dt.datetime.now():%H:%M:%S}  " + " | ".join(shown))
        except Exception as e:
            print(f"{dt.datetime.now():%H:%M:%S}  error: {e}")
        time.sleep(max(10, a.every))

if __name__ == "__main__":
    main()

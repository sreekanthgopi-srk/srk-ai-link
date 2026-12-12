"""Market data feeds (MT5 live / CSV replay / synthetic) and brokers (paper / live MT5)."""
from __future__ import annotations
import collections
import datetime as dt
import math
import os
import time
from typing import Dict, List, Optional

import numpy as np

import config as C
from schemas import OrderKind, OrderPlan

try:
    import MetaTrader5 as mt5          # Windows only
except Exception:                      # pragma: no cover
    mt5 = None

TF_SEC = {"M1": 60, "M5": 300, "M15": 900}
RC_OK = (10008, 10009, 10010)          # PLACED, DONE, DONE_PARTIAL
RC_INVALID_FILL, RC_INVALID_EXPIRATION = 10030, 10022


def is_gold(symbol: str) -> bool:
    s = symbol.upper()
    return "XAU" in s or "GOLD" in s


# ======================================================================= FEEDS
class BaseFeed:
    symbol = "XAUUSD"
    digits = 2
    tick_size = 0.01
    pt = 0.01                 # 1 gold point = $0.01
    contract = C.CONTRACT_SIZE_FALLBACK
    vol_min, vol_step, vol_max = 0.01, 0.01, 100.0
    stops_level = 0.0         # price distance
    freeze_level = 0.0
    expiry_specified = True
    hedging = True
    server_offset = 0.0
    common_dir = C.RUNTIME_DIR
    is_replay = False

    def __init__(self):
        self.spreads = collections.deque(maxlen=5000)   # (time, spread price)
        self.last_tick_wall = time.time()

    def norm(self, price: float) -> float:
        return round(round(price / self.tick_size) * self.tick_size, self.digits)

    def norm_lot(self, lot: float) -> float:
        lot = max(self.vol_min, min(min(lot, C.MAX_LOT), self.vol_max))
        return round(math.floor(lot / self.vol_step + 1e-9) * self.vol_step, 2)

    def spread_avg_points(self, now: int, sec: int = C.SPREAD_AVG_SEC) -> float:
        xs = [s for t, s in self.spreads if t >= now - sec]
        return (sum(xs) / len(xs) / self.pt) if xs else 0.0


class MT5Feed(BaseFeed):
    def __init__(self):
        super().__init__()
        if mt5 is None:
            raise RuntimeError("MetaTrader5 package not available (pip install MetaTrader5, Windows only)")
        kw = {}
        if C.MT5_PATH:
            kw["path"] = C.MT5_PATH
        if C.MT5_LOGIN:
            kw.update(login=int(C.MT5_LOGIN), password=C.MT5_PASSWORD, server=C.MT5_SERVER)
        if not mt5.initialize(**kw):
            raise RuntimeError(f"MT5 initialize failed: {mt5.last_error()}")
        self.symbol = self._pick_symbol()
        si = mt5.symbol_info(self.symbol)
        self.digits = si.digits
        self.tick_size = si.trade_tick_size or si.point
        self.pt = 0.01 if is_gold(self.symbol) else si.point
        self.contract = si.trade_contract_size or C.CONTRACT_SIZE_FALLBACK
        self.vol_min, self.vol_step, self.vol_max = si.volume_min, si.volume_step, si.volume_max
        self.stops_level = si.trade_stops_level * si.point
        self.freeze_level = si.trade_freeze_level * si.point
        self.expiry_specified = bool(si.expiration_mode & 4)
        ai = mt5.account_info()
        self.hedging = ai.margin_mode == getattr(mt5, "ACCOUNT_MARGIN_MODE_RETAIL_HEDGING", 2)
        ti = mt5.terminal_info()
        self.common_dir = os.path.join(ti.commondata_path, "Files")
        self.server_offset = self._detect_offset()
        if not is_gold(self.symbol):
            print(f"[feed] WARNING {self.symbol} is not gold - point rules are built for XAUUSD")

    def _pick_symbol(self) -> str:
        names = [C.SYMBOL] if C.SYMBOL != "AUTO" else C.SYMBOL_CANDIDATES
        for n in names:
            si = mt5.symbol_info(n)
            if si is not None and mt5.symbol_select(n, True):
                return n
        for s in mt5.symbols_get("*XAU*") or []:
            if mt5.symbol_select(s.name, True):
                return s.name
        raise RuntimeError("No gold symbol found - set SYMBOL in config.py")

    def _detect_offset(self) -> float:
        if C.SERVER_GMT_OFFSET != "AUTO":
            return float(C.SERVER_GMT_OFFSET)
        t = mt5.symbol_info_tick(self.symbol)
        if t is None:
            return 0.0
        diff = (t.time - time.time()) / 3600.0
        if abs(diff - round(diff)) < 0.1 and time.time() - (t.time - round(diff) * 3600) < 600:
            return float(round(diff))
        print("[feed] market closed - server GMT offset not detectable, using 0 (set SERVER_GMT_OFFSET)")
        return 0.0

    def tick(self):
        t = mt5.symbol_info_tick(self.symbol)
        if t is None:
            return None
        if not self.spreads or self.spreads[-1][0] != t.time:
            self.spreads.append((t.time, t.ask - t.bid))
            self.last_tick_wall = time.time()
        return t.bid, t.ask, int(t.time)

    def now(self) -> int:
        t = mt5.symbol_info_tick(self.symbol)
        return int(t.time) if t else int(time.time() + self.server_offset * 3600)

    def rates(self, tf: str, n: int):
        tfc = {"M1": mt5.TIMEFRAME_M1, "M5": mt5.TIMEFRAME_M5, "M15": mt5.TIMEFRAME_M15}[tf]
        r = mt5.copy_rates_from_pos(self.symbol, tfc, 1, n)
        if r is None or len(r) == 0:
            return None
        return {k: np.asarray(r[k], dtype=float) for k in ("time", "open", "high", "low", "close")}

    def spread_avg_points(self, now: int, sec: int = C.SPREAD_AVG_SEC) -> float:
        ticks = mt5.copy_ticks_from(self.symbol, int(now - sec), 5000, mt5.COPY_TICKS_INFO)
        if ticks is None or len(ticks) == 0:
            return super().spread_avg_points(now, sec)
        return float(np.mean(ticks["ask"] - ticks["bid"]) / self.pt)


def _load_m1_csv(path: str):
    import pandas as pd
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        head = f.readline()
    sep = "\t" if "\t" in head else (";" if ";" in head else ",")
    df = pd.read_csv(path, sep=sep, dtype=str)
    cols = {c.strip("<>").lower(): c for c in df.columns}
    for k in ("open", "high", "low", "close"):
        df[cols[k]] = pd.to_numeric(df[cols[k]], errors="coerce")
    df = df.dropna(subset=[cols["open"], cols["high"], cols["low"], cols["close"]])   # skips repeated header lines
    if "date" in cols and "time" in cols:
        ts = pd.to_datetime(df[cols["date"]].astype(str).str.replace(".", "-", regex=False) + " " + df[cols["time"]].astype(str), format="mixed")
    else:
        key = next(k for k in cols if k in ("datetime", "time", "date", "timestamp"))
        ts = pd.to_datetime(df[cols[key]].astype(str).str.replace(".", "-", regex=False), format="mixed")
    out = pd.DataFrame({
        "time": ((ts - pd.Timestamp("1970-01-01")).dt.total_seconds().astype("int64") + int(C.REPLAY_CSV_TZ_OFFSET_HOURS * 3600)).to_numpy(),
        "open": df[cols["open"]].astype(float), "high": df[cols["high"]].astype(float),
        "low": df[cols["low"]].astype(float), "close": df[cols["close"]].astype(float),
    })
    if "spread" in cols:
        sample = str(df[cols["close"]].iloc[0])
        dec = len(sample.split(".")[1]) if "." in sample else 2
        out["spread"] = pd.to_numeric(df[cols["spread"]], errors="coerce").fillna(C.REPLAY_SPREAD_POINTS).to_numpy() * (10 ** -min(max(dec, 2), 3))
    return out.sort_values("time").drop_duplicates("time").reset_index(drop=True)


def synthetic_m1(days: int, seed: int = 7):
    """Regime-switching gold-like M1 series for smoke tests (not market data)."""
    import pandas as pd
    rng = np.random.default_rng(seed)
    start = dt.datetime(2026, 12, 7, 0, 0, tzinfo=dt.timezone.utc)
    rows, px = [], 2650.0
    t = int(start.timestamp())
    drift = 0.0
    for _ in range(days * 1440):
        d = dt.datetime.fromtimestamp(t, dt.timezone.utc)
        if d.weekday() < 5:
            h = d.hour
            vol = 0.18 if h < 7 else (0.45 if h < 12 else (0.7 if h < 17 else 0.3))
            if rng.random() < 0.01:
                drift = rng.choice([-1, 0, 0, 1]) * vol * 0.25
            o = px
            path = o + np.cumsum(rng.normal(drift, vol, 4))
            c = path[-1]
            rows.append((t, o, max(o, path.max()), min(o, path.min()), c))
            px = c
        t += 60
    df = pd.DataFrame(rows, columns=["time", "open", "high", "low", "close"])
    return df


class ReplayFeed(BaseFeed):
    is_replay = True

    def __init__(self, df):
        super().__init__()
        import pandas as pd
        self.symbol = "XAUUSD(replay)"
        self.df = df
        self.m1 = {k: df[k].to_numpy(dtype=float) for k in ("time", "open", "high", "low", "close")}
        self.spread_col = df["spread"].to_numpy(dtype=float) if "spread" in df else None
        idx = pd.Timestamp("1970-01-01") + pd.to_timedelta(df["time"].astype("int64"), unit="s")
        self.agg = {}
        for tf, rule in (("M5", "5min"), ("M15", "15min")):
            g = df.set_index(idx).resample(rule, label="left", closed="left").agg(
                {"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
            arr = {k: g[k].to_numpy(dtype=float) for k in ("open", "high", "low", "close")}
            arr["time"] = ((g.index - pd.Timestamp("1970-01-01")).total_seconds()).to_numpy(dtype=float)
            self.agg[tf] = arr
        self.i = -1
        self.t = int(self.m1["time"][0])
        self.cur = (0.0, 0.0, self.t)
        os.makedirs(self.common_dir, exist_ok=True)

    def ticks_of_next_bar(self):
        """Advance one M1 bar; returns its 4 synthetic ticks (bid, ask, time)."""
        self.i += 1
        if self.i >= len(self.m1["time"]):
            return None
        i = self.i
        t0 = int(self.m1["time"][i])
        o, h, l, c = (self.m1[k][i] for k in ("open", "high", "low", "close"))
        sp = self.spread_col[i] if self.spread_col is not None else C.REPLAY_SPREAD_POINTS * self.pt
        path = (o, l, h, c) if c >= o else (o, h, l, c)
        return [(p, p + sp, t0 + s) for p, s in zip(path, (0, 15, 30, 59))]

    def set_tick(self, bid, ask, t):
        self.cur = (bid, ask, t)
        self.t = t
        self.spreads.append((t, ask - bid))
        self.last_tick_wall = time.time()

    def tick(self):
        return self.cur

    def now(self) -> int:
        return self.t

    def rates(self, tf: str, n: int):
        if tf == "M1":
            done_now = self.i >= 0 and self.t >= self.m1["time"][self.i] + 59
            end = self.i + (1 if done_now else 0)   # bar i counts as closed after its last tick
            if end < 1:
                return None
            return {k: v[max(0, end - n):end] for k, v in self.m1.items()}
        a = self.agg[tf]
        done = np.searchsorted(a["time"], self.t - TF_SEC[tf], side="right")
        if done < 1:
            return None
        return {k: v[max(0, done - n):done] for k, v in a.items()}


# ======================================================================= BROKERS
def _plan_side(kind: OrderKind) -> str:
    return "BUY" if kind in (OrderKind.BUY_STOP, OrderKind.BUY_LIMIT) else "SELL"


class PaperBroker:
    """Simulated hedging account. Fills pending orders on Bid/Ask, SL at market, TP at price."""
    def __init__(self, feed: BaseFeed, balance: float = 1000.0):
        self.feed = feed
        self.balance = balance
        self.next_ticket = 1000
        self.orders: Dict[int, dict] = {}
        self.pos: Dict[int, dict] = {}
        self.closed: List[dict] = []
        self.deals: List[tuple] = []      # (time, profit)
        self.bid = self.ask = 0.0
        self.t = 0

    # ---- market
    def on_tick(self, bid, ask, t):
        self.bid, self.ask, self.t = bid, ask, t
        for tk, o in list(self.orders.items()):
            if o["expiration"] and t >= o["expiration"]:
                del self.orders[tk]
                continue
            k = o["kind"]
            fill = None
            if k == OrderKind.BUY_STOP and ask >= o["price"]:
                fill = ask
            elif k == OrderKind.BUY_LIMIT and ask <= o["price"]:
                fill = ask
            elif k == OrderKind.SELL_STOP and bid <= o["price"]:
                fill = bid
            elif k == OrderKind.SELL_LIMIT and bid >= o["price"]:
                fill = bid
            if fill is not None:
                del self.orders[tk]
                self.pos[tk] = dict(ticket=tk, type=_plan_side(k), price_open=fill, sl=o["sl"], tp=o["tp"],
                                    volume=o["volume"], comment=o["comment"], time=t, requested=o["price"])
        for tk, p in list(self.pos.items()):
            if p["type"] == "BUY":
                if p["sl"] and bid <= p["sl"]:
                    self._close(tk, bid, "SL")
                elif p["tp"] and bid >= p["tp"]:
                    self._close(tk, p["tp"], "TP")
            else:
                if p["sl"] and ask >= p["sl"]:
                    self._close(tk, ask, "SL")
                elif p["tp"] and ask <= p["tp"]:
                    self._close(tk, p["tp"], "TP")

    def _pnl(self, p, px):
        d = (px - p["price_open"]) if p["type"] == "BUY" else (p["price_open"] - px)
        return d * p["volume"] * self.feed.contract

    def _close(self, tk, px, reason):
        p = self.pos.pop(tk)
        pr = self._pnl(p, px)
        self.balance += pr
        self.deals.append((self.t, pr))
        self.closed.append(dict(p, price_close=px, close_time=self.t, profit=pr, reason=reason))

    # ---- interface
    def positions(self):
        out = []
        for p in self.pos.values():
            px = self.bid if p["type"] == "BUY" else self.ask
            out.append(dict(p, profit=self._pnl(p, px)))
        return out

    def orders_list(self):
        return [dict(o, ticket=t) for t, o in self.orders.items()]

    def place(self, plan: OrderPlan) -> Optional[int]:
        tk = self.next_ticket
        self.next_ticket += 1
        self.orders[tk] = dict(kind=plan.kind, price=plan.entry_price, sl=plan.sl_price, tp=plan.tp_price,
                               volume=plan.lot_size, comment=plan.comment, time_setup=self.t,
                               expiration=plan.expiry_timestamp)
        return tk

    def modify(self, tk, sl, tp) -> bool:
        if tk in self.pos:
            self.pos[tk]["sl"], self.pos[tk]["tp"] = sl, tp
            return True
        return False

    def close(self, tk, reason="EXPERT") -> bool:
        if tk not in self.pos:
            return False
        p = self.pos[tk]
        self._close(tk, self.bid if p["type"] == "BUY" else self.ask, reason)
        return True

    def delete(self, tk) -> bool:
        return self.orders.pop(tk, None) is not None

    def account(self):
        fl = sum(p["profit"] for p in self.positions())
        return dict(balance=self.balance, equity=self.balance + fl, margin_level=0.0, hedging=True)

    def realized_since(self, ts: int) -> float:
        return sum(p for t, p in self.deals if t >= ts)

    def pop_closed(self):
        out, self.closed = self.closed, []
        return out


class LiveBroker:
    """Real MT5 orders (DRY_RUN=False). FOK / IOC / RETURN filling fallback."""
    def __init__(self, feed: MT5Feed):
        self.feed = feed
        self.sym = feed.symbol
        self.known: Dict[int, dict] = {}

    def _send(self, req: dict):
        fills = [mt5.ORDER_FILLING_FOK, mt5.ORDER_FILLING_IOC, mt5.ORDER_FILLING_RETURN]
        res = None
        for f in fills:
            req["type_filling"] = f
            res = mt5.order_send(req)
            if res is None:
                print(f"[mt5] order_send returned None: {mt5.last_error()}")
                return None
            if res.retcode in RC_OK:
                return res
            if res.retcode == RC_INVALID_FILL:
                continue
            if res.retcode == RC_INVALID_EXPIRATION and req.get("type_time") == mt5.ORDER_TIME_SPECIFIED:
                req["type_time"], req["expiration"] = mt5.ORDER_TIME_GTC, 0
                return self._send(req)
            break
        print(f"[mt5] request failed rc={res.retcode} {res.comment} {req.get('type')} @ {req.get('price')}")
        return None

    def positions(self):
        out = []
        for p in mt5.positions_get(symbol=self.sym) or []:
            if p.magic != C.MAGIC:
                continue
            d = dict(ticket=p.ticket, type="BUY" if p.type == mt5.POSITION_TYPE_BUY else "SELL", price_open=p.price_open,
                     sl=p.sl, tp=p.tp, volume=p.volume, comment=p.comment, time=int(p.time), profit=p.profit + p.swap)
            out.append(d)
            self.known.setdefault(p.ticket, d)
        return out

    def orders_list(self):
        kmap = {mt5.ORDER_TYPE_BUY_STOP: OrderKind.BUY_STOP, mt5.ORDER_TYPE_SELL_STOP: OrderKind.SELL_STOP,
                mt5.ORDER_TYPE_BUY_LIMIT: OrderKind.BUY_LIMIT, mt5.ORDER_TYPE_SELL_LIMIT: OrderKind.SELL_LIMIT}
        out = []
        for o in mt5.orders_get(symbol=self.sym) or []:
            if o.magic != C.MAGIC or o.type not in kmap:
                continue
            out.append(dict(ticket=o.ticket, kind=kmap[o.type], price=o.price_open, sl=o.sl, tp=o.tp,
                            volume=o.volume_current, comment=o.comment, time_setup=int(o.time_setup),
                            expiration=int(o.time_expiration)))
        return out

    def place(self, plan: OrderPlan) -> Optional[int]:
        tmap = {OrderKind.BUY_STOP: mt5.ORDER_TYPE_BUY_STOP, OrderKind.SELL_STOP: mt5.ORDER_TYPE_SELL_STOP,
                OrderKind.BUY_LIMIT: mt5.ORDER_TYPE_BUY_LIMIT, OrderKind.SELL_LIMIT: mt5.ORDER_TYPE_SELL_LIMIT}
        spec = self.feed.expiry_specified
        req = dict(action=mt5.TRADE_ACTION_PENDING, symbol=self.sym, volume=float(plan.lot_size), type=tmap[plan.kind],
                   price=float(plan.entry_price), sl=float(plan.sl_price), tp=float(plan.tp_price),
                   deviation=C.DEVIATION_POINTS, magic=C.MAGIC, comment=plan.comment[:31],
                   type_time=mt5.ORDER_TIME_SPECIFIED if spec else mt5.ORDER_TIME_GTC,
                   expiration=int(plan.expiry_timestamp) if spec else 0)
        res = self._send(req)
        return int(res.order) if res else None

    def modify(self, tk, sl, tp) -> bool:
        res = self._send(dict(action=mt5.TRADE_ACTION_SLTP, symbol=self.sym, position=int(tk), sl=float(sl), tp=float(tp), magic=C.MAGIC))
        return res is not None

    def close(self, tk, reason="EXPERT") -> bool:
        ps = mt5.positions_get(ticket=int(tk))
        if not ps:
            return False
        p = ps[0]
        t = mt5.symbol_info_tick(self.sym)
        buy = p.type == mt5.POSITION_TYPE_BUY
        req = dict(action=mt5.TRADE_ACTION_DEAL, symbol=self.sym, volume=p.volume, position=p.ticket,
                   type=mt5.ORDER_TYPE_SELL if buy else mt5.ORDER_TYPE_BUY, price=t.bid if buy else t.ask,
                   deviation=C.DEVIATION_POINTS, magic=C.MAGIC, comment=f"{C.COMMENT_PREFIX} close")
        return self._send(req) is not None

    def delete(self, tk) -> bool:
        return self._send(dict(action=mt5.TRADE_ACTION_REMOVE, order=int(tk))) is not None

    def account(self):
        a = mt5.account_info()
        return dict(balance=a.balance, equity=a.equity, margin_level=a.margin_level or 0.0, hedging=self.feed.hedging)

    def realized_since(self, ts: int) -> float:
        deals = mt5.history_deals_get(int(ts), int(time.time() + 2 * 86400)) or []
        return float(sum(d.profit + d.swap + d.commission for d in deals if d.magic == C.MAGIC and d.symbol == self.sym))

    def pop_closed(self):
        open_now = {p.ticket for p in (mt5.positions_get(symbol=self.sym) or [])}
        out = []
        for tk in [k for k in self.known if k not in open_now]:
            p = self.known.pop(tk)
            deals = mt5.history_deals_get(position=int(tk)) or []
            outs = [d for d in deals if d.entry in (mt5.DEAL_ENTRY_OUT, mt5.DEAL_ENTRY_OUT_BY, mt5.DEAL_ENTRY_INOUT)]
            if not outs:
                self.known[tk] = p            # history not synced yet - retry next cycle
                continue
            last = outs[-1]
            rmap = {getattr(mt5, "DEAL_REASON_SL", 4): "SL", getattr(mt5, "DEAL_REASON_TP", 5): "TP", getattr(mt5, "DEAL_REASON_SO", 6): "STOPOUT"}
            req = mt5.history_orders_get(position=int(tk)) or []
            out.append(dict(p, price_close=last.price, close_time=int(last.time),
                            profit=float(sum(d.profit + d.swap + d.commission for d in deals)),
                            reason=rmap.get(last.reason, "EXPERT"),
                            requested=req[0].price_open if req else p["price_open"]))
        return out

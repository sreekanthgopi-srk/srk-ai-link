"""STEP 7 - ExecutionEngineAgent: deterministic MT5 bridge. No LLM calls. Runs every 200 ms."""
from __future__ import annotations
from typing import Dict, List

import config as C
from schemas import CODE_STRAT, Strategy, STRAT_CODE, TradeBlueprint, TradeRecord

TRAIL_CODES = ("BO", "NW", "TP")
GRID_CODES = ("GR", "MR")
OCO_CODES = ("BO", "NW")


def code_of(comment: str) -> str:
    parts = (comment or "").split()
    return parts[1][:2] if len(parts) >= 2 and parts[0] == C.COMMENT_PREFIX else ""


class ExecutionEngineAgent:
    name = "ExecutionEngine"

    def __init__(self, feed, broker, auditor):
        self.feed, self.broker, self.auditor = feed, broker, auditor
        self.meta: Dict[int, dict] = {}     # ticket -> management params
        self.peak: Dict[int, float] = {}
        self.mae: Dict[int, float] = {}
        self.spread_fill: Dict[int, float] = {}
        self.last_atr = 0.0
        self.regime_now = "UNDEFINED"
        self.events: List[str] = []

    def log(self, msg: str):
        self.events.append(msg)
        self.events = self.events[-8:]
        print(f"[exec] {msg}")

    # ------------------------------------------------------------------ commands from the pipeline
    def execute(self, bp: TradeBlueprint) -> int:
        n = 0
        for o in bp.orders:
            tk = self.broker.place(o)
            if tk:
                n += 1
                self.meta[tk] = dict(strategy=bp.strategy.value, regime=bp.regime.value, requested=o.entry_price,
                                     expiry=o.expiry_timestamp, trailing=bp.trailing, be_trigger=bp.be_trigger, be_offset=bp.be_offset,
                                     trail=bp.trailing_step, basket_sl=bp.basket_sl_usd, basket_tp=bp.grid_basket_tp_dist)
                self.log(f"placed {o.kind.value} {o.lot_size} @ {o.entry_price} SL {o.sl_price} TP {o.tp_price} [{o.comment}]")
        return n

    def delete_pendings(self, keep: Strategy = None, why: str = ""):
        keep_code = STRAT_CODE.get(keep) if keep else None
        for o in self.broker.orders_list():
            if keep_code and code_of(o["comment"]) == keep_code:
                continue
            if self.broker.delete(o["ticket"]):
                self.log(f"deleted pending {o['ticket']} {why}")

    def close_strategies(self, strats: List[Strategy], why: str):
        codes = {STRAT_CODE[s] for s in strats if s in STRAT_CODE}
        for p in self.broker.positions():
            if code_of(p["comment"]) in codes:
                if self.broker.close(p["ticket"], "TRANSITION"):
                    self.log(f"closed {p['ticket']} ({why})")
        for o in self.broker.orders_list():
            if code_of(o["comment"]) in codes:
                self.broker.delete(o["ticket"])

    def flatten(self, why: str):
        for p in self.broker.positions():
            self.broker.close(p["ticket"], "FLATTEN")
        for o in self.broker.orders_list():
            self.broker.delete(o["ticket"])
        self.log(f"EMERGENCY_FLATTEN: {why}")

    def has_active(self, strat: Strategy) -> bool:
        code = STRAT_CODE.get(strat)
        if not code:
            return False
        if any(code_of(o["comment"]) == code for o in self.broker.orders_list()):
            return True
        return any(code_of(p["comment"]) == code for p in self.broker.positions())

    # ------------------------------------------------------------------ 200 ms loop
    def step(self):
        tk = self.feed.tick()
        if not tk:
            return
        bid, ask, now = tk
        pt = self.feed.pt
        positions = self.broker.positions()
        orders = self.broker.orders_list()
        # MAE + spread at fill
        for p in positions:
            t = p["ticket"]
            self.mae[t] = min(self.mae.get(t, 0.0), p["profit"])
            if t not in self.spread_fill:
                self.spread_fill[t] = (ask - bid) / pt
        # OCO: one leg filled -> delete the opposite pending at once
        if any(code_of(p["comment"]) in OCO_CODES for p in positions):
            for o in orders:
                if code_of(o["comment"]) in OCO_CODES and self.broker.delete(o["ticket"]):
                    self.log(f"OCO: deleted opposite leg {o['ticket']}")
            orders = self.broker.orders_list()
        # position cap -> remove remaining pendings
        brk = any(code_of(p["comment"]) in OCO_CODES for p in positions)
        cap = C.MAX_POSITIONS_BREAKOUT if brk else C.MAX_POSITIONS
        if len(positions) >= cap and orders:
            for o in orders:
                self.broker.delete(o["ticket"])
            self.log(f"position cap {cap} reached - pendings removed")
            orders = []
        # manual expiry (brokers without ORDER_TIME_SPECIFIED)
        for o in orders:
            exp = o.get("expiration") or self.meta.get(o["ticket"], {}).get("expiry", o["time_setup"] + 15 * 60)
            if exp and now >= exp and self.broker.delete(o["ticket"]):
                self.log(f"pending {o['ticket']} expired")
        # break-even + ATR trailing
        lvl = max(self.feed.stops_level, self.feed.freeze_level)
        for p in positions:
            code = code_of(p["comment"])
            if code not in TRAIL_CODES:
                continue
            m = self.meta.get(p["ticket"])
            atr = self.last_atr
            be_trig = m["be_trigger"] if m else C.BE_TRIGGER_ATR * atr
            be_off = m["be_offset"] if m else C.BE_OFFSET_POINTS * pt
            trail = m["trail"] if m else C.TRAIL_ATR * atr
            if be_trig <= 0:
                continue
            buy = p["type"] == "BUY"
            px = bid if buy else ask
            pk = self.peak.get(p["ticket"], p["price_open"])
            pk = max(pk, px) if buy else min(pk, px)
            self.peak[p["ticket"]] = pk
            prof = (px - p["price_open"]) if buy else (p["price_open"] - px)
            if prof < be_trig:
                continue
            be = p["price_open"] + be_off if buy else p["price_open"] - be_off
            tr = pk - trail if buy else pk + trail
            new = max(be, tr) if buy else min(be, tr)
            new = self.feed.norm(new)
            cur = p["sl"] or (0.0 if buy else 1e12)
            better = new > cur + pt * 0.5 if buy else new < cur - pt * 0.5
            valid = new < bid - lvl if buy else new > ask + lvl
            if better and valid and self.broker.modify(p["ticket"], new, p["tp"]):
                self.log(f"{p['type']} {p['ticket']} SL -> {new} ({'trail' if (tr > be if buy else tr < be) else 'BE'})")
        # grid / fade baskets: basket SL, ATR basket TP, pair close
        for side in ("BUY", "SELL"):
            legs = [p for p in positions if p["type"] == side and code_of(p["comment"]) in GRID_CODES]
            if not legs:
                continue
            fl = sum(p["profit"] for p in legs)
            m = self.meta.get(legs[0]["ticket"], {})
            bsl = m.get("basket_sl", C.BASKET_SL_USD)
            if bsl and fl <= -bsl:
                for p in legs:
                    self.broker.close(p["ticket"], "BASKET_SL")
                for o in self.broker.orders_list():
                    if code_of(o["comment"]) in GRID_CODES and o["kind"].value.startswith(side):
                        self.broker.delete(o["ticket"])
                self.log(f"{side} basket SL hit ({fl:.2f} <= -{bsl:.2f}) - side closed")
                continue
            if C.GRID_TP_MODE == "ATR" and len(legs) >= 2:
                vol = sum(p["volume"] for p in legs)
                avg = sum(p["volume"] * p["price_open"] for p in legs) / vol
                dist = m.get("basket_tp") or C.GRID_BASKET_TP_ATR * self.last_atr
                tp = self.feed.norm(avg + dist if side == "BUY" else avg - dist)
                for p in legs:
                    if abs(p["tp"] - tp) > pt * 0.5:
                        self.broker.modify(p["ticket"], p["sl"], tp)
            if C.PAIR_CLOSE and len(legs) >= 3:
                best = max(legs, key=lambda p: p["profit"])
                worst = min(legs, key=lambda p: p["profit"])
                if best["ticket"] != worst["ticket"] and best["profit"] + worst["profit"] >= C.PAIR_CLOSE_PROFIT_USD:
                    self.broker.close(best["ticket"], "PAIR")
                    self.broker.close(worst["ticket"], "PAIR")
                    self.log(f"pair close {best['ticket']}+{worst['ticket']}")
        # closed trades -> auditor
        for c in self.broker.pop_closed():
            t = c["ticket"]
            m = self.meta.pop(t, {})
            code = code_of(c["comment"])
            req = c.get("requested", m.get("requested", c["price_open"]))
            slip = ((c["price_open"] - req) if c["type"] == "BUY" else (req - c["price_open"])) / pt
            rec = TradeRecord(ticket=t, side=c["type"], strategy=m.get("strategy", CODE_STRAT.get(code, Strategy.NO_TRADE_STANDBY).value),
                              regime=m.get("regime", self.regime_now), lot=c["volume"], requested_price=req, entry_price=c["price_open"],
                              exit_price=c["price_close"], open_time=int(c["time"]), close_time=int(c["close_time"]),
                              spread_at_entry_points=round(self.spread_fill.pop(t, 0.0), 1), slippage_points=round(slip, 1),
                              mae_usd=round(min(self.mae.pop(t, 0.0), min(0.0, c["profit"])), 2), net_pnl=round(c["profit"], 2),
                              exit_reason=c.get("reason", "EXPERT"))
            self.peak.pop(t, None)
            self.log(f"closed {rec.side} {t} {rec.strategy} {rec.exit_reason} P/L {rec.net_pnl:+.2f}")
            self.auditor.record_trade(rec)

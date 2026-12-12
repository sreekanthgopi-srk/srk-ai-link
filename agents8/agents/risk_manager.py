"""STEP 6 - RiskManagerAgent: deterministic gatekeeper with absolute veto."""
from __future__ import annotations
from typing import List

import config as C
from schemas import EnvironmentStatus, RiskVerdict, Strategy, TradeBlueprint, Verdict


class RiskManagerAgent:
    name = "RiskManager"

    def __init__(self, feed, broker, clock):
        self.feed, self.broker, self.clock = feed, broker, clock
        self.day_key = None
        self.day_equity = 0.0
        self.halted_day = None
        self.daily_pnl = 0.0

    def _day_start(self, now: int) -> int:
        return now - now % 86400

    def daily_check(self, now: int) -> RiskVerdict:
        day = self._day_start(now)
        acc = self.broker.account()
        if day != self.day_key:
            self.day_key, self.day_equity = day, acc["equity"]
            if self.halted_day is not None and self.halted_day != day:
                print("[risk] new server day - trading resumed")
                self.halted_day = None
        floating = sum(p["profit"] for p in self.broker.positions())
        self.daily_pnl = self.broker.realized_since(day) + floating
        if self.halted_day == day:
            return RiskVerdict(verdict=Verdict.VETOED, reasons=["halted until next server day (daily loss)"], daily_pnl=self.daily_pnl)
        lim_pct = self.day_equity * C.MAX_DAILY_LOSS_PCT / 100.0 if C.MAX_DAILY_LOSS_PCT > 0 else float("inf")
        lim_usd = C.MAX_DAILY_LOSS_USD if C.MAX_DAILY_LOSS_USD > 0 else float("inf")
        if self.daily_pnl <= -min(lim_usd, lim_pct):
            self.halted_day = day
            return RiskVerdict(verdict=Verdict.VETOED, emergency_flatten=True, daily_pnl=self.daily_pnl,
                               reasons=[f"DAILY LOSS {self.daily_pnl:.2f} <= -{min(lim_usd, lim_pct):.2f} -> EMERGENCY_FLATTEN"])
        return RiskVerdict(verdict=Verdict.APPROVED, reasons=["daily loss ok"], daily_pnl=self.daily_pnl)

    def run(self, bp: TradeBlueprint, env: EnvironmentStatus, now: int) -> RiskVerdict:
        r: List[str] = []
        day = self.daily_check(now)
        if day.verdict == Verdict.VETOED:
            return day
        pt = self.feed.pt
        positions = self.broker.positions()
        cap = C.MAX_POSITIONS_BREAKOUT if bp.strategy in (Strategy.OCO_BRACKET_BREAKOUT, Strategy.NEWS_WIDE_BRACKET) else C.MAX_POSITIONS
        if len(positions) >= cap:
            r.append(f"open positions {len(positions)} >= {cap}")
        if env.spread_points > env.max_allowed_spread_points:
            r.append(f"spread {env.spread_points:.0f} > max {env.max_allowed_spread_points:.0f} pts")
        spread_px = env.spread_points * pt
        lvl = max(self.feed.stops_level, self.feed.freeze_level)
        for o in bp.orders:
            sl_d = abs(o.entry_price - o.sl_price)
            if sl_d + 1e-9 < spread_px * C.SPREAD_MULT_SL:
                r.append(f"{o.comment}: SL {sl_d / pt:.0f} < spread x{C.SPREAD_MULT_SL:.0f}")
            if lvl > 0 and (sl_d < lvl or abs(o.tp_price - o.entry_price) < lvl):
                r.append(f"{o.comment}: SL/TP inside broker stops level")
            if o.lot_size > C.MAX_LOT:
                r.append(f"{o.comment}: lot {o.lot_size} > max {C.MAX_LOT}")
        acc = self.broker.account()
        if positions and 0 < acc["margin_level"] <= C.MIN_MARGIN_LEVEL:
            r.append(f"margin level {acc['margin_level']:.0f}% <= {C.MIN_MARGIN_LEVEL:.0f}%")
        if C.REQUIRE_HEDGING and not acc["hedging"]:
            r.append("account is not HEDGING (ACCOUNT_MARGIN_MODE_RETAIL_HEDGING required)")
        if r:
            return RiskVerdict(verdict=Verdict.VETOED, reasons=r, daily_pnl=day.daily_pnl)
        return RiskVerdict(verdict=Verdict.APPROVED, reasons=[f"all checks passed ({len(bp.orders)} order(s))"], daily_pnl=day.daily_pnl)

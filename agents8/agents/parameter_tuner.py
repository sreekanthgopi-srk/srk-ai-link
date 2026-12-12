"""STEP 5 - ParameterTunerAgent: exact prices, spread compensation, floors, grid spacing, SL/TP, trailing."""
from __future__ import annotations
from typing import List, Optional, Tuple

import config as C
from schemas import (Bias, ChartSnapshot, EnvironmentStatus, OrderKind, OrderPlan, Regime, RegimeReport, Side, Strategy,
                     StrategyDirective, STRAT_CODE, TradeBlueprint)


def grid_lot(level: int, base: float) -> float:
    m = C.GRID_LOT_MODE.upper()
    inc, mult, lin = C.GRID_LOT_INC, C.GRID_MULT, max(1, C.GRID_LINEAR_LEGS)
    if m == "LINEAR":
        return base + inc * (level - 1)
    if m == "MARTINGALE":
        return base * mult ** (level - 1)
    if m == "FIBONACCI":
        a, b = 1, 1
        for _ in range(level - 2):
            a, b = b, a + b
        return base * (1 if level <= 2 else b)
    if m == "LINEAR_MARTINGALE":
        return base + inc * (level - 1) if level <= lin else (base + inc * (lin - 1)) * mult ** (level - lin)
    if m == "LINEAR_FIBONACCI":
        if level <= lin:
            return base + inc * (level - 1)
        a, b = base + inc * max(0, lin - 2), base + inc * (lin - 1)
        for _ in range(level - lin):
            a, b = b, a + b
        return b
    return base


class ParameterTunerAgent:
    name = "ParameterTuner"

    def __init__(self, feed):
        self.feed = feed
        self.note = ""

    def _base_lot(self, env: EnvironmentStatus) -> float:
        lot = env.session_lot if (C.USE_SESSION_LOTS and env.session_lot) else C.FIXED_LOT
        return self.feed.norm_lot(lot)

    def _cmt(self, strat: Strategy, level: int, side: str) -> str:
        return f"{C.COMMENT_PREFIX} {STRAT_CODE[strat]}{level}{side[0]}"

    def run(self, s: ChartSnapshot, rep: RegimeReport, env: EnvironmentStatus, d: StrategyDirective,
            allowed_sides: Tuple[bool, bool]) -> Optional[TradeBlueprint]:
        f = self.feed
        pt = s.point
        bid, ask = s.bid, s.ask
        spread = ask - bid
        atr = s.m5.atr if C.REGIME_TF == "M5" else s.m1.atr
        if atr <= 0:
            self.note = "ATR not ready"
            return None
        min_dist = max(f.stops_level, f.freeze_level) + pt
        now = s.server_time
        lot = self._base_lot(env)
        allow_buy, allow_sell = allowed_sides
        orders: List[OrderPlan] = []
        st = d.strategy
        sl_floor = lambda base: max(base, spread * C.SPREAD_MULT_SL)
        kw = dict(strategy=st, regime=rep.regime, atr=atr, spread_points=s.spread_points)

        if st in (Strategy.OCO_BRACKET_BREAKOUT, Strategy.NEWS_WIDE_BRACKET):
            if st == Strategy.OCO_BRACKET_BREAKOUT:
                off = max(C.BRK_OFFSET_ATR * atr, spread * C.SPREAD_MULT_OFFSET)
                sl, tp, exp = sl_floor(C.SL_ATR * atr), C.BRK_TP_ATR * atr, C.BRK_EXPIRY_MIN
                buy = s.bracket_high + off + spread            # Ask-trigger compensation
                sell = s.bracket_low - off                     # Bid anchored
            else:
                off = max(C.NEWS_OFFSET_POINTS * pt, spread * C.SPREAD_MULT_OFFSET)
                sl, tp, exp = sl_floor(C.NEWS_SL_POINTS * pt), C.NEWS_TP_POINTS * pt, C.NEWS_EXPIRY_MIN
                buy, sell = ask + off, bid - off
            buy = max(buy, ask + min_dist)
            sell = min(sell, bid - min_dist)
            if allow_buy and d.side in (Side.BOTH_OCO, Side.BUY, Side.BOTH):
                orders.append(OrderPlan(kind=OrderKind.BUY_STOP, entry_price=f.norm(buy), sl_price=f.norm(buy - sl), tp_price=f.norm(buy + tp),
                                        lot_size=lot, expiry_timestamp=now + exp * 60, comment=self._cmt(st, 1, "BUY")))
            if allow_sell and d.side in (Side.BOTH_OCO, Side.SELL, Side.BOTH):
                orders.append(OrderPlan(kind=OrderKind.SELL_STOP, entry_price=f.norm(sell), sl_price=f.norm(sell + sl), tp_price=f.norm(sell - tp),
                                        lot_size=lot, expiry_timestamp=now + exp * 60, comment=self._cmt(st, 1, "SELL")))
            self.note = f"offset {off / pt:.0f} SL {sl / pt:.0f} TP {tp / pt:.0f} pts"
            if not orders:
                return None
            return TradeBlueprint(orders=orders, oco=True, trailing=True, be_trigger=C.BE_TRIGGER_ATR * atr,
                                  be_offset=C.BE_OFFSET_POINTS * pt, trailing_start=C.BE_TRIGGER_ATR * atr, trailing_step=C.TRAIL_ATR * atr,
                                  notes=self.note, **kw)

        if st == Strategy.TREND_PULLBACK_TRAILING:
            mid = s.m5.bb_mid
            sl = sl_floor(C.SL_ATR * atr)
            tp = C.TREND_TP_ATR * atr
            if d.side == Side.BUY and allow_buy:
                if not (s.m1_last_low3 <= mid + C.TREND_PULLBACK_ATR * atr and bid > mid - C.SL_ATR * atr):
                    self.note = "uptrend: waiting for a pullback to the BB middle"
                    return None
                e = max(s.m1_last_high3 + spread, ask + max(min_dist, spread))
                orders.append(OrderPlan(kind=OrderKind.BUY_STOP, entry_price=f.norm(e), sl_price=f.norm(e - sl), tp_price=f.norm(e + tp),
                                        lot_size=lot, expiry_timestamp=now + C.TREND_EXPIRY_MIN * 60, comment=self._cmt(st, 1, "BUY")))
            elif d.side == Side.SELL and allow_sell:
                if not (s.m1_last_high3 >= mid - C.TREND_PULLBACK_ATR * atr and bid < mid + C.SL_ATR * atr):
                    self.note = "downtrend: waiting for a pullback to the BB middle"
                    return None
                e = min(s.m1_last_low3, bid - max(min_dist, spread))
                orders.append(OrderPlan(kind=OrderKind.SELL_STOP, entry_price=f.norm(e), sl_price=f.norm(e + sl), tp_price=f.norm(e - tp),
                                        lot_size=lot, expiry_timestamp=now + C.TREND_EXPIRY_MIN * 60, comment=self._cmt(st, 1, "SELL")))
            if not orders:
                self.note = "trend side blocked by add-ons"
                return None
            self.note = f"pullback stop entry, SL {sl / pt:.0f} pts, trail {C.TRAIL_ATR} ATR"
            return TradeBlueprint(orders=orders, trailing=True, be_trigger=C.BE_TRIGGER_ATR * atr, be_offset=C.BE_OFFSET_POINTS * pt,
                                  trailing_start=C.BE_TRIGGER_ATR * atr, trailing_step=C.TRAIL_ATR * atr, notes=self.note, **kw)

        if st in (Strategy.BOUNDED_GRID, Strategy.MEAN_REVERSION_FADE):
            hi, lo = s.range_high, s.range_low
            mid = (hi + lo) / 2
            if not (lo < bid < hi):
                self.note = "price outside the range - no fade"
                return None
            if hi - lo < 2 * spread * C.SPREAD_MULT_OFFSET:
                self.note = f"range too narrow ({(hi - lo) / pt:.0f} pts)"
                return None
            step = max(C.GRID_STEP_ATR * atr, spread * C.SPREAD_MULT_OFFSET)
            levels = C.GRID_MAX_LEVELS if st == Strategy.BOUNDED_GRID else 1
            base_sl = sl_floor(C.SL_ATR * atr)
            for side_buy in (True, False):
                if (side_buy and not allow_buy) or (not side_buy and not allow_sell):
                    continue
                l1 = lo + spread if side_buy else hi              # buy limit compensated for the Ask trigger
                last = l1 - (levels - 1) * step if side_buy else l1 + (levels - 1) * step
                hard = (last - max(C.GRID_HARD_SL_ATR * atr, spread * C.SPREAD_MULT_SL)) if side_buy else (last + max(C.GRID_HARD_SL_ATR * atr, spread * C.SPREAD_MULT_SL))
                for k in range(1, levels + 1):
                    e = l1 - (k - 1) * step if side_buy else l1 + (k - 1) * step
                    if side_buy and e > ask - min_dist:
                        continue
                    if not side_buy and e < bid + min_dist:
                        continue
                    if C.GRID_TP_MODE == "MIDPOINT":
                        tp = mid
                    else:
                        tp = e + C.GRID_TP_ATR * atr if side_buy else e - C.GRID_TP_ATR * atr
                    sl = hard if st == Strategy.BOUNDED_GRID else (e - base_sl if side_buy else e + base_sl)
                    orders.append(OrderPlan(kind=OrderKind.BUY_LIMIT if side_buy else OrderKind.SELL_LIMIT, entry_price=f.norm(e),
                                            sl_price=f.norm(sl), tp_price=f.norm(tp), lot_size=f.norm_lot(grid_lot(k, lot)),
                                            expiry_timestamp=now + C.QUIET_EXPIRY_MIN * 60, comment=self._cmt(st, k, "BUY" if side_buy else "SELL"), level=k))
            if not orders:
                self.note = "no valid limit levels"
                return None
            self.note = f"range {lo:.2f}-{hi:.2f} step {step / pt:.0f} pts, {levels} level(s)/side, TP {C.GRID_TP_MODE}"
            return TradeBlueprint(orders=orders, basket_sl_usd=C.BASKET_SL_USD, grid_basket_tp_dist=C.GRID_BASKET_TP_ATR * atr,
                                  notes=self.note, **kw)
        return None

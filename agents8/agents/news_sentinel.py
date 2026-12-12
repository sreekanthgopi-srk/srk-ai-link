"""STEP 3 - NewsSpreadSentinelAgent: rollover, news, spread ceilings + SRK entry add-ons."""
from __future__ import annotations
import time

import config as C
from addons import Clock, Control, NewsCalendar, in_window, is_cme_holiday, seed_time_ok, session_state
from schemas import ChartSnapshot, EnvironmentStatus, EnvState, Regime, RegimeReport


class NewsSpreadSentinelAgent:
    name = "NewsSentinel"

    def __init__(self, feed, clock: Clock, news: NewsCalendar, control: Control):
        self.feed, self.clock, self.news, self.ctl = feed, clock, news, control
        self.session_names = []

    def ceiling(self, regime: Regime) -> float:
        if regime == Regime.QUIET_RANGE:
            return C.MAX_SPREAD_QUIET
        if regime in (Regime.SMOOTH_TREND, Regime.VOLATILE_BREAKOUT):
            return C.MAX_SPREAD_TREND
        if regime == Regime.CHOPPY_WHIPSAW:
            return C.MAX_SPREAD_CHOPPY
        return C.MAX_SPREAD_QUIET

    def run(self, s: ChartSnapshot, rep: RegimeReport) -> EnvironmentStatus:
        now = s.server_time
        pt = s.point
        g3 = self.clock.to_dt(self.clock.gmt3(now))
        if not self.feed.is_replay and time.time() - self.news.last_load > 1800:
            self.news.load(now)
        inside, ev, nxt = self.news.window(now)
        nxt_txt, mins = "-", None
        if nxt:
            mins = (nxt.t - now) / 60
            nxt_txt = f"{nxt.cur} {nxt.title[:28]} in {int(mins // 60)}h{int(mins % 60):02d}m"
        spread = s.spread_points
        # ---- entry add-ons (do not cancel orders, only block new entries)
        blocks = []
        sdt = self.clock.to_dt(now)
        if C.FRIDAY_STOP and sdt.weekday() == 4 and sdt.hour >= C.FRIDAY_STOP_HOUR:
            blocks.append("Friday stop")
        if C.USE_CME_HOLIDAYS and is_cme_holiday(sdt.date()):
            blocks.append("CME holiday")
        ok_sess, names, lot = session_state(self.clock.to_dt(self.clock.gmt(now)), self.ctl)
        self.session_names = names
        if not ok_sess:
            blocks.append("outside sessions")
        if self.ctl.paused:
            blocks.append("PAUSED (panel)")
        if not self.feed.is_replay and time.time() - self.feed.last_tick_wall > C.TICK_STALE_SEC:
            blocks.append("no fresh ticks")
        allow_buy = not blocks and seed_time_ok(True, sdt)
        allow_sell = not blocks and seed_time_ok(False, sdt)
        if not blocks and not allow_buy:
            blocks.append("buy time window")
        if not blocks and not allow_sell:
            blocks.append("sell time window")
        common = dict(spread_points=spread, next_news=nxt_txt, minutes_to_news=mins, allow_buy=allow_buy, allow_sell=allow_sell,
                      entry_blocks=blocks, session_lot=lot)
        # ---- rollover dead zone
        if in_window(g3, C.ROLLOVER_START_GMT3, C.ROLLOVER_END_GMT3):
            return EnvironmentStatus(status=EnvState.HARD_FREEZE, reason="SYSTEM_LOCKOUT rollover 23:50-01:15 GMT+3",
                                     max_allowed_spread_points=0, lockout=True, **common)
        # ---- news window
        if inside:
            title = f"{ev.cur} {ev.title[:30]}"
            freeze = C.NEWS_MODE == "FREEZE" or (C.NEWS_MODE == "AUTO" and spread * pt > C.NEWS_FREEZE_SPREAD_USD) \
                or spread * pt > C.NEWS_WIDE_MAX_SPREAD_USD
            if freeze:
                return EnvironmentStatus(status=EnvState.HARD_FREEZE, reason=f"NEWS_FREEZE {title} (spread {spread:.0f} pts)",
                                         max_allowed_spread_points=0, lockout=True, **common)
            return EnvironmentStatus(status=EnvState.NEWS_WIDE_BRACKET, reason=f"NEWS_WIDE_BRACKET {title}",
                                     max_allowed_spread_points=C.NEWS_WIDE_MAX_SPREAD_USD / pt, **common)
        cap = self.ceiling(rep.regime)
        return EnvironmentStatus(status=EnvState.SAFE_TO_TRADE, reason="clear" if not blocks else "entries blocked: " + ", ".join(blocks),
                                 max_allowed_spread_points=cap, **common)

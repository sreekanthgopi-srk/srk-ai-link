"""STEP 1 - ChartReaderAgent: perception only (no trade decisions)."""
from __future__ import annotations
import datetime as dt
from typing import Optional

import numpy as np

import config as C
import indicators as ind
from addons import Clock, in_window
from schemas import Bias, ChartSnapshot, IndicatorSet, LiquiditySweep, PriceZone

SESSIONS_GMT3 = [("ASIA", "01:15", "10:00"), ("LONDON", "10:00", "15:30"), ("NEW YORK", "15:30", "23:50"), ("ROLLOVER", "23:50", "01:15")]


class ChartReaderAgent:
    name = "ChartReader"

    def __init__(self, feed, clock: Clock):
        self.feed, self.clock = feed, clock

    def _ind(self, tf: str, r) -> IndicatorSet:
        h, l, c = r["high"], r["low"], r["close"]
        a = ind.atr(h, l, c, C.ATR_PERIOD)
        ad, pdi, mdi = ind.adx(h, l, c, C.ADX_PERIOD)
        sd = ind.rolling_std(c, C.SD_PERIOD)
        mid = ind.sma(c, C.BB_PERIOD)
        av = ind.last_valid(a)
        a_prev = float(a[-4]) if len(a) >= 4 and not np.isnan(a[-4]) else av
        sdv = ind.last_valid(sd)
        return IndicatorSet(
            tf=tf, close=float(c[-1]), atr=av, atr_ma=ind.last_valid(ind.sma(np.nan_to_num(a, nan=av), C.VOL_MA_PERIOD), av),
            adx=ind.last_valid(ad), plus_di=ind.last_valid(pdi), minus_di=ind.last_valid(mdi),
            rsi=ind.last_valid(ind.rsi(c, C.RSI_PERIOD), 50.0),
            bb_upper=ind.last_valid(mid) + C.BB_DEV * sdv, bb_mid=ind.last_valid(mid), bb_lower=ind.last_valid(mid) - C.BB_DEV * sdv,
            sd=sdv, sd_ma=ind.last_valid(ind.sma(np.nan_to_num(sd, nan=sdv), C.VOL_MA_PERIOD), sdv), atr_rising=av > a_prev,
        )

    @staticmethod
    def _swings(h, l, k):
        hi, lo = [], []
        for i in range(k, len(h) - k):
            if h[i] == max(h[i - k:i + k + 1]):
                hi.append((i, float(h[i])))
            if l[i] == min(l[i - k:i + k + 1]):
                lo.append((i, float(l[i])))
        return hi, lo

    def run(self) -> Optional[ChartSnapshot]:
        tk = self.feed.tick()
        if not tk or tk[0] <= 0:
            return None
        bid, ask, now = tk
        r1 = self.feed.rates("M1", C.BARS_M1)
        r5 = self.feed.rates("M5", C.BARS_M5)
        r15 = self.feed.rates("M15", C.BARS_M15)
        need = max(C.ADX_PERIOD * 2 + 5, C.SD_PERIOD + 5)
        if any(r is None or len(r["close"]) < need for r in (r1, r5)) or r15 is None or len(r15["close"]) < 30:
            return None
        pt = self.feed.pt
        i1, i5, i15 = self._ind("M1", r1), self._ind("M5", r5), self._ind("M15", r15)
        rr = {"M1": r1, "M5": r5, "M15": r15}
        rng, brk = rr[C.RANGE_TF], rr[C.BRACKET_TF]
        # structural range excludes the last 2 bars so a fresh breakout can be seen against it
        range_high = float(np.max(rng["high"][-C.RANGE_BARS - 2:-2]))
        range_low = float(np.min(rng["low"][-C.RANGE_BARS - 2:-2]))
        bracket_high = float(np.max(brk["high"][-C.BRACKET_BARS:]))
        bracket_low = float(np.min(brk["low"][-C.BRACKET_BARS:]))
        # session high / low (GMT+3 sessions) from M5 bars
        g3 = self.clock.to_dt(self.clock.gmt3(now))
        sname, sstart = "ASIA", "01:15"
        for n, a, b in SESSIONS_GMT3:
            if in_window(g3, a, b):
                sname, sstart = n, a
        s_dt = g3.replace(hour=int(sstart[:2]), minute=int(sstart[3:]), second=0)
        if s_dt > g3:
            s_dt -= dt.timedelta(days=1)
        s_server = int((s_dt - dt.datetime(1970, 1, 1)).total_seconds()) - 3 * 3600 + int(self.clock.offset * 3600)
        m = r5["time"] >= s_server
        sh = float(np.max(r5["high"][m])) if m.any() else float(r5["high"][-1])
        sl = float(np.min(r5["low"][m])) if m.any() else float(r5["low"][-1])
        sh, sl = max(sh, bid), min(sl, bid)
        # structure (M5 swings)
        h5, l5, c5, o5, t5 = r5["high"], r5["low"], r5["close"], r5["open"], r5["time"]
        hi, lo = self._swings(h5, l5, C.SWING_K)
        up = len(hi) >= 2 and len(lo) >= 2 and hi[-1][1] > hi[-2][1] and lo[-1][1] > lo[-2][1]
        down = len(hi) >= 2 and len(lo) >= 2 and hi[-1][1] < hi[-2][1] and lo[-1][1] < lo[-2][1]
        # liquidity sweeps: wick beyond the prior 10-bar extreme, close back inside (last 30 bars)
        sweeps = []
        for i in range(len(c5) - 30, len(c5)):
            if i < 11:
                continue
            ph, pl = float(np.max(h5[i - 10:i])), float(np.min(l5[i - 10:i]))
            if h5[i] > ph and c5[i] < ph:
                sweeps.append(LiquiditySweep(side=Bias.BEARISH, level=ph, time=int(t5[i])))
            if l5[i] < pl and c5[i] > pl:
                sweeps.append(LiquiditySweep(side=Bias.BULLISH, level=pl, time=int(t5[i])))
        # FVG and order blocks (M5, unmitigated)
        zones = []
        a5 = i5.atr or 1e-9
        for i in range(max(2, len(c5) - 60), len(c5)):
            if l5[i] > h5[i - 2]:
                top, bot = float(l5[i]), float(h5[i - 2])
                if not np.any(l5[i + 1:] <= bot):
                    zones.append(PriceZone(kind="FVG", side=Bias.BULLISH, top=top, bottom=bot, time=int(t5[i])))
            if h5[i] < l5[i - 2]:
                top, bot = float(l5[i - 2]), float(h5[i])
                if not np.any(h5[i + 1:] >= top):
                    zones.append(PriceZone(kind="FVG", side=Bias.BEARISH, top=top, bottom=bot, time=int(t5[i])))
        for i in range(max(1, len(c5) - 60), len(c5) - 3):
            move = c5[i + 3] - o5[i + 1]
            if c5[i] < o5[i] and move > 1.5 * a5 and not np.any(l5[i + 1:] < l5[i]):
                zones.append(PriceZone(kind="OB", side=Bias.BULLISH, top=float(h5[i]), bottom=float(l5[i]), time=int(t5[i])))
            if c5[i] > o5[i] and -move > 1.5 * a5 and not np.any(h5[i + 1:] > h5[i]):
                zones.append(PriceZone(kind="OB", side=Bias.BEARISH, top=float(h5[i]), bottom=float(l5[i]), time=int(t5[i])))
        # candle character (last 10 bars of the regime TF)
        rt = rr[C.REGIME_TF]
        hh, ll, oo, cc = rt["high"][-10:], rt["low"][-10:], rt["open"][-10:], rt["close"][-10:]
        rngs = np.maximum(hh - ll, 1e-9)
        wick = float(np.mean(1 - np.abs(cc - oo) / rngs))
        ov = 0
        for i in range(1, len(hh)):
            inter = min(hh[i], hh[i - 1]) - max(ll[i], ll[i - 1])
            if inter >= 0.5 * min(rngs[i], rngs[i - 1]):
                ov += 1
        overlap = ov / (len(hh) - 1)
        c1 = r1["close"]
        vel = float((bid - c1[-5]) / 5 / pt) if len(c1) >= 5 else 0.0
        return ChartSnapshot(
            symbol=self.feed.symbol, server_time=int(now), gmt3_time=self.clock.gmt3_str(now), bid=bid, ask=ask, point=pt,
            digits=self.feed.digits, spread_points=round((ask - bid) / pt, 1),
            spread_avg_30s_points=round(self.feed.spread_avg_points(now), 1),
            m1=i1, m5=i5, m15=i15, range_high=range_high, range_low=range_low, bracket_high=bracket_high, bracket_low=bracket_low,
            session_name=sname, session_high=sh, session_low=sl, structure_up=up, structure_down=down,
            last_swing_high=hi[-1][1] if hi else float(h5[-1]), last_swing_low=lo[-1][1] if lo else float(l5[-1]),
            sweeps=sweeps[-3:], zones=zones[-6:], candle_velocity_pts_min=round(vel, 1), wick_ratio=round(wick, 2),
            overlap_ratio=round(overlap, 2), m1_last_high3=float(np.max(r1["high"][-3:])), m1_last_low3=float(np.min(r1["low"][-3:])),
        )

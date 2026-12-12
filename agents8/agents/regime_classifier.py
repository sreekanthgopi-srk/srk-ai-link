"""STEP 2 - RegimeClassifierAgent: 4 quantitative regimes (rules or LLM with rule fallback)."""
from __future__ import annotations
import json

import config as C
import llm
from addons import Clock, in_window
from schemas import Bias, ChartSnapshot, Regime, RegimeReport


class RegimeClassifierAgent:
    name = "RegimeClassifier"

    def __init__(self, clock: Clock):
        self.clock = clock
        self.last_llm_error = ""

    def rules(self, s: ChartSnapshot) -> RegimeReport:
        x = s.m5 if C.REGIME_TF == "M5" else s.m1
        price = s.bid
        sd_exp = x.sd / x.sd_ma if x.sd_ma > 0 else 1.0
        atr_spike = x.atr / x.atr_ma if x.atr_ma > 0 else 1.0
        di_sep = x.plus_di - x.minus_di
        di_bias = Bias.BULLISH if di_sep > 0 else Bias.BEARISH
        g3 = self.clock.to_dt(self.clock.gmt3(s.server_time))
        in_brk_win = any(in_window(g3, a, b) for a, b in C.BREAKOUT_WINDOWS_GMT3)
        in_asia = in_window(g3, *C.ASIA_WINDOW_GMT3)

        # 4. VOLATILE_BREAKOUT
        up_break, dn_break = price > s.range_high, price < s.range_low
        if (up_break or dn_break) and x.atr_rising and sd_exp > C.BREAKOUT_SD_EXP:
            conf = min(1.0, 0.6 + 0.15 * min(sd_exp - C.BREAKOUT_SD_EXP, 1.0) + (C.WINDOW_CONF_BONUS if in_brk_win else 0))
            return RegimeReport(regime=Regime.VOLATILE_BREAKOUT, bias=Bias.BULLISH if up_break else Bias.BEARISH, confidence=round(conf, 2),
                                reasoning=f"price {'above' if up_break else 'below'} range {s.range_low:.2f}-{s.range_high:.2f}, ATR rising, SD x{sd_exp:.2f}")
        # 3. SMOOTH_TREND
        clean = (di_sep > 0 and s.structure_up) or (di_sep < 0 and s.structure_down)
        if x.adx >= C.TREND_ADX_MIN and abs(di_sep) > C.TREND_DI_SEP and clean:
            conf = min(1.0, 0.6 + (x.adx - C.TREND_ADX_MIN) / 50 + (abs(di_sep) - C.TREND_DI_SEP) / 100)
            return RegimeReport(regime=Regime.SMOOTH_TREND, bias=di_bias, confidence=round(conf, 2),
                                reasoning=f"ADX {x.adx:.1f}, DI sep {di_sep:+.1f}, {'HH/HL' if di_sep > 0 else 'LH/LL'} structure")
        # 2. CHOPPY_WHIPSAW
        if x.adx < C.CHOPPY_ADX_MAX and atr_spike > C.CHOPPY_ATR_SPIKE and s.wick_ratio > C.CHOPPY_WICK_RATIO and s.overlap_ratio > C.CHOPPY_OVERLAP:
            return RegimeReport(regime=Regime.CHOPPY_WHIPSAW, bias=Bias.NEUTRAL, confidence=round(min(1.0, 0.6 + (atr_spike - C.CHOPPY_ATR_SPIKE)), 2),
                                reasoning=f"ADX {x.adx:.1f}, ATR spike x{atr_spike:.2f}, wicks {s.wick_ratio:.2f}, overlap {s.overlap_ratio:.2f}")
        # 1. QUIET_RANGE
        if x.adx < C.QUIET_ADX_MAX and x.sd < x.sd_ma:
            conf = min(1.0, 0.55 + (C.QUIET_ADX_MAX - x.adx) / 40 + (1 - sd_exp) * 0.3 + (C.WINDOW_CONF_BONUS if in_asia else 0))
            return RegimeReport(regime=Regime.QUIET_RANGE, bias=Bias.NEUTRAL, confidence=round(max(0.0, conf), 2),
                                reasoning=f"ADX {x.adx:.1f} < {C.QUIET_ADX_MAX:.0f}, SD below its MA (x{sd_exp:.2f})")
        return RegimeReport(regime=Regime.UNDEFINED, bias=di_bias if abs(di_sep) > C.TREND_DI_SEP else Bias.NEUTRAL, confidence=0.3,
                            reasoning=f"no rule fully met (ADX {x.adx:.1f}, DI {di_sep:+.1f}, SD x{sd_exp:.2f}, ATR x{atr_spike:.2f})")

    def run(self, s: ChartSnapshot) -> RegimeReport:
        base = self.rules(s)
        if C.REGIME_MODE != "LLM":
            return base
        x = s.m5
        payload = {"adx": round(x.adx, 1), "plus_di": round(x.plus_di, 1), "minus_di": round(x.minus_di, 1), "atr": round(x.atr, 2),
                   "atr_ma50": round(x.atr_ma, 2), "sd": round(x.sd, 2), "sd_ma50": round(x.sd_ma, 2), "rsi": round(x.rsi, 1),
                   "price": s.bid, "range_high": s.range_high, "range_low": s.range_low, "structure_up": s.structure_up,
                   "structure_down": s.structure_down, "wick_ratio": s.wick_ratio, "overlap_ratio": s.overlap_ratio,
                   "gmt3": s.gmt3_time, "rules_say": base.regime.value}
        system = ("You classify XAUUSD M5 into exactly one regime: QUIET_RANGE (ADX<20 and SD below MA), CHOPPY_WHIPSAW (ADX<22, ATR spiking, "
                  "long overlapping wicks), SMOOTH_TREND (ADX>=25, DI separation>10, clean HH/HL or LH/LL), VOLATILE_BREAKOUT (price beyond range, "
                  "ATR expanding, SD>1.5x average), or UNDEFINED. Reply ONLY JSON: {\"regime\":..., \"bias\":\"BULLISH|BEARISH|NEUTRAL\", "
                  "\"confidence\":0-1, \"reasoning\":\"short\"}")
        data, ms, err = llm.ask_json(system, json.dumps(payload))
        if data is None:
            self.last_llm_error = err
            return base.model_copy(update={"source": f"RULES (LLM fallback: {err[:40]})", "latency_ms": ms})
        try:
            rep = RegimeReport(regime=Regime(data["regime"]), bias=Bias(data["bias"]), confidence=float(data["confidence"]),
                               reasoning=str(data.get("reasoning", ""))[:200], source="LLM", latency_ms=ms)
            return rep
        except Exception as ex:
            self.last_llm_error = str(ex)
            return base.model_copy(update={"source": "RULES (LLM invalid JSON)", "latency_ms": ms})

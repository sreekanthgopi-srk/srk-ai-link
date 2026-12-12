"""STEP 4 - StrategyRouterAgent: regime + environment -> one strategy, with clean transitions."""
from __future__ import annotations
import json

import config as C
import llm
from addons import Clock, in_window
from schemas import (Bias, ChartSnapshot, EnvironmentStatus, EnvState, Regime, RegimeReport, Side, Strategy,
                     StrategyDirective)

RANGE_STRATS = [Strategy.BOUNDED_GRID, Strategy.MEAN_REVERSION_FADE]


class StrategyRouterAgent:
    name = "StrategyRouter"

    def __init__(self, clock: Clock):
        self.clock = clock
        self.prev = Strategy.NO_TRADE_STANDBY
        self.prev_regime = Regime.UNDEFINED
        self.cooldowns = {}           # Strategy -> until (server ts)
        self.cleanup_done_day = None

    def set_cooldown(self, strat: Strategy, until: int):
        self.cooldowns[strat] = max(self.cooldowns.get(strat, 0), until)

    def rules(self, s: ChartSnapshot, rep: RegimeReport, env: EnvironmentStatus) -> StrategyDirective:
        now = s.server_time
        g3 = self.clock.to_dt(self.clock.gmt3(now))
        if env.status == EnvState.HARD_FREEZE:
            return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, delete_pendings=True, reason=env.reason)
        if env.status == EnvState.NEWS_WIDE_BRACKET:
            return StrategyDirective(strategy=Strategy.NEWS_WIDE_BRACKET, side=Side.BOTH_OCO, reason=env.reason)
        if rep.regime in (Regime.CHOPPY_WHIPSAW, Regime.UNDEFINED):
            return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, reason=f"{rep.regime.value}: standby")
        if rep.confidence < C.MIN_CONFIDENCE:
            return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, reason=f"confidence {rep.confidence:.2f} < {C.MIN_CONFIDENCE}")
        if rep.regime == Regime.QUIET_RANGE:
            if C.STRICT_TIME_WINDOWS and not in_window(g3, *C.ASIA_WINDOW_GMT3):
                return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, reason="quiet range outside Asia window (strict)")
            st = Strategy(C.QUIET_STRATEGY)
            return StrategyDirective(strategy=st, side=Side.BOTH, reason=f"quiet range -> {st.value} at range extremes")
        if rep.regime == Regime.SMOOTH_TREND:
            side = Side.BUY if rep.bias == Bias.BULLISH else Side.SELL
            return StrategyDirective(strategy=Strategy.TREND_PULLBACK_TRAILING, side=side, reason=f"smooth trend {rep.bias.value}: pullback entries only")
        if rep.regime == Regime.VOLATILE_BREAKOUT:
            if C.STRICT_TIME_WINDOWS and not any(in_window(g3, a, b) for a, b in C.BREAKOUT_WINDOWS_GMT3):
                return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, reason="breakout outside London/NY windows (strict)")
            return StrategyDirective(strategy=Strategy.OCO_BRACKET_BREAKOUT, side=Side.BOTH_OCO, reason="volatile breakout: OCO bracket")
        return StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, reason="no route")

    def _llm(self, s, rep, env, base: StrategyDirective) -> StrategyDirective:
        system = ("You route an XAUUSD bot. Strategies: NO_TRADE_STANDBY, MEAN_REVERSION_FADE, BOUNDED_GRID, TREND_PULLBACK_TRAILING, "
                  "OCO_BRACKET_BREAKOUT, NEWS_WIDE_BRACKET. Sides: BUY, SELL, BOTH_OCO, BOTH, NONE. Reply ONLY JSON "
                  "{\"strategy\":..., \"side\":..., \"reason\":\"short\"}")
        user = json.dumps({"regime": rep.regime.value, "bias": rep.bias.value, "confidence": rep.confidence, "environment": env.status.value,
                           "gmt3": s.gmt3_time, "rules_say": base.strategy.value})
        data, ms, err = llm.ask_json(system, user)
        if data is None:
            return base.model_copy(update={"source": f"RULES (LLM fallback: {err[:40]})"})
        try:
            d = StrategyDirective(strategy=Strategy(data["strategy"]), side=Side(data["side"]), reason=str(data.get("reason", ""))[:160], source="LLM")
        except Exception:
            return base.model_copy(update={"source": "RULES (LLM invalid JSON)"})
        # hard rules the LLM cannot override
        if env.status == EnvState.HARD_FREEZE or rep.regime == Regime.CHOPPY_WHIPSAW:
            return base.model_copy(update={"source": "RULES (LLM overruled: freeze/choppy)"})
        if d.strategy == Strategy.NEWS_WIDE_BRACKET and env.status != EnvState.NEWS_WIDE_BRACKET:
            return base.model_copy(update={"source": "RULES (LLM overruled: no news window)"})
        if env.status == EnvState.NEWS_WIDE_BRACKET and d.strategy not in (Strategy.NEWS_WIDE_BRACKET, Strategy.NO_TRADE_STANDBY):
            return base.model_copy(update={"source": "RULES (LLM overruled: news window)"})
        return d

    def run(self, s: ChartSnapshot, rep: RegimeReport, env: EnvironmentStatus) -> StrategyDirective:
        d = self.rules(s, rep, env)
        if C.ROUTER_MODE == "LLM" and env.status != EnvState.HARD_FREEZE:
            d = self._llm(s, rep, env, d)
        now = s.server_time
        # auditor cooldown
        until = self.cooldowns.get(d.strategy, 0)
        if until > now:
            d = StrategyDirective(strategy=Strategy.NO_TRADE_STANDBY, side=Side.NONE, cooldown_until=until,
                                  reason=f"{d.strategy.value} cooling down ({int((until - now) / 60) + 1} min left)")
        # transitions
        close, delete = list(d.close_strategies), d.delete_pendings
        if d.strategy != self.prev:
            delete = True                                         # pendings of the old strategy are removed
            if self.prev in RANGE_STRATS and d.strategy == Strategy.OCO_BRACKET_BREAKOUT:
                close += RANGE_STRATS                              # QUIET_RANGE -> VOLATILE_BREAKOUT: flatten grid / fade first
        g3 = self.clock.to_dt(self.clock.gmt3(now))
        if C.PRE_LONDON_CLEANUP_GMT3 and g3.strftime("%H:%M") >= C.PRE_LONDON_CLEANUP_GMT3 and g3.strftime("%H:%M") < "10:00" \
                and self.cleanup_done_day != g3.date():
            self.cleanup_done_day = g3.date()
            close += RANGE_STRATS
            delete = True
            d = d.model_copy(update={"reason": d.reason + " | pre-London cleanup"})
        self.prev, self.prev_regime = d.strategy, rep.regime
        return d.model_copy(update={"close_strategies": sorted(set(close), key=lambda x: x.value), "delete_pendings": delete})

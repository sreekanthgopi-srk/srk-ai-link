"""
SRK Gold 8-Agent System - XAUUSD M1/M5, Exness hedging, 0.01 lot, GMT+3 session logic.
Run:  python main.py            (settings in config.py; DRY_RUN=True = paper trading)
      python main.py --replay data\\XAUUSD_M1.csv   (backtest replay of an M1 file)
      python main.py --synthetic                    (smoke test without MT5)
Pipeline per analysis cycle: ChartReader -> RegimeClassifier -> NewsSentinel -> StrategyRouter -> ParameterTuner
-> RiskManager -> ExecutionEngine (200 ms loop) -> PerformanceAuditor.
"""
from __future__ import annotations
import argparse
import os
import sys
import threading
import time

import config as C
from addons import Clock, Control, NewsCalendar
from agents.auditor import PerformanceAuditorAgent
from agents.chart_reader import ChartReaderAgent
from agents.execution_engine import ExecutionEngineAgent, code_of
from agents.news_sentinel import NewsSpreadSentinelAgent
from agents.parameter_tuner import ParameterTunerAgent
from agents.regime_classifier import RegimeClassifierAgent
from agents.risk_manager import RiskManagerAgent
from agents.strategy_router import StrategyRouterAgent
from schemas import EnvState, Strategy, Verdict
import mt5_bridge as B

COLORS = {"G": "\033[92m", "R": "\033[91m", "Y": "\033[93m", "C": "\033[96m", "W": "\033[97m", "S": "\033[90m", "X": "\033[0m"}


def col(c, s):
    return f"{COLORS[c]}{s}{COLORS['X']}" if sys.stdout.isatty() or os.name == "nt" else s


class System:
    def __init__(self, source: str, csv_path: str = ""):
        if os.name == "nt":
            os.system("")                         # enable ANSI colours in the Windows console
        self.source = source
        self.lock = threading.RLock()
        if source == "MT5":
            self.feed = B.MT5Feed()
        elif source == "REPLAY":
            self.feed = B.ReplayFeed(B._load_m1_csv(csv_path or C.REPLAY_CSV))
        else:
            self.feed = B.ReplayFeed(B.synthetic_m1(C.SYNTHETIC_DAYS))
            self.feed.symbol = "XAUUSD(synthetic)"
        self.live_orders = (source == "MT5" and not C.DRY_RUN)
        self.broker = B.LiveBroker(self.feed) if self.live_orders else B.PaperBroker(self.feed, C.PAPER_BALANCE)
        os.makedirs(C.RUNTIME_DIR, exist_ok=True)
        panel_dir = self.feed.common_dir if source == "MT5" else C.RUNTIME_DIR
        self.panel_dir = panel_dir
        self.clock = Clock(self.feed.server_offset)
        self.control = Control(panel_dir)
        self.news = NewsCalendar(self.clock, panel_dir, replay=self.feed.is_replay)
        self.news.load(self.feed.now())
        self.auditor = PerformanceAuditorAgent(C.RUNTIME_DIR)
        self.reader = ChartReaderAgent(self.feed, self.clock)
        self.classifier = RegimeClassifierAgent(self.clock)
        self.sentinel = NewsSpreadSentinelAgent(self.feed, self.clock, self.news, self.control)
        self.router = StrategyRouterAgent(self.clock)
        self.tuner = ParameterTunerAgent(self.feed)
        self.risk = RiskManagerAgent(self.feed, self.broker, self.clock)
        self.engine = ExecutionEngineAgent(self.feed, self.broker, self.auditor)
        self.last = {}
        self.last_bar = 0
        self.last_summary = time.time()
        mode = "LIVE ORDERS" if self.live_orders else "DRY_RUN paper"
        print(col("C", f"SRK GOLD 8-AGENT SYSTEM | {self.feed.symbol} | data {source} | {mode} | server GMT{self.feed.server_offset:+.0f} | magic {C.MAGIC}"))
        print(col("S", f"news sources: {', '.join(self.news.sources)} | hedging account: {self.feed.hedging}"))
        if self.live_orders and not self.feed.hedging:
            print(col("R", "WARNING: account is NETTING - the risk officer will veto every order (hedging required)."))

    # ------------------------------------------------------------------ one analysis cycle
    def cycle(self, quiet: bool = False):
        if self.control.poll():
            with self.lock:
                self.engine.flatten("FLATTEN button on the panel")
        with self.lock:
            snap = self.reader.run()
        if snap is None:
            if not quiet:
                print(col("S", "[1] waiting for data / ticks ..."))
            return
        rep = self.classifier.run(snap)
        env = self.sentinel.run(snap, rep)
        d = self.router.run(snap, rep, env)
        for a in self.auditor.pop_alerts():
            self.router.set_cooldown(a.strategy, a.cooldown_until)
        bp, verdict, note = None, None, ""
        with self.lock:
            self.engine.last_atr = snap.m5.atr
            self.engine.regime_now = rep.regime.value
            day = self.risk.daily_check(snap.server_time)
            if day.emergency_flatten:
                self.engine.flatten(day.reasons[0])
            if d.close_strategies:
                self.engine.close_strategies(d.close_strategies, "router transition")
            if env.lockout:
                self.engine.delete_pendings(why=f"({env.reason})")
            elif d.delete_pendings:
                self.engine.delete_pendings(keep=d.strategy, why="(strategy changed)")
            if d.strategy != Strategy.NO_TRADE_STANDBY and day.verdict == Verdict.APPROVED:
                if env.entry_blocks and not (env.allow_buy or env.allow_sell):
                    note = "entries blocked: " + ", ".join(env.entry_blocks)
                elif self.engine.has_active(d.strategy):
                    note = "strategy already working (orders / positions open)"
                else:
                    bp = self.tuner.run(snap, rep, env, d, (env.allow_buy, env.allow_sell))
                    note = self.tuner.note
                    if bp:
                        verdict = self.risk.run(bp, env, snap.server_time)
                        if verdict.verdict == Verdict.APPROVED:
                            self.engine.execute(bp)
            elif day.verdict == Verdict.VETOED:
                note = day.reasons[0]
            positions = self.broker.positions()
            orders = self.broker.orders_list()
        vtxt = verdict.verdict.value if verdict else "-"
        self.auditor.log_decision(snap.server_time, dict(
            time=snap.server_time, gmt3=snap.gmt3_time, regime=rep.regime.value, bias=rep.bias.value, confidence=rep.confidence,
            regime_source=rep.source, env=env.status.value, env_reason=env.reason, strategy=d.strategy.value, side=d.side.value,
            router_source=d.source, verdict=vtxt, reason=(verdict.reasons[0] if verdict else (note or d.reason))[:150],
            spread=snap.spread_points, atr=round(snap.m5.atr, 2), daily_pnl=round(self.risk.daily_pnl, 2)), force=bp is not None)
        self.last = dict(snap=snap, rep=rep, env=env, d=d, bp=bp, verdict=verdict, note=note, positions=positions, orders=orders)
        if not quiet:
            self.print_status()
        self.write_panel()

    # ------------------------------------------------------------------ output
    def rows(self):
        L = self.last
        s, rep, env, d, bp, v = L["snap"], L["rep"], L["env"], L["d"], L["bp"], L["verdict"]
        pos, ords = L["positions"], L["orders"]
        x = s.m5
        fl = sum(p["profit"] for p in pos)
        acc = self.broker.account()
        rc = {"QUIET_RANGE": "C", "SMOOTH_TREND": "G", "VOLATILE_BREAKOUT": "Y", "CHOPPY_WHIPSAW": "R"}.get(rep.regime.value, "S")
        ec = {"SAFE_TO_TRADE": "G", "NEWS_WIDE_BRACKET": "Y", "HARD_FREEZE": "R"}[env.status.value]
        sc = "G" if s.spread_points <= env.max_allowed_spread_points else "R"
        sess = ",".join(self.sentinel.session_names) or "-"
        return [
            ("C", f"SRK GOLD AGENTS | {s.gmt3_time} GMT+3 | {s.symbol} | {'LIVE' if self.live_orders else 'DRY_RUN'} | magic {C.MAGIC}"),
            (sc, f"[1] Bid {s.bid:.2f} Ask {s.ask:.2f} spread {s.spread_points:.0f} (30s {s.spread_avg_30s_points:.0f}) pts | ATR5 {x.atr:.2f} ADX {x.adx:.1f} "
                 f"+DI {x.plus_di:.0f} -DI {x.minus_di:.0f} RSI {x.rsi:.0f} | range {s.range_low:.2f}-{s.range_high:.2f} | {s.session_name} {s.session_low:.2f}-{s.session_high:.2f}"),
            (rc, f"[2] {rep.regime.value} {rep.bias.value} conf {rep.confidence:.2f} ({rep.source}) - {rep.reasoning}"),
            (ec, f"[3] {env.status.value} max {env.max_allowed_spread_points:.0f} pts | news: {env.next_news} | {env.reason}"),
            ("W", f"[4] {d.strategy.value} {d.side.value} ({d.source}) - {d.reason}"),
            ("W", f"[5] {('blueprint ' + str(len(bp.orders)) + ' order(s): ' + bp.notes) if bp else (L['note'] or '-')}"),
            ("G" if v and v.verdict == Verdict.APPROVED else ("R" if v else "S"),
             f"[6] {(v.verdict.value + ': ' + '; '.join(v.reasons)) if v else 'no order to check'} | day P/L {self.risk.daily_pnl:+.2f}"),
            ("G" if fl >= 0 else "R", f"[7] positions {len(pos)} (B{sum(p['type'] == 'BUY' for p in pos)} S{sum(p['type'] == 'SELL' for p in pos)}) "
                                      f"float {fl:+.2f} | pendings {len(ords)} | balance {acc['balance']:.2f} equity {acc['equity']:.2f}"),
            ("S", f"[8] closed this run {len(self.auditor.session_trades)} net {sum(t.net_pnl for t in self.auditor.session_trades):+.2f} | "
                  f"sessions: {sess} | blocks: {', '.join(env.entry_blocks) or '-'}"),
        ]

    def print_status(self):
        print(col("S", "-" * 110))
        for c, t in self.rows():
            print(col(c, t))

    def write_panel(self):
        if not self.last:
            return
        pos, ords = self.last["positions"], self.last["orders"]
        kv = {}
        for side in ("BUY", "SELL"):
            legs = [p for p in pos if p["type"] == side]
            if legs:
                vol = sum(p["volume"] for p in legs)
                kv[f"{side}_BE"] = sum(p["volume"] * p["price_open"] for p in legs) / vol
                kv[f"{side}_TP"] = legs[-1]["tp"]
                kv[f"{side}_SL"] = legs[-1]["sl"]
            pend = [o for o in ords if o["kind"].value.startswith(side)]
            if pend:
                kv[f"{side}_PEND"] = pend[0]["price"]
        lines = [f"{k}={v:.2f}" for k, v in kv.items()]
        rows = self.rows()
        lines.append(f"ROWS={len(rows)}")
        lines += [f"ROW{i}={c}|{t[:160]}" for i, (c, t) in enumerate(rows)]
        lines.append("SESSIONS=" + ("1" if self.control.sessions_master else "0"))
        lines += [f"{k}={'1' if v else '0'}" for k, v in self.control.sess_on.items()]
        path = os.path.join(self.panel_dir, C.PANEL_FILE)
        try:
            with open(path + ".tmp", "w", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")
            os.replace(path + ".tmp", path)
        except OSError:
            pass                                     # the panel EA is reading the file - next second

    def summary(self):
        print(col("C", "=" * 110))
        print(col("C", "PERFORMANCE BY REGIME / STRATEGY (auditor journal)"))
        print(self.auditor.summary(only_session=self.feed.is_replay))
        print(col("C", "=" * 110))

    # ------------------------------------------------------------------ runners
    def run_live(self):
        stop = threading.Event()

        def analysis():
            last = 0.0
            while not stop.is_set():
                tk = None
                with self.lock:
                    r = self.feed.rates("M1", 1)
                bar = int(r["time"][-1]) if r is not None else 0
                if time.time() - last >= C.ANALYSIS_INTERVAL_SEC or bar != self.last_bar:
                    self.last_bar, last = bar, time.time()
                    try:
                        self.cycle(quiet=not C.STATUS_EVERY_CYCLE)
                    except Exception as ex:
                        print(col("R", f"[cycle] error: {type(ex).__name__}: {ex}"))
                if time.time() - self.last_summary > C.SUMMARY_EVERY_MIN * 60:
                    self.last_summary = time.time()
                    self.summary()
                time.sleep(0.25)

        th = threading.Thread(target=analysis, daemon=True)
        th.start()
        dt_s = C.EXECUTION_INTERVAL_MS / 1000.0
        try:
            while True:
                t0 = time.time()
                with self.lock:
                    tk = self.feed.tick()
                    if tk and isinstance(self.broker, B.PaperBroker):
                        self.broker.on_tick(*tk)
                    try:
                        self.engine.step()
                    except Exception as ex:
                        print(col("R", f"[exec] error: {type(ex).__name__}: {ex}"))
                time.sleep(max(0.0, dt_s - (time.time() - t0)))
        except KeyboardInterrupt:
            stop.set()
            print("\nstopping ...")
            self.summary()

    def run_replay(self):
        bars = 0
        t0 = time.time()
        last_print = None
        while True:
            ticks = self.feed.ticks_of_next_bar()
            if ticks is None:
                break
            for bid, ask, t in ticks:
                self.feed.set_tick(bid, ask, t)
                self.broker.on_tick(bid, ask, t)
                self.engine.step()
            bars += 1
            self.cycle(quiet=True)
            L = self.last
            if L:
                key = (L["rep"].regime, L["d"].strategy, L["env"].status)
                if L["bp"] is not None or key != last_print:
                    last_print = key
                    if L["bp"] is not None:
                        print(col("S", f"{L['snap'].gmt3_time} GMT+3 {L['rep'].regime.value:<17} {L['d'].strategy.value:<24} "
                                       f"{L['verdict'].verdict.value if L['verdict'] else '-':<8} {L['bp'].notes}"))
        # close what is left at the last price for a clean report
        for p in self.broker.positions():
            self.broker.close(p["ticket"], "END")
        self.engine.step()
        acc = self.broker.account()
        print(col("C", f"replay finished: {bars} M1 bars in {time.time() - t0:.0f}s | balance {C.PAPER_BALANCE:.2f} -> {acc['balance']:.2f}"))
        self.summary()


def main():
    ap = argparse.ArgumentParser(description="SRK Gold 8-Agent System")
    ap.add_argument("--replay", nargs="?", const=C.REPLAY_CSV, help="replay an M1 CSV (paper broker)")
    ap.add_argument("--synthetic", action="store_true", help="smoke test on generated data (no MT5)")
    a = ap.parse_args()
    src = "REPLAY" if a.replay else ("SYNTHETIC" if a.synthetic else C.DATA_SOURCE)
    sysm = System(src, a.replay or "")
    if src == "MT5":
        sysm.run_live()
    else:
        sysm.run_replay()


if __name__ == "__main__":
    main()

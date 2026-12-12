"""STEP 8 - PerformanceAuditorAgent: SQLite + CSV journal, regime/strategy stats, anomaly cooldowns."""
from __future__ import annotations
import csv
import os
import sqlite3
from typing import List, Optional

import config as C
from schemas import AuditorAlert, Regime, Strategy, TradeRecord

TRADE_COLS = list(TradeRecord.model_fields.keys())
DEC_COLS = ["time", "gmt3", "regime", "bias", "confidence", "regime_source", "env", "env_reason", "strategy", "side",
            "router_source", "verdict", "reason", "spread", "atr", "daily_pnl"]


class PerformanceAuditorAgent:
    name = "Auditor"

    def __init__(self, folder: str):
        os.makedirs(folder, exist_ok=True)
        self.folder = folder
        self.db = sqlite3.connect(os.path.join(folder, C.DB_FILE), check_same_thread=False)
        self.db.execute(f"CREATE TABLE IF NOT EXISTS trades ({', '.join(c + ' TEXT' for c in TRADE_COLS)})")
        self.db.execute(f"CREATE TABLE IF NOT EXISTS decisions ({', '.join(c + ' TEXT' for c in DEC_COLS)})")
        self.db.commit()
        self.alerts: List[AuditorAlert] = []
        self.consec_stops = 0
        self.last_key = None
        self.last_hb = 0
        self.session_trades: List[TradeRecord] = []

    def _csv(self, name, cols, row):
        path = os.path.join(self.folder, name)
        new = not os.path.exists(path)
        with open(path, "a", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            if new:
                w.writerow(cols)
            w.writerow(row)

    def record_trade(self, t: TradeRecord):
        row = [getattr(t, c) for c in TRADE_COLS]
        self.db.execute(f"INSERT INTO trades VALUES ({','.join('?' * len(row))})", [str(x) for x in row])
        self.db.commit()
        self._csv(C.TRADES_CSV, TRADE_COLS, row)
        self.session_trades.append(t)
        if t.regime == Regime.VOLATILE_BREAKOUT.value or t.strategy == Strategy.OCO_BRACKET_BREAKOUT.value:
            if t.exit_reason == "SL" and t.net_pnl < 0:
                self.consec_stops += 1
            elif t.net_pnl > 0:
                self.consec_stops = 0
            if self.consec_stops >= C.COOLDOWN_STOPS:
                self.alerts.append(AuditorAlert(strategy=Strategy.OCO_BRACKET_BREAKOUT, cooldown_until=t.close_time + C.COOLDOWN_MIN * 60,
                                                reason=f"{self.consec_stops} consecutive stop-outs in VOLATILE_BREAKOUT"))
                print(f"[audit] ANOMALY: {self.consec_stops} consecutive breakout stop-outs -> {C.COOLDOWN_MIN} min cooldown")
                self.consec_stops = 0

    def pop_alerts(self) -> List[AuditorAlert]:
        a, self.alerts = self.alerts, []
        return a

    def log_decision(self, now: int, row: dict, force: bool = False):
        key = (row["regime"], row["env"], row["strategy"], row["verdict"])
        if not force and key == self.last_key and now - self.last_hb < 300:
            return
        self.last_key, self.last_hb = key, now
        vals = [str(row.get(c, "")) for c in DEC_COLS]
        self.db.execute(f"INSERT INTO decisions VALUES ({','.join('?' * len(vals))})", vals)
        self.db.commit()
        self._csv(C.DECISIONS_CSV, DEC_COLS, vals)

    def summary(self, only_session: bool = False) -> str:
        if only_session:
            rows = [(t.regime, t.strategy, t.net_pnl, t.mae_usd, t.slippage_points) for t in self.session_trades]
        else:
            rows = [(r[0], r[1], float(r[2]), float(r[3]), float(r[4])) for r in
                    self.db.execute("SELECT regime, strategy, net_pnl, mae_usd, slippage_points FROM trades")]
        if not rows:
            return "  no closed trades yet"
        agg = {}
        for reg, st, pnl, mae, slip in rows:
            a = agg.setdefault((reg, st), [0, 0, 0.0, 0.0, 0.0])
            a[0] += 1
            a[1] += pnl > 0
            a[2] += pnl
            a[3] += mae
            a[4] += slip
        lines = [f"  {'regime':<18}{'strategy':<26}{'trades':>6}{'win%':>6}{'net $':>9}{'avg MAE':>9}{'slip':>6}"]
        for (reg, st), a in sorted(agg.items(), key=lambda kv: -kv[1][2]):
            lines.append(f"  {reg:<18}{st:<26}{a[0]:>6}{100 * a[1] / a[0]:>5.0f}%{a[2]:>9.2f}{a[3] / a[0]:>9.2f}{a[4] / a[0]:>6.1f}")
        return "\n".join(lines)

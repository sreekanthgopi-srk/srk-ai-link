"""SRK standard add-ons: time helpers, CME holidays, sessions, seed times, news calendar, panel control file."""
from __future__ import annotations
import csv
import datetime as dt
import json
import os
import time
from typing import List, Optional, Tuple

import config as C

UTC = dt.timezone.utc


# ------------------------------------------------------------------ time
class Clock:
    """Server time is an epoch-like int (as MT5 returns). GMT = server - offset."""
    def __init__(self, offset_hours: float = 0.0):
        self.offset = offset_hours

    def gmt(self, server_ts: int) -> int:
        return int(server_ts - self.offset * 3600)

    def gmt3(self, server_ts: int) -> int:
        return self.gmt(server_ts) + 3 * 3600

    @staticmethod
    def to_dt(ts: int) -> dt.datetime:
        return dt.datetime.fromtimestamp(ts, UTC).replace(tzinfo=None)

    def gmt3_str(self, server_ts: int) -> str:
        return self.to_dt(self.gmt3(server_ts)).strftime("%Y-%m-%d %H:%M:%S")


def hm(s: str) -> int:
    h, m = s.strip().split(":")
    return int(h) * 60 + int(m)


def in_window(t: dt.datetime, start: str, end: str) -> bool:
    """Window on minutes of day, crossing midnight allowed."""
    if not start or not end:
        return False
    m = t.hour * 60 + t.minute
    a, b = hm(start), hm(end)
    return a <= m < b if a <= b else (m >= a or m < b)


# ------------------------------------------------------------------ CME holidays 2026-2036
def _nth_dow(y, m, dow, n):           # dow Monday=0
    d = dt.date(y, m, 1)
    off = (dow - d.weekday()) % 7
    return d + dt.timedelta(days=off + 7 * (n - 1))


def _last_dow(y, m, dow):
    d = dt.date(y + (m == 12), m % 12 + 1, 1) - dt.timedelta(days=1)
    return d - dt.timedelta(days=(d.weekday() - dow) % 7)


def _observed(y, m, d, sat_to_fri=True):
    x = dt.date(y, m, d)
    if x.weekday() == 5 and sat_to_fri:
        return x - dt.timedelta(days=1)
    if x.weekday() == 6:
        return x + dt.timedelta(days=1)
    return x


def _good_friday(y):
    a, b, c = y % 19, y // 100, y % 100
    d, e = b // 4, b % 4
    f = (b + 8) // 25
    g = (b - f + 1) // 3
    h = (19 * a + b - d - g + 15) % 30
    i, k = c // 4, c % 4
    l = (32 + 2 * e + 2 * i - h - k) % 7
    m = (a + 11 * h + 22 * l) // 451
    mon = (h + l - 7 * m + 114) // 31
    day = ((h + l - 7 * m + 114) % 31) + 1
    return dt.date(y, mon, day) - dt.timedelta(days=2)


_HOL_CACHE = {}


def is_cme_holiday(d: dt.date) -> bool:
    y = d.year
    if y < 2026 or y > 2036:
        return False
    if y not in _HOL_CACHE:
        _HOL_CACHE[y] = {
            _observed(y, 1, 1, False), _nth_dow(y, 1, 0, 3), _nth_dow(y, 2, 0, 3), _good_friday(y),
            _last_dow(y, 5, 0), _observed(y, 6, 19), _observed(y, 7, 4), _nth_dow(y, 9, 0, 1),
            _nth_dow(y, 11, 3, 4), _observed(y, 12, 25),
        }
    return d in _HOL_CACHE[y]


# ------------------------------------------------------------------ panel control (session buttons, pause, flatten)
class Control:
    def __init__(self, folder: str):
        self.path = os.path.join(folder, C.CONTROL_FILE)
        self.sessions_master = C.USE_SESSIONS
        self.sess_on = {k: v["on"] for k, v in C.SESSIONS.items()}
        self.paused = False
        self.flatten_stamp = 0
        self._handled_flatten = None
        self._mtime = 0

    def poll(self) -> bool:
        """Returns True once when a new FLATTEN command arrives."""
        try:
            st = os.stat(self.path)
        except OSError:
            return False
        if st.st_mtime == self._mtime:
            return False
        self._mtime = st.st_mtime
        try:
            with open(self.path, "r", encoding="utf-8", errors="ignore") as f:
                kv = dict(l.strip().split("=", 1) for l in f if "=" in l)
        except OSError:
            return False
        if "SESSIONS" in kv:
            self.sessions_master = kv["SESSIONS"] == "1"
        for k in self.sess_on:
            if k in kv:
                self.sess_on[k] = kv[k] == "1"
        self.paused = kv.get("PAUSE", "0") == "1"
        stamp = kv.get("FLATTEN", "0")
        if self._handled_flatten is None:          # ignore an old flatten request at start-up
            self._handled_flatten = stamp
            return False
        if stamp != self._handled_flatten and stamp != "0":
            self._handled_flatten = stamp
            return True
        return False


# ------------------------------------------------------------------ sessions
def session_state(gmt_dt: dt.datetime, ctl: Control) -> Tuple[bool, List[str], Optional[float]]:
    """(ok, active session names, lot by overlap rule)."""
    active, lots = [], []
    for name, s in C.SESSIONS.items():
        if ctl.sess_on.get(name) and in_window(gmt_dt, s["start"], s["end"]):
            active.append(name)
            lots.append(s["lot"])
    lot = None
    if lots:
        lot = max(lots) if C.SESSION_OVERLAP_RULE == "HIGHEST" else (min(lots) if C.SESSION_OVERLAP_RULE == "LOWEST" else lots[0])
    if not ctl.sessions_master:
        return True, active, lot
    return (bool(active) or C.TRADE_OUTSIDE_SESSIONS), active, lot


def seed_time_ok(is_buy: bool, server_dt: dt.datetime) -> bool:
    if is_buy and C.USE_BUY_SEED_TIME:
        return in_window(server_dt, C.BUY_SEED_START, C.BUY_SEED_END)
    if not is_buy and C.USE_SELL_SEED_TIME:
        return in_window(server_dt, C.SELL_SEED_START, C.SELL_SEED_END)
    return True


# ------------------------------------------------------------------ news calendar
class NewsEvent:
    __slots__ = ("t", "cur", "title")

    def __init__(self, t: int, cur: str, title: str):
        self.t, self.cur, self.title = t, cur.upper().strip(), title.strip()


def currency_match(cur: str) -> bool:
    if C.NEWS_GLOBAL:
        return True
    return cur.upper() in [x.strip().upper() for x in C.NEWS_CURRENCIES.split(",") if x.strip()]


def keyword_match(title: str) -> bool:
    if not C.NEWS_KEYWORDS:
        return True
    t = title.lower()
    return any(k.lower() in t for k in C.NEWS_KEYWORDS)


class NewsCalendar:
    """Sources: panel CSV (MT5 calendar export), SRK_News_History.csv (backtests), ForexFactory JSON, manual times."""
    def __init__(self, clock: Clock, folder: str, replay: bool):
        self.clock, self.folder, self.replay = clock, folder, replay
        self.events: List[NewsEvent] = []
        self.last_load = 0.0
        self.sources = []

    def _read_csv(self, path: str, time_is_server=True) -> List[NewsEvent]:
        out = []
        if not os.path.exists(path):
            return out
        with open(path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                parts = line.split(",") if line.count(",") >= 1 else line.split(";")
                if len(parts) < 2:
                    continue
                try:
                    t = dt.datetime.strptime(parts[0].strip().replace(".", "-")[:16], "%Y-%m-%d %H:%M")
                except ValueError:
                    continue
                if len(parts) >= 3 and parts[2].strip().upper() in ("LOW", "MEDIUM", "MODERATE", "1", "2"):
                    continue
                ts = int(t.replace(tzinfo=UTC).timestamp())
                out.append(NewsEvent(ts, parts[1], parts[3] if len(parts) >= 4 else ""))
        return out

    def _read_ff(self) -> List[NewsEvent]:
        out = []
        try:
            import requests
            r = requests.get(C.FF_URL, timeout=5)
            for e in r.json():
                if str(e.get("impact", "")).lower() != "high":
                    continue
                t = dt.datetime.fromisoformat(e["date"])
                gmt = int(t.astimezone(UTC).timestamp())
                out.append(NewsEvent(int(gmt + self.clock.offset * 3600), e.get("country", ""), e.get("title", "")))
        except Exception as ex:      # network / format problems are not fatal
            print(f"[news] ForexFactory calendar not loaded: {ex}")
        return out

    def load(self, now_server: int):
        ev, src = [], []
        if self.replay:
            got = self._read_csv(C.REPLAY_NEWS_CSV)
            ev += got
            src.append(f"history csv {len(got)}")
        else:
            got = self._read_csv(os.path.join(self.folder, C.NEWS_LIVE_CSV))
            ev += got
            src.append(f"MT5 calendar {len(got)}")
            if C.USE_FF_CALENDAR:
                ff = self._read_ff()
                ev += ff
                src.append(f"ForexFactory {len(ff)}")
        for s in C.MANUAL_NEWS_GMT3:
            t = dt.datetime.strptime(s, "%Y-%m-%d %H:%M").replace(tzinfo=UTC)
            gmt = int(t.timestamp()) - 3 * 3600
            ev.append(NewsEvent(int(gmt + self.clock.offset * 3600), "USD", "Manual news"))
        src.append(f"manual {len(C.MANUAL_NEWS_GMT3)}")
        ev = [e for e in ev if currency_match(e.cur) and keyword_match(e.title)]
        # de-duplicate events from several sources (same currency within 2 minutes)
        ev.sort(key=lambda e: e.t)
        dedup = []
        for e in ev:
            if dedup and abs(dedup[-1].t - e.t) <= 120 and dedup[-1].cur == e.cur:
                continue
            dedup.append(e)
        self.events = dedup
        self.sources = src
        self.last_load = time.time()

    def window(self, now_server: int) -> Tuple[bool, Optional[NewsEvent], Optional[NewsEvent]]:
        """(inside window, event of the window, next upcoming event)."""
        inside, cur, nxt = False, None, None
        for e in self.events:
            if e.t - C.NEWS_MINS_BEFORE * 60 <= now_server <= e.t + C.NEWS_MINS_AFTER * 60:
                inside, cur = True, e
            if e.t >= now_server and nxt is None:
                nxt = e
        return inside, cur, nxt

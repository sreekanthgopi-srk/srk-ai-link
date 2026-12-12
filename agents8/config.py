"""
SRK Gold 8-Agent System - configuration.
All values are defaults you can edit here. Times marked GMT+3 are Bahrain time.
Price "points" follow the gold rule: 1 point = $0.01 (100 points = $1.00) on every broker.
"""

# ============================ RUN MODE ============================
DRY_RUN = True                 # True = paper trading (no real orders). False = real orders on MT5.
DATA_SOURCE = "MT5"            # "MT5" (live terminal) | "REPLAY" (M1 CSV backtest) | "SYNTHETIC" (smoke test, no MT5 needed)
REPLAY_CSV = "data/XAUUSD_M1.csv"   # REPLAY: M1 file (MT5 export or time,open,high,low,close[,spread])
REPLAY_CSV_TZ_OFFSET_HOURS = 0       # hours to ADD to CSV times to get server time (Exness = GMT+0 -> 0)
REPLAY_SPREAD_POINTS = 20            # REPLAY/SYNTHETIC spread if the file has none
REPLAY_NEWS_CSV = "data/SRK_News_History.csv"  # REPLAY news file (same format as SRK_NewsExport)
SYNTHETIC_DAYS = 5

# ============================ BROKER / SYMBOL ============================
MT5_PATH = ""                  # optional path to terminal64.exe ("" = already running terminal)
MT5_LOGIN = 0                  # 0 = use the account already logged in (never paste passwords here if sharing the file)
MT5_PASSWORD = ""
MT5_SERVER = ""
SYMBOL = "AUTO"                # "AUTO" tries XAUUSDm, XAUUSD, XAUUSDc, XAUUSD., GOLD ... or set exactly
SYMBOL_CANDIDATES = ["XAUUSDm", "XAUUSD", "XAUUSDc", "XAUUSD.", "XAUUSD.r", "XAUUSD+", "GOLD", "GOLDm"]
SERVER_GMT_OFFSET = "AUTO"     # "AUTO" or hours (Exness 0, VT Markets 2 winter / 3 summer)
MAGIC = 202612
DEVIATION_POINTS = 30          # max slippage (MT5 points)
CONTRACT_SIZE_FALLBACK = 100.0 # oz per lot for paper P/L when MT5 is not available
PAPER_BALANCE = 1000.0         # DRY_RUN paper account start balance (USD)
COMMENT_PREFIX = "SRKAG"

# ============================ LOOP TIMING ============================
EXECUTION_INTERVAL_MS = 200    # Execution agent loop (OCO, BE, trailing, expiry)
ANALYSIS_INTERVAL_SEC = 5      # Agents 1-6 cycle (also runs on every new M1 bar)
STATUS_EVERY_CYCLE = True      # console status block every analysis cycle
TICK_STALE_SEC = 60            # add-on: no new tick for this long in market hours -> no new entries

# ============================ STEP 1: CHART READER ============================
BARS_M1, BARS_M5, BARS_M15 = 200, 200, 50
ATR_PERIOD = 14
ADX_PERIOD = 14
RSI_PERIOD = 14
BB_PERIOD, BB_DEV = 20, 2.0
SD_PERIOD = 20
VOL_MA_PERIOD = 50             # moving average of SD / ATR used for "below average" / "expansion"
REGIME_TF = "M5"               # timeframe the regime agent classifies on (M1 or M5)
RANGE_TF, RANGE_BARS = "M5", 20        # structural Range High / Low
BRACKET_TF, BRACKET_BARS = "M1", 15    # micro range used to place the OCO bracket
SWING_K = 2                    # fractal strength for swing highs / lows
SPREAD_AVG_SEC = 30

# ============================ STEP 2: REGIME CLASSIFIER ============================
REGIME_MODE = "RULES"          # "RULES" | "LLM" (LLM falls back to RULES if slower than LLM_TIMEOUT_SEC or invalid)
QUIET_ADX_MAX = 20.0
CHOPPY_ADX_MAX = 22.0
CHOPPY_ATR_SPIKE = 1.3         # ATR / ATR-MA50 above this = spiking
CHOPPY_WICK_RATIO = 0.5        # average wick share of candle range (last 10 bars)
CHOPPY_OVERLAP = 0.6           # share of bars overlapping the previous bar by >= 50%
TREND_ADX_MIN = 25.0
TREND_DI_SEP = 10.0
BREAKOUT_SD_EXP = 1.5          # SD / SD-MA50 above this = expansion
MIN_CONFIDENCE = 0.55          # router stands by below this confidence
UNDEFINED_ACTION = "STANDBY"   # what to do when no regime rule fully matches

# ============================ STEP 3: NEWS & SPREAD SENTINEL (GMT+3) ============================
ROLLOVER_START_GMT3, ROLLOVER_END_GMT3 = "23:50", "01:15"
NEWS_MINS_BEFORE, NEWS_MINS_AFTER = 5, 10
NEWS_GLOBAL = False            # add-on: True = all currencies
NEWS_CURRENCIES = "USD"        # add-on: currency list
NEWS_FREEZE_SPREAD_USD = 0.50  # inside news window: spread above this -> HARD_FREEZE
NEWS_WIDE_MAX_SPREAD_USD = 0.80  # otherwise NEWS_WIDE_BRACKET with this spread ceiling
NEWS_MODE = "AUTO"             # "AUTO" (spread decides) | "FREEZE" (always freeze) | "WIDE" (always wide if spread ok)
NEWS_KEYWORDS = []             # optional extra filter e.g. ["CPI","Non-Farm","FOMC","PPI","Powell","Fed"] (empty = all high impact)
NEWS_LIVE_CSV = "SRK_News_Live.csv"       # written every 30 min by the panel EA into Common\Files
USE_FF_CALENDAR = True         # also read the public ForexFactory weekly JSON (internet needed)
FF_URL = "https://nfs.faireconomy.media/ff_calendar_thisweek.json"
MANUAL_NEWS_GMT3 = []          # e.g. ["2026-12-18 16:30"] (GMT+3) - added to the calendar
MAX_SPREAD_QUIET = 25          # points
MAX_SPREAD_TREND = 35          # points (SMOOTH_TREND and VOLATILE_BREAKOUT)
MAX_SPREAD_CHOPPY = 0          # points (0 = never trade)

# ============================ STEP 4: STRATEGY ROUTER ============================
ROUTER_MODE = "RULES"          # "RULES" | "LLM" (hard rules are re-applied after the LLM)
QUIET_STRATEGY = "BOUNDED_GRID"   # "BOUNDED_GRID" | "MEAN_REVERSION_FADE"
STRICT_TIME_WINDOWS = False    # True = grid only in the Asia window, OCO only in London/NY windows
ASIA_WINDOW_GMT3 = ("03:00", "10:00")
BREAKOUT_WINDOWS_GMT3 = [("10:00", "12:00"), ("15:30", "20:00")]
WINDOW_CONF_BONUS = 0.10
PRE_LONDON_CLEANUP_GMT3 = "09:45"   # close grid / mean-reversion trades before London open ("" = off)
COOLDOWN_STOPS = 3             # consecutive stop-outs in VOLATILE_BREAKOUT ...
COOLDOWN_MIN = 15              # ... pause the breakout strategy for this many minutes

# ============================ STEP 5: PARAMETER TUNER ============================
SPREAD_MULT_OFFSET = 4.0       # offset >= spread x 4
SPREAD_MULT_SL = 6.0           # SL >= spread x 6
SL_ATR = 1.5
# Bounded grid / mean reversion
GRID_STEP_ATR = 1.2
GRID_MAX_LEVELS = 3
GRID_TP_MODE = "MIDPOINT"      # "MIDPOINT" (range middle) | "ATR"
GRID_TP_ATR = 1.5
GRID_BASKET_TP_ATR = 0.5       # ATR mode: basket TP = average +/- this x ATR after the 2nd leg
GRID_HARD_SL_ATR = 1.5         # hard SL beyond the last grid level (keeps SL >= 1.5 ATR)
BASKET_SL_USD = 12.0
QUIET_EXPIRY_MIN = 15
# OCO bracket breakout
BRK_OFFSET_ATR = 0.75
BRK_TP_ATR = 3.0
BRK_EXPIRY_MIN = 10
# Trend pullback
TREND_PULLBACK_ATR = 0.5       # price came within this x ATR of the BB middle (pullback)
TREND_TP_ATR = 3.0             # safety TP (trailing does the real work)
TREND_EXPIRY_MIN = 10
# News wide bracket
NEWS_OFFSET_POINTS = 450
NEWS_SL_POINTS = 500
NEWS_TP_POINTS = 1000
NEWS_EXPIRY_MIN = 5
# Trailing (OCO, trend, news)
BE_TRIGGER_ATR = 1.0
BE_OFFSET_POINTS = 5
TRAIL_ATR = 1.5

# ============================ LOTS & GRID ADD-ON ============================
FIXED_LOT = 0.01
MAX_LOT = 1.00
GRID_LOT_MODE = "FIXED"        # "FIXED" | "LINEAR" | "MARTINGALE" | "FIBONACCI" | "LINEAR_MARTINGALE" | "LINEAR_FIBONACCI"
GRID_LOT_INC = 0.01            # linear step
GRID_MULT = 1.5                # martingale multiplier
GRID_LINEAR_LEGS = 2           # linear legs before martingale / fibonacci switch
PAIR_CLOSE = False             # floating-loss pair close (best + worst leg) - default off
PAIR_CLOSE_PROFIT_USD = 0.50

# ============================ STEP 6: RISK OFFICER ============================
MAX_DAILY_LOSS_USD = 20.0
MAX_DAILY_LOSS_PCT = 3.0
MAX_POSITIONS = 3
MAX_POSITIONS_BREAKOUT = 1
MIN_MARGIN_LEVEL = 500.0
REQUIRE_HEDGING = True

# ============================ STANDARD ADD-ONS ============================
FRIDAY_STOP = True             # no new entries on Friday after this server hour
FRIDAY_STOP_HOUR = 20
USE_CME_HOLIDAYS = True        # 2026-2036, auto computed
USE_BUY_SEED_TIME = False      # server time window for new BUY entries
BUY_SEED_START, BUY_SEED_END = "00:00", "23:59"
USE_SELL_SEED_TIME = False
SELL_SEED_START, SELL_SEED_END = "00:00", "23:59"
# Trading sessions (GMT times, winter). Panel buttons can switch them live.
USE_SESSIONS = False           # session filter for new entries (on top of the regime logic)
TRADE_OUTSIDE_SESSIONS = False
SESSION_OVERLAP_RULE = "HIGHEST"   # lot when sessions overlap: "HIGHEST" | "LOWEST" | "FIRST"
USE_SESSION_LOTS = False       # True = use the session lot instead of FIXED_LOT
SESSIONS = {
    "SYDNEY":  {"on": False, "start": "22:00", "end": "07:00", "lot": 0.01},
    "TOKYO":   {"on": True,  "start": "00:00", "end": "09:00", "lot": 0.01},
    "LONDON":  {"on": True,  "start": "08:00", "end": "17:00", "lot": 0.01},
    "NEWYORK": {"on": True,  "start": "13:00", "end": "22:00", "lot": 0.01},
    "OVERLAP": {"on": False, "start": "13:00", "end": "17:00", "lot": 0.01},
}

# ============================ LLM (optional) ============================
LLM_PROVIDER = "ANTHROPIC"     # "ANTHROPIC" | "OPENAI"
LLM_MODEL_ANTHROPIC = "claude-haiku-5-5"
LLM_MODEL_OPENAI = "gpt-4o-mini"
LLM_TIMEOUT_SEC = 1.5          # slower than this -> deterministic rules are used
# API keys are read ONLY from environment variables ANTHROPIC_API_KEY / OPENAI_API_KEY. Never write keys in this file.

# ============================ AUDITOR / FILES ============================
RUNTIME_DIR = "runtime"        # journal + logs (and panel files when MT5 is not available)
DB_FILE = "srk_agents_journal.sqlite"
TRADES_CSV = "srk_agents_trades.csv"
DECISIONS_CSV = "srk_agents_decisions.csv"
PANEL_FILE = "srk_agents_panel.txt"       # Common\Files: read by the SRK_Agents_Panel EA
CONTROL_FILE = "srk_agents_control.txt"   # Common\Files: written by the panel buttons
SUMMARY_EVERY_MIN = 60

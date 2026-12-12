"""Strongly typed messages passed between the 8 agents (Pydantic v2)."""
from __future__ import annotations
from enum import Enum
from typing import List, Optional
from pydantic import BaseModel, Field


class Regime(str, Enum):
    QUIET_RANGE = "QUIET_RANGE"
    CHOPPY_WHIPSAW = "CHOPPY_WHIPSAW"
    SMOOTH_TREND = "SMOOTH_TREND"
    VOLATILE_BREAKOUT = "VOLATILE_BREAKOUT"
    UNDEFINED = "UNDEFINED"


class Bias(str, Enum):
    BULLISH = "BULLISH"
    BEARISH = "BEARISH"
    NEUTRAL = "NEUTRAL"


class EnvState(str, Enum):
    SAFE_TO_TRADE = "SAFE_TO_TRADE"
    NEWS_WIDE_BRACKET = "NEWS_WIDE_BRACKET"
    HARD_FREEZE = "HARD_FREEZE"


class Strategy(str, Enum):
    NO_TRADE_STANDBY = "NO_TRADE_STANDBY"
    MEAN_REVERSION_FADE = "MEAN_REVERSION_FADE"
    BOUNDED_GRID = "BOUNDED_GRID"
    TREND_PULLBACK_TRAILING = "TREND_PULLBACK_TRAILING"
    OCO_BRACKET_BREAKOUT = "OCO_BRACKET_BREAKOUT"
    NEWS_WIDE_BRACKET = "NEWS_WIDE_BRACKET"


# short codes used in order comments (MT5 comment limit is 31 chars)
STRAT_CODE = {
    Strategy.MEAN_REVERSION_FADE: "MR", Strategy.BOUNDED_GRID: "GR", Strategy.TREND_PULLBACK_TRAILING: "TP",
    Strategy.OCO_BRACKET_BREAKOUT: "BO", Strategy.NEWS_WIDE_BRACKET: "NW",
}
CODE_STRAT = {v: k for k, v in STRAT_CODE.items()}


class Side(str, Enum):
    BUY = "BUY"
    SELL = "SELL"
    BOTH_OCO = "BOTH_OCO"
    BOTH = "BOTH"        # independent buy + sell legs (grid / fade at both range extremes)
    NONE = "NONE"


class OrderKind(str, Enum):
    BUY_STOP = "BUY_STOP"
    SELL_STOP = "SELL_STOP"
    BUY_LIMIT = "BUY_LIMIT"
    SELL_LIMIT = "SELL_LIMIT"


class Verdict(str, Enum):
    APPROVED = "APPROVED"
    VETOED = "VETOED"


# ---------------- Step 1 ----------------
class IndicatorSet(BaseModel):
    tf: str
    close: float
    atr: float
    atr_ma: float
    adx: float
    plus_di: float
    minus_di: float
    rsi: float
    bb_upper: float
    bb_mid: float
    bb_lower: float
    sd: float
    sd_ma: float
    atr_rising: bool


class PriceZone(BaseModel):
    kind: str            # "OB" or "FVG"
    side: Bias
    top: float
    bottom: float
    time: int


class LiquiditySweep(BaseModel):
    side: Bias           # BEARISH = swept a high and closed back below
    level: float
    time: int


class ChartSnapshot(BaseModel):
    symbol: str
    server_time: int
    gmt3_time: str
    bid: float
    ask: float
    point: float = Field(description="price of 1 gold point ($0.01)")
    digits: int
    spread_points: float
    spread_avg_30s_points: float
    m1: IndicatorSet
    m5: IndicatorSet
    m15: IndicatorSet
    range_high: float
    range_low: float
    bracket_high: float
    bracket_low: float
    session_name: str
    session_high: float
    session_low: float
    structure_up: bool
    structure_down: bool
    last_swing_high: float
    last_swing_low: float
    sweeps: List[LiquiditySweep] = []
    zones: List[PriceZone] = []
    candle_velocity_pts_min: float
    wick_ratio: float
    overlap_ratio: float
    m1_last_high3: float
    m1_last_low3: float


# ---------------- Step 2 ----------------
class RegimeReport(BaseModel):
    regime: Regime
    bias: Bias
    confidence: float = Field(ge=0.0, le=1.0)
    reasoning: str
    source: str = "RULES"
    latency_ms: int = 0


# ---------------- Step 3 ----------------
class EnvironmentStatus(BaseModel):
    status: EnvState
    reason: str
    max_allowed_spread_points: float
    spread_points: float
    next_news: str = "-"
    minutes_to_news: Optional[float] = None
    allow_buy: bool = True
    allow_sell: bool = True
    entry_blocks: List[str] = []
    session_lot: Optional[float] = None
    lockout: bool = False


# ---------------- Step 4 ----------------
class StrategyDirective(BaseModel):
    strategy: Strategy
    side: Side
    close_strategies: List[Strategy] = []
    delete_pendings: bool = False
    reason: str
    source: str = "RULES"
    cooldown_until: int = 0


# ---------------- Step 5 ----------------
class OrderPlan(BaseModel):
    kind: OrderKind
    entry_price: float
    sl_price: float
    tp_price: float
    lot_size: float
    expiry_timestamp: int
    comment: str
    level: int = 1


class TradeBlueprint(BaseModel):
    strategy: Strategy
    regime: Regime
    orders: List[OrderPlan]
    oco: bool = False
    atr: float
    spread_points: float
    trailing: bool = False
    be_trigger: float = 0.0          # price distance
    be_offset: float = 0.0           # price distance
    trailing_start: float = 0.0      # price distance from entry where trailing starts
    trailing_step: float = 0.0       # trailing distance behind the peak
    basket_sl_usd: float = 0.0
    grid_basket_tp_dist: float = 0.0
    notes: str = ""


# ---------------- Step 6 ----------------
class RiskVerdict(BaseModel):
    verdict: Verdict
    reasons: List[str]
    emergency_flatten: bool = False
    daily_pnl: float = 0.0


# ---------------- Step 7 / 8 ----------------
class TradeRecord(BaseModel):
    ticket: int
    side: str
    strategy: str
    regime: str
    lot: float
    requested_price: float
    entry_price: float
    exit_price: float
    open_time: int
    close_time: int
    spread_at_entry_points: float
    slippage_points: float
    mae_usd: float
    net_pnl: float
    exit_reason: str


class AuditorAlert(BaseModel):
    strategy: Strategy
    cooldown_until: int
    reason: str

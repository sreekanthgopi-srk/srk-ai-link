//+------------------------------------------------------------------+
//|  SRK_Gold_LTF_TrendGrid_EA.mq5  (lower-timeframe version)       |
//|  ONE EA, TWO ENGINES for XAUUSD:                                 |
//|  1) TREND ENGINE (H1): ADX >= 20 rising, Choppiness <= 50,        |
//|     ATR >= its 240-bar median, +DI/-DI direction confirmed by     |
//|     EMA60 > EMA240 (sell mirror). Market entry, SL 1.5 ATR,       |
//|     TRAILING SL: after +1R the stop follows the best price at     |
//|     2 ATR (updated on each closed H1 candle). Time exit 120 H1.   |
//|     Tested gold H1 Oct 2025 - Dec 2026: 131 trades, +0.24R/trade, |
//|     PF 1.47, +0.14R without the top 2% trades, 3 of 4 quarters +. |
//|     M15 trend tested: profit came from rare outliers - not used.  |
//|  2) RANGE ENGINE (M15): grid only in RANGE markets, EMA50 stretch |
//|     + RSI seed, LINEAR 1-2-3-4, gap 1.5 ATR, basket TP avg +      |
//|     0.5 ATR, hard SL 1.5 ATR after stage 4, closes on TREND.      |
//|     Tested gold M15 Jul - Dec 2026: +199 units, both halves +.    |
//|  Engines run independently (blocking grid during H4 trend was     |
//|  tested and LOWERED results); shared daily-loss + DD lock.        |
//|  SRK standard add-ons + real-tick guard + Live AI Link.           |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "Gold lower-timeframe hybrid: H1 trend engine with trailing SL + M15 range grid engine. Shared daily loss / DD lock. Standard add-ons."
#property description "Backtest: Modelling = Every tick based on real ticks."

#include <Trade\Trade.mqh>

enum ENUM_AI_SOURCE
  {
   AISRC_LOCAL_THEN_URL = 0, // VPS local file first, GitHub as backup
   AISRC_LOCAL          = 1, // VPS local file only
   AISRC_URL            = 2  // GitHub file only
  };

enum ENUM_GLOT
  {
   GLOT_AUTO  = 0, // AUTO: full worst-case basket = risk % of equity
   GLOT_FIXED = 1  // FIXED: seed lot = InpBaseLot (or session lots)
  };

input group "===== Range Grid Entry (tested defaults) ====="
input ENUM_TIMEFRAMES InpTF      = PERIOD_M15; // Strategy timeframe (tested)
input int    InpEMAPeriod       = 50;    // Mean: EMA period
input double InpStretchATR      = 1.5;  // Seed when close is >= this x ATR away from the EMA (tested)
input int    InpRSIPeriod       = 14;    // RSI period
input double InpRSIBuy          = 45;    // Buy seed: RSI <= (tested)
input double InpRSISell         = 55;    // Sell seed: RSI >= (tested)
input bool   InpUseBuys         = true;  // Allow buy baskets
input bool   InpUseSells        = true;  // Allow sell baskets
input bool   InpCloseOnTrend    = true;  // Close the basket when the market turns TREND

input group "===== Lot / Risk ====="
input ENUM_GLOT InpGLotMode     = GLOT_AUTO; // Lot mode
input double InpWorstRiskPct    = 2.0;   // AUTO: max loss of a FULL worst-case basket (% of equity)
input double InpMaxLot          = 5.0;   // Max lot per position
input double InpDailyLossPct    = 3.0;   // Daily loss stop % (0 = off)
input double InpMaxDDPct        = 15.0;  // Max drawdown lock % from equity peak (0 = off)
input bool   InpResetDDLock     = false; // Set true once to reset the drawdown lock

enum ENUM_LOT_MODE
  {
   LOT_MARTI     = 0, // Martingale (base x mult^stage)
   LOT_FIB       = 1, // Fibonacci series (base x 1,1,2,3,5,8...)
   LOT_LINEAR    = 2, // Linear (base + add x stage)
   LOT_LIN_MARTI = 3, // Linear + Martingale (linear N stages, then x mult)
   LOT_LIN_FIB   = 4, // Linear + Fibonacci (linear N stages, then Fib growth)
   LOT_FIXED     = 5  // Fixed
  };

enum ENUM_GAP_UNIT
  {
   GAPU_ATR  = 0, // ATR multiple (works for gold and BTC)
   GAPU_PIPS = 1  // Pips
  };

enum ENUM_GAP_MODE
  {
   GAP_FIXED  = 0, // Fixed
   GAP_LINEAR = 1, // Linear (base + add x stage)
   GAP_MARTI  = 2, // Martingale (base x mult^stage)
   GAP_FIB    = 3  // Fibonacci (base x 1,1,2,3,5...)
  };

enum ENUM_BASKET_TP
  {
   BTP_AVG_ATR  = 0, // Avg price + ATR multiple
   BTP_PER_LOT  = 1, // Money per 0.01 lot (per-lot profit)
   BTP_AVG_PIPS = 2  // Avg price + pips
  };

enum ENUM_GMT_MODE
  {
   GMT_AUTO   = 0, // Auto (live: server - GMT; tester uses manual)
   GMT_MANUAL = 1  // Manual offset below
  };

enum ENUM_OVERLAP
  {
   OVL_HIGHEST = 0, // Overlap: use highest session lot
   OVL_LOWEST  = 1  // Overlap: use lowest session lot
  };

input group "===== Grid (standard add-on: Linear+Marti / Linear+Fib / Linear / Fib / Marti) ====="
input bool           InpUseGrid       = true;          // Grid ON (this EA is a grid EA)
input ENUM_LOT_MODE  InpLotMode       = LOT_LINEAR;    // Lot mode (tested: LINEAR 1-2-3-4)
input double         InpBaseLot       = 0.01;          // Seed lot in FIXED lot mode (AUTO mode sizes it from risk)
input double         InpLotAdd        = 0.01;          // Linear: lot added per stage
input double         InpMartiMult     = 1.5;           // Martingale multiplier
input int            InpLinearStages  = 3;             // Combos: linear stages first (tested 3: lots 1-2-3 then x1.5)
input int            InpMaxStages     = 4;             // Max stages incl. seed (tested best 4)
input ENUM_GAP_UNIT  InpGapUnit       = GAPU_ATR;      // Gap unit
input ENUM_GAP_MODE  InpGapMode       = GAP_FIXED;     // Gap growth mode
input double         InpGapBase       = 1.5;           // Base gap (ATR multiple) - tested 1.5 ATR
input double         InpGapAdd        = 0.25;          // Linear gap: added per stage (same unit)
input double         InpGapMult       = 1.2;           // Martingale gap multiplier
input bool           InpGridAddsRegime= true;          // Grid adds only while the regime is this bot's regime

input group "===== Basket TP / Protection ====="
input ENUM_BASKET_TP InpBasketTP        = BTP_AVG_ATR; // Basket TP mode (from stage 2)
input double         InpBasketTPATR     = 0.5;         // Avg + ATR multiple (tested)
input double         InpMoneyPer001     = 1.0;         // Per-lot TP: money per 0.01 lot
input double         InpBasketTPPips    = 15;          // Avg + pips TP
input bool           InpUsePairClose    = false;       // Pair close: Best + Worst (floating loss pair profit)
input double         InpPairPer001      = 0.5;         // Pair close: min net profit per 0.01 lot of the pair
input int            InpPairMinTrades   = 3;           // Pair close: only when basket has >= N trades
input double         InpLastStageSLATR  = 1.5;         // SL beyond last stage (x ATR, 0 = off) - tested 1.5
input bool           InpUseEquityStop   = true;        // Basket equity stop
input double         InpEquityStopPct   = 5;           // Equity stop (% of balance) - backstop
input bool           InpStopAddsSessEnd = false;       // Stop grid adds when the seed's session ends
input bool           InpCloseAtSessEnd  = false;       // Close basket when the seed's session ends

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter (+ session seed lots in grid mode)
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs (Exness 0, VT Markets 2/3)
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap
input bool          InpTradeOutside    = false;       // Allow new trades outside all sessions
input bool          InpSydOn    = false;   // Sydney: enable
input string        InpSydStart = "22:00"; // Sydney start (GMT)
input string        InpSydEnd   = "07:00"; // Sydney end (GMT)
input double        InpSydLot   = 0.01;    // Sydney seed lot (grid)
input bool          InpTokOn    = true;    // Tokyo: enable
input string        InpTokStart = "00:00"; // Tokyo start (GMT)
input string        InpTokEnd   = "09:00"; // Tokyo end (GMT)
input double        InpTokLot   = 0.01;    // Tokyo seed lot (grid)
input bool          InpLonOn    = true;    // London: enable
input string        InpLonStart = "08:00"; // London start (GMT, winter; summer 07:00)
input string        InpLonEnd   = "17:00"; // London end (GMT, winter; summer 16:00)
input double        InpLonLot   = 0.01;    // London seed lot (grid)
input bool          InpNYOn     = true;    // New York: enable
input string        InpNYStart  = "13:00"; // New York start (GMT, winter; summer 12:00)
input string        InpNYEnd    = "22:00"; // New York end (GMT, winter; summer 21:00)
input double        InpNYLot    = 0.01;    // New York seed lot (grid)
input bool          InpOvlOn    = false;   // London/NY overlap: own lot
input string        InpOvlStart = "13:00"; // Overlap start (GMT)
input string        InpOvlEnd   = "17:00"; // Overlap end (GMT)
input double        InpOvlLot   = 0.01;    // Overlap seed lot (grid)

input group "===== Market Regime (same settings in Trend Core & Range Core) ====="
input bool   InpUseRegime     = true;      // Use market regime gate
input ENUM_TIMEFRAMES InpRegTF = PERIOD_M15; // Regime timeframe (RANGE = grid allowed; tested M15)
input int    InpRegADXPeriod  = 14;        // ADX period
input double InpRegTrendADX   = 25;        // TREND: ADX >=
input double InpRegRangeADX   = 20;        // RANGE (choppy): ADX <=
input int    InpRegChopPeriod = 14;        // Choppiness Index period
input double InpRegTrendChop  = 45;        // TREND helper: CHOP <=
input double InpRegRangeChop  = 55;        // RANGE helper: CHOP >=
input int    InpRegEMAPeriod  = 50;        // EMA period for slope
input int    InpRegSlopeBars  = 5;         // EMA slope over N candles
input double InpRegTrendSlope = 0.30;      // TREND helper: |EMA slope| >= x ATR
input double InpRegRangeSlope = 0.20;      // RANGE helper: |EMA slope| <= x ATR
input int    InpRegConfirm    = 2;         // Closed candles the regime must hold

input group "===== Live AI Link (AI analysis -> EA) ====="
input bool   InpUseAILink       = true;  // Use Live AI Link (live only, ignored in backtest)
input ENUM_AI_SOURCE InpAISource = AISRC_LOCAL_THEN_URL; // Source: VPS file first, GitHub as backup
input string InpAILocalFile     = "srk_signals.json"; // VPS file in Common\Files (written every minute by srk_ai_live.py)
input int    InpAILocalMaxAgeMin= 5;     // VPS file older than this = stale -> use GitHub / own regime
input string InpAILinkURL       = "https://raw.githubusercontent.com/sreekanthgopi-srk/srk-ai-link/main/signals.json"; // GitHub file (hourly) - empty = off
input string InpAILinkToken     = "";    // Private repo only: GitHub token (stays on your PC)
input int    InpAILinkPollMin   = 5;     // Read the GitHub file every N minutes
input int    InpAILinkMaxAgeMin = 180;   // GitHub file older than this = stale
input bool   InpAILinkMode      = false; // Obey AI mode (off: grid uses its own tested regime; AI risk multiplier still used)
input bool   InpAILinkSides     = true;  // Obey AI buy / sell permission
input bool   InpAILinkRisk      = true;  // Obey AI risk multiplier (0 - 2x)

input group "===== TREND ENGINE (H4, trailing SL - tested defaults) ====="
input bool   InpUseTrendEngine = true;      // Use trend engine
input ENUM_TIMEFRAMES InpTTF   = PERIOD_H1; // Trend timeframe (LTF version: H1 tested; M15 relied on rare outliers)
input double InpTADXMin        = 20;        // ADX (Wilder 14) minimum
input int    InpTADXRise       = 3;         // ADX must be higher than N candles ago (0 = off)
input double InpTChopMax       = 50;        // Choppiness (14) maximum
input double InpTVolMult       = 1.0;       // ATR(14) >= this x its 240-candle median
input bool   InpTTrendFilter   = true;      // Trend filter: close > EMA fast > EMA slow (sell mirror)
input int    InpTEMAFast       = 60;        // Trend filter fast EMA
input int    InpTEMASlow       = 240;       // Trend filter slow EMA
input double InpTSLATR         = 1.5;       // Initial stop loss (x ATR)
input double InpTTrailATR      = 2.0;       // Trailing stop distance from best price (x ATR, H1 tested 2.0)
input double InpTTrailStartR   = 1.0;       // Start trailing after +R
input double InpTBEAtR         = 0;         // Move SL to break-even at +R (0 = off, tested no gain)
input double InpTSafetyTPR     = 0;         // Safety TP in R (0 = none, exit by trailing SL)
input int    InpTMaxHold       = 120;       // Time exit after N trend candles (0 = off, H1: 120 = 5 days)
input double InpTRiskPct       = 0.5;       // Risk % of balance per trend trade
input bool   InpTUseSessions   = false;     // Trend engine obeys session filter (H4: off)
input int    InpTMagicOffset   = 10;        // Trend magic = grid magic + this

input group "===== General ====="
input long   InpMagicBase = 2026121900; // Grid magic base (gold = base, BTC = base + 1, others = base + 2)
input string InpComment   = "SRKGL";    // Order comment (grid; trend adds T)
input bool   InpRequireRealTicks = true; // Backtest: stop if 1m OHLC / Open prices (use real ticks)
input int    InpSlippage  = 50;         // Max slippage (points)
input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy order time window
input string InpBuySeedStart    = "00:00"; // Buy start (HH:MM)
input string InpBuySeedEnd      = "23:59"; // Buy end (HH:MM)
input bool   InpUseSellSeedTime = false;   // Use sell order time window
input string InpSellSeedStart   = "00:00"; // Sell start (HH:MM)
input string InpSellSeedEnd     = "23:59"; // Sell end (HH:MM)
input bool   InpFridayStop      = false;   // Friday: no new orders after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = false;   // No new orders on CME holidays
input bool   InpUseNews         = true;    // News filter: no new orders around high-impact news
input bool   InpNewsGlobal      = false;   // Global (all currencies)
input string InpNewsCurrencies  = "USD";   // Currencies (comma list)
input int    InpNewsBeforeMin   = 30;      // Minutes before news
input int    InpNewsAfterMin    = 30;      // Minutes after news
input string InpNewsCSV         = "SRK_News_History.csv"; // Backtest file (Common\Files)

input group "===== Dashboard & Lines ====="
input bool  InpShowDash  = true;        // Show dashboard
input int   InpDashX     = 10;          // Dashboard X
input int   InpDashY     = 25;          // Dashboard Y
input color InpDashBg    = C'18,22,30'; // Dashboard background
input color InpBuyTPClr  = clrLime;     // Buy lines
input color InpSellTPClr = clrTomato;   // Sell lines
input color InpBEClr     = clrGold;     // Runner SL line

//+------------------------------------------------------------------+
//| Shared core: globals, add-ons, trading helpers, drawing          |
//+------------------------------------------------------------------+
CTrade   trade;
long     gMagic = 0;
string   PFX = "SRKER_";
double   gPip = 0.1;
ENUM_ORDER_TYPE_FILLING gFill = ORDER_FILLING_FOK;
bool     gTester = false, gDraw = true;
datetime gLastBar = 0;
string   gSeedState = "OK", gLastSignal = "-";

// news
datetime gNT[];
string   gNC[], gNTitle[];
datetime gLastNewsLoad = 0, gLastNewsCheck = 0, gNextNewsT = 0;
bool     gNewsBlock = false;
string   gNextNewsTitle = "";

//--- candle access
double O(int s) { return iOpen(_Symbol, InpTF, s); }
double H(int s) { return iHigh(_Symbol, InpTF, s); }
double L(int s) { return iLow(_Symbol, InpTF, s); }
double C(int s) { return iClose(_Symbol, InpTF, s); }
bool   IsBull(int s) { return C(s) > O(s); }
bool   IsBear(int s) { return C(s) < O(s); }

//--- utility / auto digits
double PipSize()
  {
   string s = _Symbol;
   StringToUpper(s);
   if(StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0)   return 0.1;
   if(StringFind(s, "XAG") >= 0 || StringFind(s, "SILVER") >= 0) return 0.01;
   if(StringFind(s, "BTC") >= 0 || StringFind(s, "ETH") >= 0)    return 1.0;
   if(_Digits == 3 || _Digits == 5) return _Point * 10.0;
   return _Point;
  }

ENUM_ORDER_TYPE_FILLING GetFilling()
  {
   long fm = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fm & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK) return ORDER_FILLING_FOK;
   if((fm & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC) return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
  }

int HM(string s)
  {
   string p[];
   if(StringSplit(s, ':', p) < 2) return 0;
   return (int)StringToInteger(p[0]) * 60 + (int)StringToInteger(p[1]);
  }

bool InWindow(datetime t, string st, string en)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   int m = d.hour * 60 + d.min, a = HM(st), b = HM(en);
   if(a <= b) return (m >= a && m < b);
   return (m >= a || m < b);
  }

double NormLotRaw(double lot, double maxLot)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(maxLot > 0 && lot > maxLot) lot = maxLot;
   if(step > 0) lot = MathFloor(lot / step + 1e-9) * step;
   if(lot < mn) lot = mn;
   if(lot > mx) lot = mx;
   int ld = (step >= 1.0) ? 0 : (int)MathCeil(-MathLog10(step) - 1e-9);
   return NormalizeDouble(lot, ld);
  }

//+------------------------------------------------------------------+
//| CME holidays 2026-2036                                           |
//+------------------------------------------------------------------+
datetime MkDate(int y, int m, int d)
  {
   MqlDateTime s;
   ZeroMemory(s);
   s.year = y; s.mon = m; s.day = d;
   return StructToTime(s);
  }

int DOW(int y, int m, int d)
  {
   MqlDateTime o;
   TimeToStruct(MkDate(y, m, d), o);
   return o.day_of_week;
  }

int DaysInMonth(int y, int m)
  {
   int dm[12] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
   if(m == 2 && ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0)) return 29;
   return dm[m - 1];
  }

int NthDow(int y, int m, int dow, int n) { int f = DOW(y, m, 1); return 1 + ((dow - f + 7) % 7) + (n - 1) * 7; }
int LastDow(int y, int m, int dow)        { int dim = DaysInMonth(y, m); int l = DOW(y, m, dim); return dim - ((l - dow + 7) % 7); }

datetime Observed(int y, int m, int d, bool satToFri)
  {
   datetime t = MkDate(y, m, d);
   int w = DOW(y, m, d);
   if(w == 6 && satToFri) t -= 86400;
   if(w == 0) t += 86400;
   return t;
  }

datetime GoodFriday(int y)
  {
   int a = y % 19, b = y / 100, c = y % 100, dd = b / 4, e = b % 4, f = (b + 8) / 25;
   int g = (b - f + 1) / 3, h = (19 * a + b - dd - g + 15) % 30, i = c / 4, k = c % 4;
   int l = (32 + 2 * e + 2 * i - h - k) % 7, mm = (a + 11 * h + 22 * l) / 451;
   int mon = (h + l - 7 * mm + 114) / 31, day = ((h + l - 7 * mm + 114) % 31) + 1;
   return MkDate(y, mon, day) - 2 * 86400;
  }

bool IsCMEHoliday(datetime now)
  {
   MqlDateTime d;
   TimeToStruct(now, d);
   int y = d.year;
   if(y < 2026 || y > 2036) return false;
   long today = (long)(now / 86400);
   datetime h[10];
   h[0] = Observed(y, 1, 1, false);
   h[1] = MkDate(y, 1, NthDow(y, 1, 1, 3));
   h[2] = MkDate(y, 2, NthDow(y, 2, 1, 3));
   h[3] = GoodFriday(y);
   h[4] = MkDate(y, 5, LastDow(y, 5, 1));
   h[5] = Observed(y, 6, 19, true);
   h[6] = Observed(y, 7, 4, true);
   h[7] = MkDate(y, 9, NthDow(y, 9, 1, 1));
   h[8] = MkDate(y, 11, NthDow(y, 11, 4, 4));
   h[9] = Observed(y, 12, 25, true);
   for(int i = 0; i < 10; i++)
      if((long)(h[i] / 86400) == today) return true;
   return false;
  }

//+------------------------------------------------------------------+
//| News (live calendar / backtest CSV)                              |
//+------------------------------------------------------------------+
void AddNews(datetime t, string cur, string title)
  {
   int n = ArraySize(gNT);
   ArrayResize(gNT, n + 1); ArrayResize(gNC, n + 1); ArrayResize(gNTitle, n + 1);
   gNT[n] = t; gNC[n] = cur; gNTitle[n] = title;
  }

void ClearNews() { ArrayResize(gNT, 0); ArrayResize(gNC, 0); ArrayResize(gNTitle, 0); }

void LoadNewsLive()
  {
   ClearNews();
   MqlCalendarValue vals[];
   int n = CalendarValueHistory(vals, TimeCurrent() - 86400, TimeCurrent() + 7 * 86400, NULL, NULL);
   for(int i = 0; i < n; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev)) continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
      MqlCalendarCountry c;
      if(!CalendarCountryById(ev.country_id, c)) continue;
      AddNews(vals[i].time, c.currency, ev.name);
     }
   gLastNewsLoad = TimeCurrent();
  }

void LoadNewsCSV()
  {
   ClearNews();
   int h = FileOpen(InpNewsCSV, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE) { Print("News CSV not found in Common\\Files: ", InpNewsCSV); return; }
   while(!FileIsEnding(h))
     {
      string line = FileReadString(h);
      StringTrimLeft(line); StringTrimRight(line);
      if(line == "") continue;
      string f[];
      int n = StringSplit(line, ',', f);
      if(n < 2) n = StringSplit(line, ';', f);
      if(n < 2) continue;
      datetime t = StringToTime(f[0]);
      if(t <= 0) continue;
      string cur = f[1];
      StringTrimLeft(cur); StringTrimRight(cur); StringToUpper(cur);
      if(n >= 3)
        {
         string imp = f[2];
         StringTrimLeft(imp); StringTrimRight(imp); StringToUpper(imp);
         if(imp == "LOW" || imp == "MEDIUM" || imp == "MODERATE" || imp == "1" || imp == "2") continue;
        }
      AddNews(t, cur, (n >= 4) ? f[3] : "");
     }
   FileClose(h);
   Print("News CSV loaded: ", ArraySize(gNT), " events");
  }

bool CurMatch(string cur)
  {
   if(InpNewsGlobal) return true;
   string list = InpNewsCurrencies;
   StringReplace(list, " ", "");
   StringToUpper(list);
   string c = cur;
   StringToUpper(c);
   return StringFind("," + list + ",", "," + c + ",") >= 0;
  }

void UpdateNews(datetime now)
  {
   if(!InpUseNews) { gNewsBlock = false; return; }
   if(gLastNewsCheck != 0 && now - gLastNewsCheck < 30) return;
   gLastNewsCheck = now;
   gNewsBlock = false; gNextNewsT = 0; gNextNewsTitle = "";
   int n = ArraySize(gNT);
   for(int i = 0; i < n; i++)
     {
      if(!CurMatch(gNC[i])) continue;
      datetime t = gNT[i];
      if(now >= t - InpNewsBeforeMin * 60 && now <= t + InpNewsAfterMin * 60) gNewsBlock = true;
      if(t >= now && (gNextNewsT == 0 || t < gNextNewsT)) { gNextNewsT = t; gNextNewsTitle = gNC[i] + " " + gNTitle[i]; }
     }
  }

//+------------------------------------------------------------------+
//| Seed filters                                                     |
//+------------------------------------------------------------------+
bool SeedAllowedCommon(datetime now, string &why)
  {
   MqlDateTime d;
   TimeToStruct(now, d);
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(InpUseNews && gNewsBlock) { why = "News window"; return false; }
   why = "OK";
   return true;
  }

bool SeedTimeOK(bool isBuy, datetime now)
  {
   if(isBuy  && InpUseBuySeedTime)  return InWindow(now, InpBuySeedStart, InpBuySeedEnd);
   if(!isBuy && InpUseSellSeedTime) return InWindow(now, InpSellSeedStart, InpSellSeedEnd);
   return true;
  }

//+------------------------------------------------------------------+
//| Trading helpers (FOK / IOC / RETURN fallback)                    |
//+------------------------------------------------------------------+
bool RcOK(uint rc) { return (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL); }

bool SendMarket(bool isBuy, double lot, double sl, double tp, string cmt)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_FOK; list[2] = ORDER_FILLING_IOC; list[3] = ORDER_FILLING_RETURN;
   sl = (sl > 0) ? NormalizeDouble(sl, _Digits) : 0;
   tp = (tp > 0) ? NormalizeDouble(tp, _Digits) : 0;
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      double price = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
      bool r = isBuy ? trade.Buy(lot, _Symbol, price, sl, tp, cmt) : trade.Sell(lot, _Symbol, price, sl, tp, cmt);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { gFill = list[i]; trade.SetTypeFilling(gFill); return true; }
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      Print("Market order failed rc=", rc, " ", trade.ResultRetcodeDescription());
      break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

bool SendPending(bool isBuy, double lot, double price, double sl, double tp, string cmt)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_RETURN; list[2] = ORDER_FILLING_FOK; list[3] = ORDER_FILLING_IOC;
   price = NormalizeDouble(price, _Digits);
   sl = (sl > 0) ? NormalizeDouble(sl, _Digits) : 0;
   tp = (tp > 0) ? NormalizeDouble(tp, _Digits) : 0;
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      bool r = isBuy ? trade.BuyStop(lot, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt)
                     : trade.SellStop(lot, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { trade.SetTypeFilling(gFill); return true; }
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      Print("Pending order failed rc=", rc, " ", trade.ResultRetcodeDescription());
      break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

// stop order if price not yet reached, else market (if still before target)
bool PlaceEntry(bool isBuy, double lot, double entry, double sl, double tp, string cmt)
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(isBuy)
     {
      if(entry > ask + lvl) return SendPending(true, lot, entry, sl, tp, cmt);
      if(tp == 0 || ask < tp) return SendMarket(true, lot, sl, tp, cmt);
     }
   else
     {
      if(entry < bid - lvl) return SendPending(false, lot, entry, sl, tp, cmt);
      if(tp == 0 || bid > tp) return SendMarket(false, lot, sl, tp, cmt);
     }
   return false;
  }

bool ClosePos(ulong tk)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_FOK; list[2] = ORDER_FILLING_IOC; list[3] = ORDER_FILLING_RETURN;
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      bool r = trade.PositionClose(tk, InpSlippage);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { gFill = list[i]; trade.SetTypeFilling(gFill); return true; }
      if(rc != TRADE_RETCODE_INVALID_FILL) break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

bool MyPos()
  {
   return (PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == gMagic);
  }

bool MyOrder()
  {
   return (OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == gMagic);
  }

//+------------------------------------------------------------------+
//| Drawing                                                          |
//+------------------------------------------------------------------+
void HL(string name, double price, color clr, int width, ENUM_LINE_STYLE st, string tip)
  {
   if(!gDraw) return;
   string n = PFX + name;
   if(price <= 0) { ObjectDelete(0, n); return; }
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);
     }
   ObjectSetDouble(0, n, OBJPROP_PRICE, price);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, n, OBJPROP_STYLE, st);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);
   ObjectSetString(0, n, OBJPROP_TEXT, tip);
  }

void SigArrow(bool isBuy, datetime t, double price)
  {
   if(!gDraw) return;
   string n = PFX + "SIG_" + IntegerToString((long)t) + (isBuy ? "B" : "S");
   if(ObjectFind(0, n) >= 0) return;
   ObjectCreate(0, n, isBuy ? OBJ_ARROW_BUY : OBJ_ARROW_SELL, 0, t, price);
   ObjectSetInteger(0, n, OBJPROP_COLOR, isBuy ? clrLime : clrRed);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
  }

void Lbl(int row, string txt, color clr)
  {
   string n = PFX + "L" + IntegerToString(row);
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX + 10);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, InpDashY + 8 + row * 17);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
  }

void DashBG(int rows, int width)
  {
   string bg = PFX + "BG";
   if(ObjectFind(0, bg) >= 0) return;
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpDashX);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpDashY);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, rows * 17 + 14);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpDashBg);
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
  }

string Countdown(int secs)
  {
   if(secs < 0) secs = 0;
   int d = secs / 86400, h = (secs % 86400) / 3600, m = (secs % 3600) / 60, s = secs % 60;
   if(d > 0) return StringFormat("%dd %02d:%02d:%02d", d, h, m, s);
   return StringFormat("%02d:%02d:%02d", h, m, s);
  }

// common dashboard rows (news / holiday / account)
void DashCommonRows(int r0)
  {
   datetime now = TimeCurrent();
   string nw = "News: off";
   color nc = clrGray;
   if(InpUseNews)
     {
      if(gNewsBlock) { nw = "News: BLOCKED (" + gNextNewsTitle + ")"; nc = clrRed; }
      else if(gNextNewsT > 0) { nw = "News: next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - now)); nc = clrYellow; }
      else { nw = "News: none upcoming (" + IntegerToString(ArraySize(gNT)) + " loaded)"; nc = clrSilver; }
     }
   Lbl(r0, StringFormat("%.72s", nw), nc);
   MqlDateTime d;
   TimeToStruct(now, d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour;
   bool hol = InpUseCMEHolidays && IsCMEHoliday(now);
   Lbl(r0 + 1, StringFormat("CME holiday: %s | Friday stop: %s | Seed: %s", hol ? "YES" : "no", fri ? "ACTIVE" : "no", gSeedState),
       (hol || fri || gSeedState != "OK") ? clrOrange : clrSilver);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double dd = (bal > 0) ? (bal - eq) / bal * 100.0 : 0;
   Lbl(r0 + 2, StringFormat("Balance %.2f | Equity %.2f | DD %.2f%%", bal, eq, dd), dd > 10 ? clrOrange : clrWhite);
   Lbl(r0 + 3, StringFormat("Server %s", TimeToString(now, TIME_DATE | TIME_SECONDS)), clrSilver);
  }

//+------------------------------------------------------------------+
//| Market regime: TREND / RANGE (choppy) / NEUTRAL                  |
//|  TREND : ADX >= 25 and (CHOP <= 45 or |EMA50 slope| >= 0.3 ATR)  |
//|  RANGE : ADX <= 20 and (CHOP >= 55 or |EMA50 slope| <= 0.2 ATR)  |
//|  else NEUTRAL. Must hold for InpRegConfirm closed candles.       |
//|  Works on any timeframe (context struct), main + higher TF.      |
//+------------------------------------------------------------------+
#define REG_NEUTRAL 0
#define REG_TREND   1
#define REG_RANGE   2

struct RegCtx
  {
   ENUM_TIMEFRAMES tf;
   int      adxH, emaH, atrH;
   int      regime, dir;
   double   adx, chop, slope;
   datetime bar;
  };

RegCtx   gReg;                       // main regime (InpRegTF)
int      gRegime = REG_NEUTRAL, gRegDir = 0;
double   gRegADX = 0, gRegChop = 0, gRegSlope = 0;

double RB(int h, int buf, int s)
  {
   double v[1];
   if(h == INVALID_HANDLE || CopyBuffer(h, buf, s, 1, v) != 1) return EMPTY_VALUE;
   return v[0];
  }

string RegName(int r) { return r == REG_TREND ? "TREND" : (r == REG_RANGE ? "RANGE (choppy)" : "NEUTRAL"); }

bool RegCtxInit(RegCtx &c, ENUM_TIMEFRAMES tf)
  {
   c.tf = tf; c.regime = REG_NEUTRAL; c.dir = 0; c.adx = 0; c.chop = 0; c.slope = 0; c.bar = 0;
   c.adxH = iADX(_Symbol, tf, MathMax(2, InpRegADXPeriod));
   c.emaH = iMA(_Symbol, tf, MathMax(2, InpRegEMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   c.atrH = iATR(_Symbol, tf, 14);
   return c.adxH != INVALID_HANDLE && c.emaH != INVALID_HANDLE && c.atrH != INVALID_HANDLE;
  }

void RegCtxRelease(RegCtx &c)
  {
   if(c.adxH != INVALID_HANDLE) IndicatorRelease(c.adxH);
   if(c.emaH != INVALID_HANDLE) IndicatorRelease(c.emaH);
   if(c.atrH != INVALID_HANDLE) IndicatorRelease(c.atrH);
  }

double ChopAt(ENUM_TIMEFRAMES tf, int s)
  {
   int n = MathMax(2, InpRegChopPeriod);
   double sumTR = 0, hh = -DBL_MAX, ll = DBL_MAX;
   for(int i = s; i < s + n; i++)
     {
      double h = iHigh(_Symbol, tf, i), l = iLow(_Symbol, tf, i), pc = iClose(_Symbol, tf, i + 1);
      if(h <= 0 || l <= 0 || pc <= 0) return EMPTY_VALUE;
      sumTR += MathMax(h, pc) - MathMin(l, pc);
      hh = MathMax(hh, h); ll = MathMin(ll, l);
     }
   if(hh - ll <= 0 || sumTR <= 0) return EMPTY_VALUE;
   return 100.0 * MathLog10(sumTR / (hh - ll)) / MathLog10((double)n);
  }

int RegimeAtCtx(RegCtx &c, int s, double &adx, double &chop, double &slope, int &dir)
  {
   adx = RB(c.adxH, 0, s);
   double pdi = RB(c.adxH, 1, s), mdi = RB(c.adxH, 2, s);
   double e0 = RB(c.emaH, 0, s), e1 = RB(c.emaH, 0, s + MathMax(1, InpRegSlopeBars)), atr = RB(c.atrH, 0, s);
   chop = ChopAt(c.tf, s);
   dir = 0; slope = 0;
   if(adx == EMPTY_VALUE || e0 == EMPTY_VALUE || e1 == EMPTY_VALUE || atr == EMPTY_VALUE || atr <= 0 || chop == EMPTY_VALUE) return REG_NEUTRAL;
   slope = (e0 - e1) / atr;
   dir = (pdi > mdi && slope > 0) ? 1 : ((mdi > pdi && slope < 0) ? -1 : 0);
   if(adx >= InpRegTrendADX && (chop <= InpRegTrendChop || MathAbs(slope) >= InpRegTrendSlope)) return REG_TREND;
   if(adx <= InpRegRangeADX && (chop >= InpRegRangeChop || MathAbs(slope) <= InpRegRangeSlope)) return REG_RANGE;
   return REG_NEUTRAL;
  }

// returns true when the regime changed
bool RegCtxUpdate(RegCtx &c)
  {
   datetime bt = iTime(_Symbol, c.tf, 0);
   if(bt == 0 || bt == c.bar) return false;
   c.bar = bt;
   int n = MathMax(1, InpRegConfirm), first = REG_NEUTRAL, d = 0;
   double a, ch, sl;
   for(int s = 1; s <= n; s++)
     {
      int r = RegimeAtCtx(c, s, a, ch, sl, d);
      if(s == 1) { first = r; c.adx = a; c.chop = ch; c.slope = sl; c.dir = d; }
      else if(r != first) { first = REG_NEUTRAL; break; }
     }
   bool changed = (first != c.regime);
   if(changed) Print("Market regime ", EnumToString(c.tf), ": ", RegName(c.regime), " -> ", RegName(first),
                     StringFormat("  (ADX %.1f  CHOP %.1f  slope %.2f ATR)", c.adx, c.chop, c.slope));
   c.regime = first;
   return changed;
  }

//--- main-regime wrappers (used by both bots)
bool RegimeInit()    { return RegCtxInit(gReg, InpRegTF); }
void RegimeRelease() { RegCtxRelease(gReg); }
void RegimeUpdate()
  {
   RegCtxUpdate(gReg);
   gRegime = gReg.regime; gRegDir = gReg.dir; gRegADX = gReg.adx; gRegChop = gReg.chop; gRegSlope = gReg.slope;
  }

string RegimeText()
  {
   return StringFormat("Regime %s: %s | ADX %.1f  CHOP %.1f  slope %.2f ATR", EnumToString(InpRegTF), RegName(gRegime),
                       gRegADX, gRegChop, gRegSlope);
  }
color RegimeColor() { return gRegime == REG_TREND ? clrLime : (gRegime == REG_RANGE ? clrAqua : clrSilver); }
//+------------------------------------------------------------------+
//| SRK standard add-ons: GV store, sessions + dashboard switches,   |
//| grid engine (lot modes, gaps, basket TP, pair close, equity      |
//| stop, last-stage SL), bold TP / SL / BE lines                    |
//+------------------------------------------------------------------+
string gGV = "";
void   GVS(string k, double v) { GlobalVariableSet(gGV + k, v); }
double GVG(string k)           { string n = gGV + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
void   DrawDashboard();

//--- sessions (GMT)
bool   gDashForce = false;
string gSessBtnName[6] = {"SESSIONS", "SYDNEY", "TOKYO", "LONDON", "NEW YORK", "OVERLAP"};
bool   gUseSess = false;
bool   gSOn[5];
int    gGMTOffSec = 0;
string gSessNames = "-";
double gSessLot = 0;

void UpdateGMTOffset()
  {
   if(InpGMTMode == GMT_AUTO && !gTester)
     {
      long d = (long)(TimeCurrent() - TimeGMT());
      gGMTOffSec = (int)(MathRound(d / 1800.0) * 1800);
     }
   else gGMTOffSec = (int)MathRound(InpServerGMTOffset * 3600.0);
  }

datetime GMTNow() { return (datetime)((long)TimeCurrent() - gGMTOffSec); }

void SessCheck(bool on, string st, string en, double lot, string name, datetime g, int &n, double &best)
  {
   if(!on || !InWindow(g, st, en)) return;
   gSessNames = (n == 0) ? name : gSessNames + "+" + name;
   if(n == 0) best = lot;
   else best = (InpOverlapRule == OVL_HIGHEST) ? MathMax(best, lot) : MathMin(best, lot);
   n++;
  }

double SessionLot()
  {
   datetime g = GMTNow();
   int n = 0;
   double best = 0;
   gSessNames = "-";
   SessCheck(gSOn[0], InpSydStart, InpSydEnd, InpSydLot, "Sydney", g, n, best);
   SessCheck(gSOn[1], InpTokStart, InpTokEnd, InpTokLot, "Tokyo",  g, n, best);
   SessCheck(gSOn[2], InpLonStart, InpLonEnd, InpLonLot, "London", g, n, best);
   SessCheck(gSOn[3], InpNYStart,  InpNYEnd,  InpNYLot,  "NewYork", g, n, best);
   SessCheck(gSOn[4], InpOvlStart, InpOvlEnd, InpOvlLot, "LDN/NY", g, n, best);
   if(gSOn[4] && InWindow(g, InpOvlStart, InpOvlEnd)) best = InpOvlLot;
   gSessLot = best;
   return best;
  }

bool SessionOK()
  {
   if(!gUseSess) return true;
   SessionLot();
   if(gSessNames != "-") return true;
   return InpTradeOutside;
  }

int CurSessMask()
  {
   datetime g = GMTNow();
   int m = 0;
   if(gSOn[0] && InWindow(g, InpSydStart, InpSydEnd)) m |= 1;
   if(gSOn[1] && InWindow(g, InpTokStart, InpTokEnd)) m |= 2;
   if(gSOn[2] && InWindow(g, InpLonStart, InpLonEnd)) m |= 4;
   if(gSOn[3] && InWindow(g, InpNYStart,  InpNYEnd))  m |= 8;
   if(gSOn[4] && InWindow(g, InpOvlStart, InpOvlEnd)) m |= 16;
   return m;
  }

// seed lot for grid mode: session lot when inside an enabled session, else base lot
double SeedLot()
  {
   if(gUseSess) { SessionLot(); if(gSessNames != "-" && gSessLot > 0) return NormLotRaw(gSessLot, InpMaxLot); }
   return NormLotRaw(InpBaseLot, InpMaxLot);
  }

string SessText()
  {
   if(!gUseSess) return "Sessions: OFF (trades all day)";
   SessionLot();
   return StringFormat("Sessions: %s | GMT %s | lot %.2f%s", gSessNames == "-" ? "none active" : gSessNames,
                       TimeToString(GMTNow(), TIME_MINUTES), gSessNames == "-" ? InpBaseLot : gSessLot,
                       (gSessNames == "-" && !InpTradeOutside) ? " | BLOCKED outside" : "");
  }

void SaveSess()
  {
   GVS("SESS_ALL", gUseSess ? 1 : 0);
   for(int i = 0; i < 5; i++) GVS("SESS_" + IntegerToString(i), gSOn[i] ? 1 : 0);
  }

void LoadSess()
  {
   gUseSess = InpUseSessions;
   gSOn[0] = InpSydOn; gSOn[1] = InpTokOn; gSOn[2] = InpLonOn; gSOn[3] = InpNYOn; gSOn[4] = InpOvlOn;
   if(UninitializeReason() == REASON_PARAMETERS || gTester || !GlobalVariableCheck(gGV + "SESS_ALL")) { SaveSess(); return; }
   gUseSess = GVG("SESS_ALL") > 0.5;
   for(int i = 0; i < 5; i++) gSOn[i] = GVG("SESS_" + IntegerToString(i)) > 0.5;
  }

void SessButton(int idx, int x, int y, int w)
  {
   string n = PFX + "BTN_" + IntegerToString(idx);
   bool on = (idx == 0) ? gUseSess : gSOn[idx - 1];
   bool active = (idx == 0) || gUseSess;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_ZORDER, 10);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 18);
   ObjectSetString(0, n, OBJPROP_TEXT, gSessBtnName[idx] + (on ? " ON" : " OFF"));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, on ? (active ? C'0,120,60' : C'60,80,70') : C'120,30,30');
   ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, clrDimGray);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

void DrawSessButtons(int row)
  {
   if(!gDraw) return;
   int y = InpDashY + 6 + row * 17;
   int x = InpDashX + 8;
   SessButton(0, x, y, 100);
   for(int i = 1; i <= 5; i++) SessButton(i, x + 104 + (i - 1) * 86, y, 82);
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   string pre = PFX + "BTN_";
   if(StringFind(sparam, pre) != 0) return;
   int idx = (int)StringToInteger(StringSubstr(sparam, StringLen(pre)));
   if(idx == 0) gUseSess = !gUseSess;
   else if(idx >= 1 && idx <= 5) gSOn[idx - 1] = !gSOn[idx - 1];
   else return;
   SaveSess();
   Print("Session switch: ", gSessBtnName[idx], " -> ", (idx == 0 ? gUseSess : gSOn[idx - 1]) ? "ON" : "OFF");
   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   gDashForce = true;
   DrawDashboard();
  }

//+------------------------------------------------------------------+
//| Grid engine                                                      |
//+------------------------------------------------------------------+
int    gGAtrH = INVALID_HANDLE;
bool   gGridAdds = true;           // set by the strategy (regime gate for adds)
int    gGCnt[2];
double gGLots[2], gGAvg[2], gGPL[2], gGTP[2], gGSL[2], gGNext[2], gGNextLot[2];

bool GridInit() { gGAtrH = iATR(_Symbol, InpTF, 14); return gGAtrH != INVALID_HANDLE; }
void GridRelease() { if(gGAtrH != INVALID_HANDLE) IndicatorRelease(gGAtrH); }

double GridATR()
  {
   double v[1];
   if(gGAtrH == INVALID_HANDLE || CopyBuffer(gGAtrH, 0, 1, 1, v) != 1) return 0;
   return v[0];
  }

long Fib(int n)
  {
   if(n <= 2) return 1;
   long a = 1, b = 1;
   for(int i = 3; i <= n; i++) { long c = a + b; a = b; b = c; }
   return b;
  }

double RawLot(int idx)
  {
   int ls = MathMax(1, InpLinearStages);
   switch(InpLotMode)
     {
      case LOT_MARTI:  return InpBaseLot * MathPow(InpMartiMult, idx);
      case LOT_FIB:    return InpBaseLot * (double)Fib(idx + 1);
      case LOT_LINEAR: return InpBaseLot + idx * InpLotAdd;
      case LOT_FIXED:  return InpBaseLot;
      case LOT_LIN_MARTI:
         if(idx < ls) return InpBaseLot + idx * InpLotAdd;
         return (InpBaseLot + (ls - 1) * InpLotAdd) * MathPow(InpMartiMult, idx - ls + 1);
      case LOT_LIN_FIB:
        {
         if(idx < ls) return InpBaseLot + idx * InpLotAdd;
         double a = (ls >= 2) ? InpBaseLot + (ls - 2) * InpLotAdd : InpBaseLot;
         double b = InpBaseLot + (ls - 1) * InpLotAdd;
         for(int i = ls; i <= idx; i++) { double c = a + b; a = b; b = c; }
         return b;
        }
     }
   return InpBaseLot;
  }

double StageLot(int idx, double mult) { return NormLotRaw(RawLot(idx) * mult, InpMaxLot); }

double StageGap(int k) // distance from stage k to k+1 (k >= 1)
  {
   double g = InpGapBase;
   switch(InpGapMode)
     {
      case GAP_LINEAR: g = InpGapBase + (k - 1) * InpGapAdd; break;
      case GAP_MARTI:  g = InpGapBase * MathPow(InpGapMult, k - 1); break;
      case GAP_FIB:    g = InpGapBase * (double)Fib(k); break;
     }
   if(InpGapUnit == GAPU_PIPS) return g * gPip;
   double atr = GridATR();
   return (atr > 0) ? g * atr : g * 100 * gPip;
  }

string LotModeName()
  {
   switch(InpLotMode)
     {
      case LOT_MARTI:     return "MARTI x" + DoubleToString(InpMartiMult, 2);
      case LOT_FIB:       return "FIBONACCI";
      case LOT_LINEAR:    return "LINEAR +" + DoubleToString(InpLotAdd, 2);
      case LOT_LIN_MARTI: return StringFormat("LINEAR x%d + MARTI x%.2f", InpLinearStages, InpMartiMult);
      case LOT_LIN_FIB:   return StringFormat("LINEAR x%d + FIB", InpLinearStages);
     }
   return "FIXED";
  }

// remember seed data for the basket of one side
void GridSeedMemo(bool isBuy, double seedTP, double seedLot)
  {
   string k = isBuy ? "B" : "S";
   GVS(k + "_TP", seedTP);
   GVS(k + "_MULT", InpBaseLot > 0 ? seedLot / InpBaseLot : 1.0);
   GVS(k + "_MASK", gUseSess ? CurSessMask() : 0);
  }

struct Basket
  {
   int    cnt;
   double lots, avg, profit, extreme;
   ulong  bestTk, worstTk;
   double bestPL, bestLot, worstPL, worstLot;
  };

void GetBasket(bool isBuy, Basket &b)
  {
   ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   b.cnt = 0; b.lots = 0; b.avg = 0; b.profit = 0; b.extreme = 0;
   b.bestTk = 0; b.bestPL = -DBL_MAX; b.bestLot = 0; b.worstTk = 0; b.worstPL = DBL_MAX; b.worstLot = 0;
   double pv = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
      double v = PositionGetDouble(POSITION_VOLUME), p = PositionGetDouble(POSITION_PRICE_OPEN);
      double pr = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      b.cnt++; b.lots += v; pv += v * p; b.profit += pr;
      if(isBuy) { if(b.extreme == 0 || p < b.extreme) b.extreme = p; }
      else      { if(p > b.extreme) b.extreme = p; }
      if(pr > b.bestPL)  { b.bestPL = pr;  b.bestTk = tk;  b.bestLot = v; }
      if(pr < b.worstPL) { b.worstPL = pr; b.worstTk = tk; b.worstLot = v; }
     }
   if(b.lots > 0) b.avg = pv / b.lots;
  }

void GridCloseSide(bool isBuy, string why)
  {
   ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
      ClosePos(tk);
     }
   Print(isBuy ? "BUY" : "SELL", " basket closed: ", why);
  }

void SyncSLTP(bool isBuy, double sl, double tp)
  {
   static datetime failUntil[2] = {0, 0};
   int sd = isBuy ? 0 : 1;
   if(TimeCurrent() < failUntil[sd]) return;
   ENUM_POSITION_TYPE pt = isBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   sl = (sl > 0) ? NormalizeDouble(sl, _Digits) : 0;
   tp = (tp > 0) ? NormalizeDouble(tp, _Digits) : 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != pt) continue;
      double cs = PositionGetDouble(POSITION_SL), ct = PositionGetDouble(POSITION_TP);
      double ns = sl, nt = tp;
      if(isBuy) { if(ns > 0 && ns > bid - lvl) ns = cs; if(nt > 0 && nt < bid + lvl) nt = ct; }
      else      { if(ns > 0 && ns < ask + lvl) ns = cs; if(nt > 0 && nt > ask - lvl) nt = ct; }
      if(MathAbs(ns - cs) < _Point * 0.5 && MathAbs(nt - ct) < _Point * 0.5) continue;
      if(!trade.PositionModify(tk, ns, nt)) failUntil[sd] = TimeCurrent() + 10;
     }
  }

void ClearSideLines(string k)
  {
   HL(k + "_TP", 0, clrNONE, 1, STYLE_SOLID, "");
   HL(k + "_BE", 0, clrNONE, 1, STYLE_SOLID, "");
   HL(k + "_SL", 0, clrNONE, 1, STYLE_SOLID, "");
   HL(k + "_NX", 0, clrNONE, 1, STYLE_SOLID, "");
  }

void ManageGrid(bool isBuy)
  {
   int sd = isBuy ? 0 : 1;
   string k = isBuy ? "B" : "S";
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   Basket b;
   GetBasket(isBuy, b);
   gGCnt[sd] = b.cnt; gGLots[sd] = b.lots; gGAvg[sd] = b.avg; gGPL[sd] = b.profit;
   gGTP[sd] = 0; gGSL[sd] = 0; gGNext[sd] = 0; gGNextLot[sd] = 0;
   if(b.cnt == 0) { ClearSideLines(k); return; }

   if(InpUseEquityStop && b.profit <= -AccountInfoDouble(ACCOUNT_BALANCE) * InpEquityStopPct / 100.0)
     { GridCloseSide(isBuy, "Equity stop"); return; }

   int mask = (int)GVG(k + "_MASK");
   bool sessEnded = gUseSess && mask > 0 && (CurSessMask() & mask) == 0;
   if(sessEnded && InpCloseAtSessEnd) { GridCloseSide(isBuy, "Seed session ended"); return; }

   if(InpUsePairClose && b.cnt >= MathMax(2, InpPairMinTrades) && b.bestTk != b.worstTk && b.worstPL < 0)
     {
      double need = InpPairPer001 * (b.bestLot + b.worstLot) / 0.01;
      if(b.bestPL + b.worstPL >= need)
        {
         ClosePos(b.bestTk); ClosePos(b.worstTk);
         Print(isBuy ? "BUY" : "SELL", " pair close: best ", DoubleToString(b.bestPL, 2), " + worst ", DoubleToString(b.worstPL, 2));
         return;
        }
     }

   double tp = 0;
   bool moneyMode = false;
   double seedTP = GVG(k + "_TP");
   double atr = GridATR();
   if(b.cnt == 1 && seedTP > 0) tp = seedTP;                               // seed alone: strategy TP
   else if(InpBasketTP == BTP_PER_LOT) moneyMode = true;
   else if(InpBasketTP == BTP_AVG_ATR && atr > 0) tp = isBuy ? b.avg + InpBasketTPATR * atr : b.avg - InpBasketTPATR * atr;
   else tp = isBuy ? b.avg + InpBasketTPPips * gPip : b.avg - InpBasketTPPips * gPip;

   if(moneyMode)
     {
      double tgt = InpMoneyPer001 * b.lots / 0.01;
      if(b.profit >= tgt) { GridCloseSide(isBuy, "Per-lot basket TP"); return; }
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv > 0 && ts > 0 && b.lots > 0) { double dist = tgt / (b.lots * tv / ts); gGTP[sd] = isBuy ? b.avg + dist : b.avg - dist; }
     }
   else
     {
      gGTP[sd] = tp;
      if((isBuy && bid >= tp) || (!isBuy && ask <= tp)) { GridCloseSide(isBuy, "Basket TP"); return; }
     }

   double sl = 0;
   if(InpLastStageSLATR > 0 && b.cnt >= InpMaxStages && atr > 0)
      sl = isBuy ? b.extreme - InpLastStageSLATR * atr : b.extreme + InpLastStageSLATR * atr;
   gGSL[sd] = sl;
   if(sl > 0 && ((isBuy && bid <= sl) || (!isBuy && ask >= sl))) { GridCloseSide(isBuy, "Last stage SL"); return; }

   SyncSLTP(isBuy, sl, moneyMode ? 0 : tp);

   if(b.cnt < InpMaxStages && !(sessEnded && InpStopAddsSessEnd) && (gGridAdds || !InpGridAddsRegime))
     {
      double mult = GVG(k + "_MULT");
      if(mult <= 0) mult = 1.0;
      double nx  = isBuy ? b.extreme - StageGap(b.cnt) : b.extreme + StageGap(b.cnt);
      double lot = StageLot(b.cnt, mult);
      gGNext[sd] = nx; gGNextLot[sd] = lot;
      if((isBuy && ask <= nx) || (!isBuy && bid >= nx))
         if(SendMarket(isBuy, lot, 0, 0, InpComment + (isBuy ? " B" : " S") + IntegerToString(b.cnt + 1)))
            Print(isBuy ? "BUY" : "SELL", " grid stage ", b.cnt + 1, " added, lot ", DoubleToString(lot, 2));
     }

   HL(k + "_TP", gGTP[sd], isBuy ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, k + " basket TP");
   HL(k + "_BE", b.avg, InpBEClr, 3, STYLE_SOLID, k + " break-even");
   HL(k + "_SL", sl, clrRed, 2, STYLE_SOLID, k + " last stage SL");
   HL(k + "_NX", gGNext[sd], clrDarkGray, 1, STYLE_DOT, k + " next grid stage");
  }

string GridText(bool isBuy)
  {
   int sd = isBuy ? 0 : 1;
   if(gGCnt[sd] == 0) return (isBuy ? "Grid BUY : -" : "Grid SELL: -");
   return StringFormat("Grid %s: %d/%d stages  lots %.2f  avg %s  P/L %.2f  next %s @ %.2f", isBuy ? "BUY " : "SELL", gGCnt[sd], InpMaxStages,
                       gGLots[sd], DoubleToString(gGAvg[sd], _Digits), gGPL[sd], gGNext[sd] > 0 ? DoubleToString(gGNext[sd], _Digits) : "-", gGNextLot[sd]);
  }

//+------------------------------------------------------------------+
//| Bold TP / SL / BE lines for normal (non-grid) trades             |
//+------------------------------------------------------------------+
void DrawTradeLines()
  {
   if(!gDraw || InpUseGrid) return;
   for(int sd = 0; sd < 2; sd++)
     {
      bool isBuy = (sd == 0);
      string k = isBuy ? "B" : "S";
      double tp = 0, sl = 0, op = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || !MyPos()) continue;
         if(((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) != isBuy) continue;
         op = PositionGetDouble(POSITION_PRICE_OPEN);
         sl = PositionGetDouble(POSITION_SL);
         double t = PositionGetDouble(POSITION_TP);
         if(t > 0) tp = (tp == 0) ? t : (isBuy ? MathMax(tp, t) : MathMin(tp, t));
        }
      HL(k + "_TP", tp, isBuy ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, k + " TP");
      HL(k + "_BE", op, InpBEClr, 3, STYLE_SOLID, k + " entry / break-even");
      HL(k + "_SL", sl, clrRed, 2, STYLE_SOLID, k + " SL");
     }
  }

// net closed profit of my deals on one side since a time (all stages)
double SideProfitSince(datetime from, bool isBuy)
  {
   if(!HistorySelect(from - 1, TimeCurrent() + 60)) return 0;
   double p = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != gMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      bool closesBuy = (ENUM_DEAL_TYPE)HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_SELL;
      if(closesBuy != isBuy) continue;
      p += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
     }
   return p;
  }
//+------------------------------------------------------------------+
//| Live AI Link                                                     |
//|  1) VPS file  Common\Files\srk_signals.json (per minute,         |
//|     srk_ai_live.py reads MT5 candles)                            |
//|  2) GitHub    signals.json (hourly scheduled AI task)            |
//|  3) none fresh -> EA uses its own regime (keeps trading)         |
//| {"updated_utc":"...Z","XAUUSD":{"mode":"TREND","buy":1,"sell":0, |
//|  "risk":1.0,"note":""},"BTCUSD":{...}}                           |
//+------------------------------------------------------------------+
#define AI_NONE  0
#define AI_TREND 1
#define AI_RANGE 2
#define AI_PAUSE 3

struct AISig
  {
   bool     ok;
   int      mode, buy, sell;
   double   risk;
   string   note;
   datetime up;
  };

AISig    gSigL, gSigU;                        // local (VPS) / URL (GitHub)
bool     gAIOn = false, gAIFresh = false, gAIWarned = false, gAILocWarned = false;
int      gAIMode = AI_NONE, gAIBuy = 1, gAISell = 1;
double   gAIRisk = 1.0, gAIAgeMin = -1;
string   gAINote = "", gAIStatus = "off", gAIKey = "", gAISrc = "-";
datetime gAILastURL = 0, gAILastLoc = 0;

string AIModeName(int m) { return m == AI_TREND ? "TREND" : (m == AI_RANGE ? "RANGE" : (m == AI_PAUSE ? "PAUSE" : "-")); }
bool   AIUseLocal() { return InpAISource != AISRC_URL; }
bool   AIUseURL()   { return InpAISource != AISRC_LOCAL && StringLen(InpAILinkURL) > 8; }

void AIInit(string key)
  {
   gAIKey = key;
   gSigL.ok = false; gSigU.ok = false;
   gAIOn = InpUseAILink && !gTester && (AIUseLocal() || AIUseURL());
   gAIStatus = gTester ? "off in backtest (own regime)" : (gAIOn ? "waiting for first read" : "off - own regime");
  }

string JVal(const string &obj, string key)
  {
   int p = StringFind(obj, "\"" + key + "\"");
   if(p < 0) return "";
   p = StringFind(obj, ":", p);
   if(p < 0) return "";
   p++;
   while(p < StringLen(obj) && StringGetCharacter(obj, p) == ' ') p++;
   if(StringGetCharacter(obj, p) == '"')
     {
      int e = StringFind(obj, "\"", p + 1);
      return (e > p) ? StringSubstr(obj, p + 1, e - p - 1) : "";
     }
   int e = p;
   while(e < StringLen(obj))
     {
      ushort ch = StringGetCharacter(obj, e);
      if(ch == ',' || ch == '}' || ch == ' ' || ch == '\r' || ch == '\n') break;
      e++;
     }
   return StringSubstr(obj, p, e - p);
  }

datetime ParseUTC(string s)
  {
   StringReplace(s, "T", " "); StringReplace(s, "Z", ""); StringReplace(s, "-", ".");
   return StringToTime(s);
  }

bool AIParse(const string &js, AISig &sg)
  {
   datetime up = ParseUTC(JVal(js, "updated_utc"));
   int p = StringFind(js, "\"" + gAIKey + "\"");
   if(p < 0 || up <= 0) return false;
   int a = StringFind(js, "{", p), b = StringFind(js, "}", a);
   if(a < 0 || b < 0) return false;
   string obj = StringSubstr(js, a, b - a + 1);
   string m = JVal(obj, "mode"); StringToUpper(m);
   sg.mode = (m == "TREND") ? AI_TREND : (m == "RANGE") ? AI_RANGE : (m == "PAUSE") ? AI_PAUSE : AI_NONE;
   string bs = JVal(obj, "buy"), ss = JVal(obj, "sell"), rs = JVal(obj, "risk");
   sg.buy  = (bs == "") ? 1 : (int)StringToInteger(bs);
   sg.sell = (ss == "") ? 1 : (int)StringToInteger(ss);
   sg.risk = (rs == "") ? 1.0 : MathMax(0.0, MathMin(2.0, StringToDouble(rs)));
   sg.note = JVal(obj, "note");
   sg.up = up;
   sg.ok = sg.mode != AI_NONE;
   return sg.ok;
  }

void AIReadLocal()
  {
   int h = FileOpen(InpAILocalFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      if(!gAILocWarned && InpAISource == AISRC_LOCAL) { Print("AI LINK: VPS file not found in Common\\Files: ", InpAILocalFile, " (is srk_ai_live.py running?)"); gAILocWarned = true; }
      return;
     }
   string js = "";
   while(!FileIsEnding(h)) js += FileReadString(h) + "\n";
   FileClose(h);
   AISig s;
   if(AIParse(js, s)) gSigL = s;
  }

void AIReadURL()
  {
   char req[], res[];
   string hdr = "Cache-Control: no-cache\r\n", rh;
   if(StringLen(InpAILinkToken) > 0) hdr += "Authorization: token " + InpAILinkToken + "\r\n";
   string url = InpAILinkURL + (StringFind(InpAILinkURL, "?") >= 0 ? "&" : "?") + "t=" + IntegerToString((long)TimeGMT());
   ResetLastError();
   int code = WebRequest("GET", url, hdr, 5000, req, res, rh);
   if(code == -1)
     {
      if(!gAIWarned) { Print("AI LINK: allow WebRequest for https://raw.githubusercontent.com in Tools > Options > Expert Advisors. Error ", GetLastError()); gAIWarned = true; }
      return;
     }
   if(code != 200) return;
   string js = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   AISig s;
   if(AIParse(js, s)) gSigU = s;
  }

double SigAge(const AISig &s) { return s.ok ? (double)(TimeGMT() - s.up) / 60.0 : 1e9; }

void AIPoll(bool force = false)
  {
   if(!gAIOn) { gAIFresh = false; return; }
   datetime now = TimeLocal();
   if(AIUseLocal() && (force || now - gAILastLoc >= 20)) { gAILastLoc = now; AIReadLocal(); }
   double aL = SigAge(gSigL);
   bool locFresh = AIUseLocal() && aL >= -10 && aL <= InpAILocalMaxAgeMin;
   if(AIUseURL() && !locFresh && (force || gAILastURL == 0 || now - gAILastURL >= MathMax(1, InpAILinkPollMin) * 60))
     { gAILastURL = now; AIReadURL(); }
   double aU = SigAge(gSigU);
   bool urlFresh = AIUseURL() && aU >= -10 && aU <= InpAILinkMaxAgeMin;

   int pm = gAIMode, pb = gAIBuy, ps = gAISell; double pr = gAIRisk; string psrc = gAISrc;
   if(locFresh)      { gAIMode = gSigL.mode; gAIBuy = gSigL.buy; gAISell = gSigL.sell; gAIRisk = gSigL.risk; gAINote = gSigL.note; gAIAgeMin = aL; gAISrc = "VPS"; }
   else if(urlFresh) { gAIMode = gSigU.mode; gAIBuy = gSigU.buy; gAISell = gSigU.sell; gAIRisk = gSigU.risk; gAINote = gSigU.note; gAIAgeMin = aU; gAISrc = "GitHub"; }
   gAIFresh = locFresh || urlFresh;
   if(gAIFresh)
     {
      gAIStatus = StringFormat("LIVE %s via %s (%.0f min)", AIModeName(gAIMode), gAISrc, gAIAgeMin);
      if(gAIMode != pm || gAIBuy != pb || gAISell != ps || MathAbs(gAIRisk - pr) > 1e-6 || gAISrc != psrc)
         Print(StringFormat("AI LINK %s via %s: mode %s | buy %d sell %d | risk %.2fx | %s", gAIKey, gAISrc, AIModeName(gAIMode), gAIBuy, gAISell, gAIRisk, gAINote));
     }
   else
     {
      gAIStatus = "STALE / no file - own regime";
      if(psrc != "-") { Print("AI LINK: no fresh signal - EA uses its own regime"); gAISrc = "-"; }
     }
  }

int AIGate(int botRegime)
  {
   if(!gAIOn || !gAIFresh || !InpAILinkMode) return -1;
   if(gAIMode == AI_PAUSE) return 0;
   if(botRegime == REG_TREND) return gAIMode == AI_TREND ? 1 : 0;
   if(botRegime == REG_RANGE) return gAIMode == AI_RANGE ? 1 : 0;
   return -1;
  }

bool   AISideOK(bool isBuy) { if(!gAIOn || !gAIFresh || !InpAILinkSides) return true; return isBuy ? gAIBuy != 0 : gAISell != 0; }
double AIRiskMult()          { if(!gAIOn || !gAIFresh || !InpAILinkRisk) return 1.0; return gAIRisk; }

string AIText()
  {
   if(!gAIOn || !gAIFresh) return "AI Link: " + gAIStatus;
   return StringFormat("AI Link: %s | buy %s sell %s | risk %.2fx%s", gAIStatus, gAIBuy ? "ON" : "off", gAISell ? "ON" : "off", gAIRisk,
                       gAINote != "" ? " | " + StringSubstr(gAINote, 0, 34) : "");
  }
color AIColor() { return !gAIOn ? clrSilver : (!gAIFresh ? clrOrange : (gAIMode == AI_PAUSE ? clrRed : clrAqua)); }
//+------------------------------------------------------------------+
//| Strategy: BTC Range Grid                                         |
//+------------------------------------------------------------------+
int      gEmaH = INVALID_HANDLE, gRsiH = INVALID_HANDLE, gAtrH = INVALID_HANDLE;
bool     gIsBTC = false, gIsGold = false;
double   gEMA = 0, gRSI = 0, gATR = 0;
datetime gLastBarTF = 0, gDayStart = 0;
double   gDayBal = 0, gPeak = 0;
bool     gDayStop = false, gDDLock = false;
string   gSetupTxt = "-";
int      gBaskets = 0, gBWins = 0;
double   gBNet = 0;
bool     gHadB[2] = {false, false};
datetime gBStart[2];

double B(int h, int buf, int s)
  {
   double v[1];
   if(h == INVALID_HANDLE || CopyBuffer(h, buf, s, 1, v) != 1) return EMPTY_VALUE;
   return v[0];
  }

void DetectSymbol()
  {
   string s = _Symbol; StringToUpper(s);
   gIsGold = (StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0);
   gIsBTC  = (StringFind(s, "BTC") >= 0);
   gMagic  = InpMagicBase + (gIsGold ? 0 : (gIsBTC ? 1 : 2));
  }

bool RangeAllowed()
  {
   int ai = AIGate(REG_RANGE);
   if(ai >= 0) return ai == 1;
   return !InpUseRegime || gRegime == REG_RANGE;
  }

bool TrendNow()
  {
   int ai = AIGate(REG_RANGE);
   if(ai >= 0) return gAIMode == AI_TREND;
   return InpUseRegime && gRegime == REG_TREND;
  }

//--- risk
void UpdateRisk()
  {
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   double eq = AccountInfoDouble(ACCOUNT_EQUITY), bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(day != gDayStart) { gDayStart = day; gDayBal = bal; gDayStop = false; }
   if(InpDailyLossPct > 0 && !gDayStop && gDayBal > 0 && eq <= gDayBal * (1 - InpDailyLossPct / 100.0))
     { gDayStop = true; Print("Daily loss stop hit - no new baskets today"); }
   if(eq > gPeak) { gPeak = eq; GVS("PEAK", gPeak); }
   if(InpMaxDDPct > 0 && !gDDLock && gPeak > 0 && eq <= gPeak * (1 - InpMaxDDPct / 100.0))
     { gDDLock = true; GVS("DDLOCK", 1); Print("MAX DRAWDOWN LOCK - no new baskets until reset (InpResetDDLock = true)"); }
  }

bool RiskOK(string &why)
  {
   if(gDDLock)  { why = "DRAWDOWN LOCK"; return false; }
   if(gDayStop) { why = "Daily loss stop"; return false; }
   if(!SeedAllowedCommon(TimeCurrent(), why)) return false;
   if(!SessionOK()) { why = "Outside sessions"; return false; }
   why = "OK";
   return true;
  }

// worst-case loss of a full basket in (ATR x seed lot) units, from the grid settings
double WorstUnits()
  {
   int n = MathMax(1, InpMaxStages);
   double r0 = RawLot(0);
   if(r0 <= 0) return 0;
   double gapSum = 0, units = 0;
   double ent[];
   ArrayResize(ent, n);
   ent[0] = 0;
   for(int k = 1; k < n; k++)
     {
      double g = InpGapBase;
      if(InpGapMode == GAP_LINEAR) g = InpGapBase + (k - 1) * InpGapAdd;
      if(InpGapMode == GAP_MARTI)  g = InpGapBase * MathPow(InpGapMult, k - 1);
      if(InpGapMode == GAP_FIB)    g = InpGapBase * (double)Fib(k);
      ent[k] = ent[k - 1] + g;
     }
   double sl = ent[n - 1] + MathMax(InpLastStageSLATR, 0.5);
   for(int k = 0; k < n; k++) units += RawLot(k) / r0 * (sl - ent[k]);
   return units;
  }

double AutoSeedLot()
  {
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double wu = WorstUnits();
   if(tv <= 0 || ts <= 0 || wu <= 0 || gATR <= 0 || InpGapUnit != GAPU_ATR) return NormLotRaw(InpBaseLot, InpMaxLot);
   double moneyPerLot = wu * gATR / ts * tv;                         // full worst basket loss per 1.0 seed lot
   double lot = AccountInfoDouble(ACCOUNT_EQUITY) * InpWorstRiskPct / 100.0 / moneyPerLot;
   return NormLotRaw(lot, InpMaxLot);
  }

//--- state
void UpdateState()
  {
   gEMA = B(gEmaH, 0, 1); gRSI = B(gRsiH, 0, 1); gATR = B(gAtrH, 0, 1);
  }

int MyCount()
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong tk = PositionGetTicket(i); if(tk != 0 && MyPos()) n++; }
   return n;
  }

void TrySeed(bool riskOk)
  {
   if(MyCount() > 0) return;                                           // one basket at a time
   if(!RangeAllowed()) { gSetupTxt = "Waiting: market not RANGE (" + (gAIFresh ? "AI " + AIModeName(gAIMode) : RegName(gRegime)) + ")"; return; }
   if(!riskOk) { gSetupTxt = "Blocked: " + gSeedState; return; }
   if(gEMA == EMPTY_VALUE || gRSI == EMPTY_VALUE || gATR == EMPTY_VALUE || gATR <= 0) return;
   double c1 = C(1), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   for(int k = 0; k < 2; k++)
     {
      bool isBuy = (k == 0);
      if((isBuy && !InpUseBuys) || (!isBuy && !InpUseSells)) continue;
      if(!AISideOK(isBuy) || AIRiskMult() <= 0 || !SeedTimeOK(isBuy, TimeCurrent())) continue;
      bool stretch = isBuy ? c1 <= gEMA - InpStretchATR * gATR : c1 >= gEMA + InpStretchATR * gATR;
      bool rsiOk   = isBuy ? gRSI <= InpRSIBuy : gRSI >= InpRSISell;
      if(!stretch || !rsiOk) continue;
      double e = isBuy ? ask : bid;
      double tp = gEMA;
      if((isBuy ? tp - e : e - tp) < 0.2 * gATR) tp = isBuy ? e + 0.5 * gATR : e - 0.5 * gATR;
      double lot = (InpGLotMode == GLOT_AUTO) ? AutoSeedLot() : SeedLot();
      lot = NormLotRaw(lot * AIRiskMult(), InpMaxLot);
      if(SendMarket(isBuy, lot, 0, NormalizeDouble(tp, _Digits), InpComment + (isBuy ? " B1" : " S1")))
        {
         GridSeedMemo(isBuy, tp, lot);
         SigArrow(isBuy, iTime(_Symbol, InpTF, 1), c1);
         gLastSignal = StringFormat("%s seed %.2f lot @ %s | TP EMA %s | RSI %.0f | stretch %.1f ATR", isBuy ? "BUY" : "SELL", lot,
                                    DoubleToString(e, _Digits), DoubleToString(tp, _Digits), gRSI, MathAbs(c1 - gEMA) / gATR);
         gSetupTxt = "Basket open";
         Print("Range grid seed: ", gLastSignal);
        }
      return;
     }
   gSetupTxt = StringFormat("RANGE: waiting for stretch >= %.1f ATR from EMA + RSI (now %.1f ATR, RSI %.0f)", InpStretchATR,
                            gATR > 0 ? MathAbs(c1 - gEMA) / gATR : 0, gRSI);
  }

void TrackBaskets()
  {
   for(int sd = 0; sd < 2; sd++)
     {
      bool isBuy = (sd == 0);
      bool has = gGCnt[sd] > 0;
      if(has && !gHadB[sd]) { gHadB[sd] = true; gBStart[sd] = TimeCurrent(); }
      if(!has && gHadB[sd])
        {
         double p = SideProfitSince(gBStart[sd], isBuy);
         gBaskets++; gBNet += p; if(p > 0) gBWins++;
         Print(isBuy ? "BUY" : "SELL", " basket finished: ", DoubleToString(p, 2));
         gHadB[sd] = false;
        }
     }
  }

void OnNewBar()
  {
   RegimeUpdate();
   UpdateState();
   string why;
   bool ok = RiskOK(why);
   gSeedState = why;
   if(InpCloseOnTrend && TrendNow() && MyCount() > 0) { GridCloseSide(true, "market turned TREND"); GridCloseSide(false, "market turned TREND"); }
   TrySeed(ok);
  }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime nowd = gTester ? TimeCurrent() : TimeLocal();
   if(nowd - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = nowd; gDashForce = false;
   DashBG(22, 700);
   Lbl(0, StringFormat("SRK GOLD LTF TREND+GRID  |  %s  |  grid %s magic %I64d  |  trend %s magic %I64d", _Symbol, EnumToString(InpTF), gMagic, EnumToString(InpTTF), gMagicT), clrGold);
   Lbl(1, RegimeText(), RegimeColor());
   Lbl(2, AIText(), AIColor());
   Lbl(3, StringFormat("EMA%d %s | RSI %.1f | ATR %s | stretch now %.2f ATR", InpEMAPeriod, DoubleToString(gEMA, _Digits), gRSI,
       DoubleToString(gATR, _Digits), gATR > 0 ? (C(1) - gEMA) / gATR : 0), clrWhite);
   double wu = WorstUnits(), al = AutoSeedLot();
   Lbl(4, StringFormat("Lots %s | seed %.2f | %d stages, gap %.1f ATR | worst full basket = %.1f%% equity", LotModeName(), InpGLotMode == GLOT_AUTO ? al : InpBaseLot,
       InpMaxStages, InpGapBase, InpGLotMode == GLOT_AUTO ? InpWorstRiskPct : 0.0), clrSilver);
   Lbl(5, "Setup: " + gSetupTxt, clrYellow);
   Lbl(6, GridText(true), clrLime);
   Lbl(7, GridText(false), clrTomato);
   Lbl(8, StringFormat("Baskets %d | win %.0f%% | net %.2f", gBaskets, gBaskets > 0 ? 100.0 * gBWins / gBaskets : 0, gBNet), clrAqua);
   Lbl(9, StringFormat("Risk: %s | daily stop %s | DD lock %s | equity stop %.0f%%", gSeedState, gDayStop ? "ACTIVE" : "ok", gDDLock ? "LOCKED" : "ok", InpEquityStopPct),
       (gDayStop || gDDLock) ? clrOrange : clrSilver);
   Lbl(10, "Last: " + gLastSignal, clrSilver);
   Lbl(11, SessText(), gUseSess ? clrAqua : clrSilver);
   DrawSessButtons(12);
   DashCommonRows(13);
   Lbl(17, StringFormat("TREND %s: [%s] ADX %.1f>=%.0f [%s] rising [%s] CHOP %.1f<=%.0f [%s] vol %.2fx [%s] dir %s", EnumToString(InpTTF),
       TOk(tOkADX), tADX, InpTADXMin, TOk(tOkRise), TOk(tOkChop), tChop, InpTChopMax, TOk(tOkVol), tATRMed > 0 ? tATR / tATRMed : 0,
       TOk(tOkTrend && tDir != 0), tDir > 0 ? "BUY" : (tDir < 0 ? "SELL" : "flat")), (tOkADX && tOkRise && tOkChop && tOkVol && tOkTrend) ? clrLime : clrSilver);
   int tdir; ulong ttk = TPos(tdir); string tps = "none";
   if(ttk > 0 && PositionSelectByTicket(ttk))
      tps = StringFormat("%s %.2f | SL %s | P/L %.2f", tdir > 0 ? "BUY" : "SELL", PositionGetDouble(POSITION_VOLUME), DoubleToString(PositionGetDouble(POSITION_SL), _Digits), PositionGetDouble(POSITION_PROFIT));
   Lbl(18, "TREND position: " + tps + " | " + tState, ttk > 0 ? clrLime : clrSilver);
   Lbl(19, StringFormat("TREND risk %.2f%% | SL %.1f ATR | trail %.1f ATR after +%.1fR | hold %d | closed 120d: %d win %.0f%% net %.2f", InpTRiskPct, InpTSLATR,
       InpTTrailATR, InpTTrailStartR, InpTMaxHold, tTrades, tTrades > 0 ? 100.0 * tWins / tTrades : 0, tNet), clrAqua);
   Lbl(20, "TREND last: " + tLast, clrSilver);
  }

//+------------------------------------------------------------------+
//| Real-tick guard (standard add-on)                                |
//+------------------------------------------------------------------+
datetime gTkBar = 0;
int      gTkCnt = 0, gTkMax = 0, gTkBars = 0;
bool     gTkChecked = false;
bool EveryTickOK()
  {
   if(!gTester || !InpRequireRealTicks || gTkChecked) return true;
   datetime m1 = iTime(_Symbol, PERIOD_M1, 0);
   if(m1 != gTkBar) { if(gTkBar > 0) { gTkBars++; if(gTkCnt > gTkMax) gTkMax = gTkCnt; } gTkBar = m1; gTkCnt = 0; }
   gTkCnt++;
   if(gTkBars < 60) return false;
   gTkChecked = true;
   if(gTkMax <= 4)
     {
      Print("BACKTEST STOPPED: modelling is '1 minute OHLC' or 'Open prices only' (max ", gTkMax, " ticks/min). Use 'Every tick based on real ticks'.");
      TesterStop(); return false;
     }
   Print("Tick modelling OK (", gTkMax, " ticks in busiest minute) - trading enabled");
   return true;
  }

//+------------------------------------------------------------------+
//| TREND ENGINE (H4): ADX + CHOP + ATR volatility, trailing SL      |
//+------------------------------------------------------------------+
CTrade   tradeT;
long     gMagicT = 0;
int      hTADX = INVALID_HANDLE, hTATR = INVALID_HANDLE, hTEF = INVALID_HANDLE, hTES = INVALID_HANDLE;
datetime gTLastBar = 0;
double   tADX = 0, tADXOld = 0, tPDI = 0, tMDI = 0, tChop = 0, tATR = 0, tATRMed = 0, tEF = 0, tES = 0;
bool     tOkADX = false, tOkRise = false, tOkChop = false, tOkVol = false, tOkTrend = false;
int      tDir = 0, tTrades = 0, tWins = 0;
double   tNet = 0;
string   tState = "waiting for first closed H4 candle", tLast = "-";

double TBuf(int h, int b, int s) { double v[]; if(h == INVALID_HANDLE || CopyBuffer(h, b, s, 1, v) != 1) return EMPTY_VALUE; return v[0]; }

double TChop(int n)
  {
   double sumTR = 0, hh = -DBL_MAX, ll = DBL_MAX;
   for(int s = 1; s <= n; s++)
     {
      double h = iHigh(_Symbol, InpTTF, s), l = iLow(_Symbol, InpTTF, s), pc = iClose(_Symbol, InpTTF, s + 1);
      if(h <= 0 || l <= 0 || pc <= 0) return 100;
      sumTR += MathMax(h, pc) - MathMin(l, pc); hh = MathMax(hh, h); ll = MathMin(ll, l);
     }
   if(hh - ll <= 0 || sumTR <= 0) return 100;
   return 100.0 * MathLog10(sumTR / (hh - ll)) / MathLog10((double)n);
  }

double TATRMedian(int n)
  {
   double b[]; int got = CopyBuffer(hTATR, 0, 1, n, b);
   if(got < 20) return EMPTY_VALUE;
   ArraySort(b);
   return (got % 2 == 1) ? b[got / 2] : 0.5 * (b[got / 2 - 1] + b[got / 2]);
  }

bool TrendInit()
  {
   gMagicT = gMagic + InpTMagicOffset;
   tradeT.SetExpertMagicNumber(gMagicT);
   tradeT.SetDeviationInPoints(InpSlippage);
   tradeT.SetTypeFilling(gFill);
   if(!InpUseTrendEngine) { tState = "trend engine OFF"; return true; }
   hTADX = iADXWilder(_Symbol, InpTTF, 14);
   hTATR = iATR(_Symbol, InpTTF, 14);
   hTEF  = iMA(_Symbol, InpTTF, MathMax(2, InpTEMAFast), 0, MODE_EMA, PRICE_CLOSE);
   hTES  = iMA(_Symbol, InpTTF, MathMax(2, InpTEMASlow), 0, MODE_EMA, PRICE_CLOSE);
   return hTADX != INVALID_HANDLE && hTATR != INVALID_HANDLE && hTEF != INVALID_HANDLE && hTES != INVALID_HANDLE;
  }

void TrendRelease()
  {
   if(hTADX != INVALID_HANDLE) IndicatorRelease(hTADX);
   if(hTATR != INVALID_HANDLE) IndicatorRelease(hTATR);
   if(hTEF != INVALID_HANDLE)  IndicatorRelease(hTEF);
   if(hTES != INVALID_HANDLE)  IndicatorRelease(hTES);
  }

int TEvaluate()
  {
   tADX = TBuf(hTADX, 0, 1); tPDI = TBuf(hTADX, 1, 1); tMDI = TBuf(hTADX, 2, 1);
   tADXOld = InpTADXRise > 0 ? TBuf(hTADX, 0, 1 + InpTADXRise) : 0;
   tATR = TBuf(hTATR, 0, 1); tATRMed = TATRMedian(240); tEF = TBuf(hTEF, 0, 1); tES = TBuf(hTES, 0, 1);
   if(tADX == EMPTY_VALUE || tATR == EMPTY_VALUE || tATRMed == EMPTY_VALUE || tEF == EMPTY_VALUE || tES == EMPTY_VALUE)
     { tState = "trend indicators loading"; return 0; }
   double c = iClose(_Symbol, InpTTF, 1);
   tChop   = TChop(14);
   tOkADX  = tADX >= InpTADXMin;
   tOkRise = InpTADXRise <= 0 || tADX > tADXOld;
   tOkChop = tChop <= InpTChopMax;
   tOkVol  = tATR >= InpTVolMult * tATRMed;
   tDir    = tPDI > tMDI ? 1 : (tMDI > tPDI ? -1 : 0);
   tOkTrend = !InpTTrendFilter || (tDir == 1 && c > tEF && tEF > tES) || (tDir == -1 && c < tEF && tEF < tES);
   return (tOkADX && tOkRise && tOkChop && tOkVol && tOkTrend) ? tDir : 0;
  }

ulong TPos(int &dir)
  {
   dir = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != gMagicT) continue;
      dir = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      return t;
     }
   return 0;
  }

bool TSend(bool isBuy, double lot, double sl, double tp, string cmt)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_FOK; list[2] = ORDER_FILLING_IOC; list[3] = ORDER_FILLING_RETURN;
   sl = sl > 0 ? NormalizeDouble(sl, _Digits) : 0; tp = tp > 0 ? NormalizeDouble(tp, _Digits) : 0;
   for(int i = 0; i < 4; i++)
     {
      tradeT.SetTypeFilling(list[i]);
      double px = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
      bool r = isBuy ? tradeT.Buy(lot, _Symbol, px, sl, tp, cmt) : tradeT.Sell(lot, _Symbol, px, sl, tp, cmt);
      uint rc = tradeT.ResultRetcode();
      if(r && RcOK(rc)) return true;
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      Print("Trend order failed rc=", rc, " ", tradeT.ResultRetcodeDescription());
      break;
     }
   return false;
  }

bool TClose(ulong tk)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_FOK; list[2] = ORDER_FILLING_IOC; list[3] = ORDER_FILLING_RETURN;
   for(int i = 0; i < 4; i++)
     {
      tradeT.SetTypeFilling(list[i]);
      bool r = tradeT.PositionClose(tk, InpSlippage);
      if(r && RcOK(tradeT.ResultRetcode())) return true;
      if(tradeT.ResultRetcode() != TRADE_RETCODE_INVALID_FILL) break;
     }
   return false;
  }

void TModify(ulong tk, double ns, double tp, string why)
  {
   if(!PositionSelectByTicket(tk)) return;
   bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double cs = PositionGetDouble(POSITION_SL);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   ns = NormalizeDouble(ns, _Digits);
   if(isBuy ? ns <= cs + _Point * 0.5 : (cs > 0 && ns >= cs - _Point * 0.5)) return;      // tighten only
   if(isBuy ? ns > bid - lvl : ns < ask + lvl) { if(TClose(tk)) Print("Trend: closed at ", why, " (level already passed)"); return; }
   if(tradeT.PositionModify(tk, ns, tp)) Print("Trend ", why, ": SL -> ", DoubleToString(ns, _Digits));
  }

// on each closed trend candle: trailing / BE / time exit (same as the tested model)
void TManageOnBar()
  {
   int dir; ulong tk = TPos(dir);
   if(tk == 0 || !PositionSelectByTicket(tk)) return;
   double op = PositionGetDouble(POSITION_PRICE_OPEN), tp = PositionGetDouble(POSITION_TP);
   datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
   int bars = iBarShift(_Symbol, InpTTF, ot, false);
   if(InpTMaxHold > 0 && bars >= InpTMaxHold) { if(TClose(tk)) Print("Trend: time exit after ", bars, " candles"); return; }
   double R = GlobalVariableCheck(gGV + "T_R") ? GlobalVariableGet(gGV + "T_R") : 0;
   if(R <= 0) R = InpTSLATR * tATR;
   double a = TBuf(hTATR, 0, 1); if(a == EMPTY_VALUE || a <= 0) return;
   // best price since entry (closed candles)
   double best = op;
   for(int s = 1; s <= MathMax(1, bars); s++) best = dir > 0 ? MathMax(best, iHigh(_Symbol, InpTTF, s)) : MathMin(best, iLow(_Symbol, InpTTF, s));
   double prog = dir * (iClose(_Symbol, InpTTF, 1) - op) / R;
   if(InpTBEAtR > 0 && prog >= InpTBEAtR) TModify(tk, op, tp, "break-even");
   if(InpTTrailATR > 0 && prog >= InpTTrailStartR) TModify(tk, dir > 0 ? best - InpTTrailATR * a : best + InpTTrailATR * a, tp, "trailing");
  }

void TTryEntry(int sig)
  {
   if(sig == 0) return;
   bool isBuy = sig > 0;
   string why;
   if(gDDLock)  { tState = "signal blocked: DRAWDOWN LOCK"; return; }
   if(gDayStop) { tState = "signal blocked: daily loss stop"; return; }
   if(!SeedAllowedCommon(TimeCurrent(), why)) { tState = "signal blocked: " + why; return; }
   if(!SeedTimeOK(isBuy, TimeCurrent())) { tState = "signal outside seed time"; return; }
   if(InpTUseSessions && !SessionOK()) { tState = "signal outside sessions"; return; }
   if(gAIOn && gAIFresh && InpAILinkMode && gAIMode == AI_PAUSE) { tState = "signal blocked: AI PAUSE"; return; }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double R = InpTSLATR * tATR;
   if((ask - bid) > 0.25 * R) { tState = "signal skipped: spread too high"; return; }
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0 || ts <= 0) return;
   double mult = AIRiskMult(); if(mult <= 0) { tState = "AI risk 0"; return; }
   double lot = NormLotRaw(AccountInfoDouble(ACCOUNT_BALANCE) * InpTRiskPct / 100.0 / (R / ts * tv) * mult, InpMaxLot);
   double e = isBuy ? ask : bid, sl = e - (isBuy ? 1 : -1) * R, tp = InpTSafetyTPR > 0 ? e + (isBuy ? 1 : -1) * InpTSafetyTPR * R : 0;
   if(TSend(isBuy, lot, sl, tp, InpComment + "T " + (isBuy ? "BUY" : "SELL")))
     {
      GlobalVariableSet(gGV + "T_R", R);
      tLast = StringFormat("%s %.2f @ %s SL %s | ADX %.1f CHOP %.1f ATR %.2fx", isBuy ? "BUY" : "SELL", lot, DoubleToString(e, _Digits),
                           DoubleToString(sl, _Digits), tADX, tChop, tATR / tATRMed);
      Print("TREND ENGINE entry: ", tLast);
      SigArrow(isBuy, TimeCurrent(), e);
      tState = "trend trade opened";
     }
  }

void TrendTick()
  {
   if(!InpUseTrendEngine) return;
   datetime bt = iTime(_Symbol, InpTTF, 0);
   if(bt == 0 || bt == gTLastBar || iBars(_Symbol, InpTTF) < 260) return;
   gTLastBar = bt;
   int sig = TEvaluate();
   TManageOnBar();
   int dir;
   if(TPos(dir) > 0) tState = "trend trade open - trailing SL manages the exit";
   else if(sig != 0) TTryEntry(sig);
   else tState = "no trend signal on last closed H4 candle";
  }

void TStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < (gTester ? 3600 : 30)) return;
   last = TimeCurrent();
   if(!HistorySelect(TimeCurrent() - 120 * 86400, TimeCurrent() + 60)) return;
   tTrades = 0; tWins = 0; tNet = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != gMagicT || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      tTrades++; tNet += p; if(p > 0) tWins++;
     }
  }

void TDraw()
  {
   if(!gDraw) return;
   int dir; ulong tk = TPos(dir); double op = 0, sl = 0, tp = 0;
   if(tk > 0 && PositionSelectByTicket(tk)) { op = PositionGetDouble(POSITION_PRICE_OPEN); sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
   HL("T_BE", op, InpBEClr, 3, STYLE_SOLID, "TREND entry / BE");
   HL("T_SL", sl, clrRed, 4, STYLE_SOLID, "TREND trailing SL");
   HL("T_TP", tp, dir > 0 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, "TREND TP");
  }

string TOk(bool b) { return b ? "OK" : "--"; }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   DetectSymbol();
   if(!gIsGold) Print("NOTE: SRK Gold Trend+Grid Hybrid was tested on XAUUSD. Current symbol: ", _Symbol);
   PFX     = "SRKGL_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKGL_" + _Symbol + "_" + IntegerToString(gMagic) + "_";
   trade.SetExpertMagicNumber(gMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   gEmaH = iMA(_Symbol, InpTF, MathMax(2, InpEMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   gRsiH = iRSI(_Symbol, InpTF, MathMax(2, InpRSIPeriod), PRICE_CLOSE);
   gAtrH = iATR(_Symbol, InpTF, 14);
   if(gEmaH == INVALID_HANDLE || gRsiH == INVALID_HANDLE || gAtrH == INVALID_HANDLE || !RegimeInit() || !GridInit() || !TrendInit())
     { Print("Indicator handle failed"); return INIT_FAILED; }
   LoadSess();
   UpdateGMTOffset();
   AIInit(gIsGold ? "XAUUSD" : (gIsBTC ? "BTCUSD" : _Symbol));
   AIPoll(true);
   gPeak = MathMax(GVG("PEAK"), AccountInfoDouble(ACCOUNT_EQUITY));
   gDDLock = GVG("DDLOCK") > 0.5;
   if(InpResetDDLock) { gDDLock = false; GVS("DDLOCK", 0); gPeak = AccountInfoDouble(ACCOUNT_EQUITY); GVS("PEAK", gPeak); Print("Drawdown lock reset"); }
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   EventSetTimer(1);
   UpdateState();
   Print(StringFormat("Trend engine %s | %s | magic %I64d | trail %.1f ATR after +%.1fR", InpUseTrendEngine ? "ON" : "OFF", EnumToString(InpTTF), gMagicT, InpTTrailATR, InpTTrailStartR));
   Print(StringFormat("SRK GOLD LTF TREND+GRID started | %s %s | %d stages, gap %.1f ATR, worst full basket %.1f units (ATR x seed lot) | magic %I64d",
         _Symbol, EnumToString(InpTF), InpMaxStages, InpGapBase, WorstUnits(), gMagic));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(gEmaH != INVALID_HANDLE) IndicatorRelease(gEmaH);
   if(gRsiH != INVALID_HANDLE) IndicatorRelease(gRsiH);
   if(gAtrH != INVALID_HANDLE) IndicatorRelease(gAtrH);
   RegimeRelease();
   GridRelease();
   TrendRelease();
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   AIPoll();
   if(InpUseNews) UpdateNews(TimeCurrent());
   DrawDashboard();
  }

void OnTick()
  {
   if(!EveryTickOK()) return;
   datetime now = TimeCurrent();
   if(InpUseNews && !gTester && now - gLastNewsLoad > 3600) LoadNewsLive();
   if(InpUseNews) UpdateNews(now);
   UpdateGMTOffset();
   UpdateRisk();
   gGridAdds = RangeAllowed();
   ManageGrid(true);
   ManageGrid(false);
   TrackBaskets();
   datetime bt = iTime(_Symbol, InpTF, 0);
   if(bt != 0 && bt != gLastBarTF && iBars(_Symbol, InpTF) > 120)
     {
      gLastBarTF = bt;
      OnNewBar();
     }
   TrendTick();
   TStats();
   TDraw();
   DrawDashboard();
  }
//+------------------------------------------------------------------+

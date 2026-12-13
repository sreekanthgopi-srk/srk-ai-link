//+------------------------------------------------------------------+
//|                                   SRK_Gold_RSI8_Scalper_EA.mq5   |
//|  Gold RSI scalping (video strategy "correct RSI settings for     |
//|  gold scalping"), SRK ALGOS.                                     |
//|  - Trend on the higher TF (M30 / H1): HH-HL = up, LH-LL = down   |
//|    (or moving average mode).                                     |
//|  - Entry TF M1 / M5, RSI 8 on HLC3 (typical price).              |
//|  - BUY  (uptrend):  RSI pulled back to <= 40, turns up, bullish  |
//|    candle closes -> buy.                                         |
//|  - SELL (downtrend): RSI rallied to >= 60, turns down, bearish   |
//|    candle closes -> sell.                                        |
//|  - SL beyond the recent swing, TP = R multiple, time exit.       |
//|  SRK test (gold M1, 1 year): video rules ~ +0.03R (break-even).  |
//|  Best variant tested: H1 EMA trend, RSI 14 close, 30/70, ATR SL, |
//|  TP 2R ~ +0.15R. All of these are selectable inputs.             |
//|  v1.01: defaults = best tested variant (H1 EMA50 trend, RSI 14   |
//|  close, 30/70, SL 1.5 ATR, TP 2R). Video settings still inputs.  |
//|  v1.02: back to the ORIGINAL VIDEO settings (M30 structure, RSI 8 |
//|  HLC3, 40/60, candle close). No ATR / time exit in video mode.   |
//|  v1.03: basket profit close = $2 per 0.01 lot (per side).        |
//|  v1.04: 8 basket exit modes ($/lot, points, per-leg, LIFO,       |
//|  trailing, half+trail, ATR, time decay).                         |
//|  v1.05: ONLY the basket options vs v1.03 - strategy, entries and |
//|  grid average TP exactly as v1.03 (chop option removed).         |
//|  v1.06: + MULTI TP basket mode (3 staged targets, partial close). |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.06"
#property description "SRK Gold RSI8 Scalper: higher-TF trend + RSI 8 (HLC3) 40/60 pullback entries on M1/M5, with SRK standard add-ons and 10 dashboard styles."
#property description "Backtest: Every tick based on real ticks, chart = entry TF (M1)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
enum ENUM_TRENDMODE { TM_STRUCTURE = 0, TM_EMA = 1, TM_OFF = 2 };
enum ENUM_RSISRC    { RS_HLC3 = 0, RS_CLOSE = 1, RS_OHLC4 = 2 };
enum ENUM_SLMODE    { SL_SWING = 0, SL_ATR = 1, SL_FIXED = 2 };
enum ENUM_RL_LOT    { RL_FIXED = 0, RL_RISK = 1 };
enum ENUM_GLOT      { GL_LINEAR = 0, GL_MARTI = 1, GL_FIB = 2, GL_LIN_MARTI = 3, GL_LIN_FIB = 4, GL_FIXED = 5 };
enum ENUM_BASKETX  { BX_USD_PER_LOT = 0, BX_POINTS_AVG = 1, BX_PER_LEG = 2, BX_LIFO = 3, BX_TRAIL = 4, BX_HALF_TRAIL = 5, BX_ATR = 6, BX_TIME_DECAY = 7, BX_MULTI_TP = 8 };
enum ENUM_THEME     { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };

input group "===== Trend (higher timeframe) ====="
input ENUM_TIMEFRAMES InpTrendTF   = PERIOD_M30;   // Trend timeframe (video: M30 or H1)
input ENUM_TRENDMODE  InpTrendMode = TM_STRUCTURE; // Trend mode: price structure HH/HL (video) / moving average / off
input int    InpSwingK             = 3;      // Structure: swing strength (bars each side)
input int    InpTrendMAPeriod      = 50;     // MA mode: EMA period
input int    InpTrendMASlope       = 5;      // MA mode: EMA must rise / fall vs N bars ago

input group "===== RSI entry (entry timeframe) ====="
input ENUM_TIMEFRAMES InpEntryTF   = PERIOD_M1;  // Entry timeframe (video: M1 or M5)
input int    InpRSIPeriod          = 8;      // RSI period (video: 7-9, 8 recommended)
input ENUM_RSISRC InpRSISource     = RS_HLC3; // RSI source (video: average of high, low, close)
input double InpBuyLevel           = 40;     // Uptrend: RSI pullback level (video 40)
input double InpSellLevel          = 60;     // Downtrend: RSI rally level (video 60)
input int    InpLevelLookback      = 3;      // RSI must have touched the level within the last N bars
input bool   InpNeedCandle         = true;   // Need a bullish / bearish candle close (video)

input group "===== Exit ====="
input ENUM_SLMODE InpSLMode        = SL_SWING; // SL: recent pullback swing (video has no SL rule) / ATR / fixed points
input int    InpSwingBars          = 6;      // Swing SL: lowest low / highest high of last N bars
input int    InpSLBufPts           = 20;     // Swing SL buffer beyond the swing (points, 20 = $0.20)
input double InpSLATR              = 1.5;    // ATR SL: x ATR(14) of the entry TF
input int    InpSLFixedPts         = 300;    // Fixed SL (points)
input int    InpMinSLPts           = 30;     // Skip trade if SL distance < this (points)
input int    InpMaxSLPts           = 500;    // Skip trade if SL distance > this (points)
input double InpTPR                = 1.5;    // TP = R multiple of the SL distance (video has no TP rule)
input int    InpMaxHoldBars        = 0;      // Time exit after N entry-TF bars (0 = off; not in the video)
input bool   InpOneTrade           = true;   // One trade at a time

input group "===== Basket profit (exit mode) ====="
input bool   InpUseBasketTP        = true;   // Basket profit management ON (per side, incl. grid legs)
input ENUM_BASKETX InpBasketMode   = BX_USD_PER_LOT; // Exit mode: $/0.01 lot | points | per-leg | LIFO | trailing | half+trail | ATR | time decay | MULTI TP
input double InpBasketUSDPer001    = 2.0;    // $ per 0.01 lot target (used by $, trailing, half+trail, time decay; 0.03 lots -> $6)
input int    InpBasketPts          = 200;    // POINTS mode: basket TP from average price (points)
input int    InpLegTPPts           = 300;    // PER-LEG / LIFO: each leg's own TP (points; tip: = grid gap)
input bool   InpLegAlsoUSD         = true;   // PER-LEG / LIFO: also close the whole side at the $ target
input double InpTrailLockPct       = 65;     // TRAILING: after the target, lock this % of the peak profit
input double InpHalfClosePct       = 50;     // HALF+TRAIL: close this % of the lots at the target, trail the rest
input double InpBasketATR          = 0.8;    // ATR mode: target distance from average = x ATR(14) of the entry TF
input int    InpDecayStartBars     = 30;     // TIME DECAY: target starts falling after N entry-TF bars
input int    InpDecayBars          = 60;     // TIME DECAY: ... reaching the minimum after N more bars
input double InpDecayMinUSD        = 0.3;    // TIME DECAY: minimum $ per 0.01 lot (break-even + small)
input double InpMTP1USD            = 2.0;    // MULTI TP: target 1 - $ per 0.01 lot
input double InpMTP1Pct            = 33;     // MULTI TP: close % of the basket lots at target 1
input double InpMTP2USD            = 4.0;    // MULTI TP: target 2 - $ per 0.01 lot
input double InpMTP2Pct            = 33;     // MULTI TP: close % of the basket lots at target 2
input double InpMTP3USD            = 6.0;    // MULTI TP: target 3 - $ per 0.01 lot (closes ALL that is left)
input bool   InpMTPBEAfter1        = true;   // MULTI TP: after target 1, close the rest if profit falls back to 0 (break-even)

input group "===== Risk ====="
input ENUM_RL_LOT InpLotMode       = RL_FIXED; // Lot mode
input double InpFixedLot           = 0.01;   // Fixed lot
input double InpRiskPct            = 1.0;    // Risk % per trade (risk mode)
input double InpMaxLot             = 5.0;    // Max lot
input int    InpMaxSpreadPts       = 40;     // Max spread (points, 40 = $0.40)
input int    InpMaxTradesDay       = 0;      // Max trades per day (0 = unlimited)
input double InpMaxDailyLossPct    = 0;      // Daily loss limit % (0 = off)
input long   InpMagic              = 2026121500; // Magic number
input int    InpSlippage           = 30;     // Max slippage (points)
input string InpComment            = "SRKRSI8"; // Order comment

input group "===== Grid add-on (standard, OFF) ====="
input bool   InpUseGrid          = false;  // Add legs when a trade goes against you
input bool   InpGridNoSL         = true;   // Grid ON: trades open without SL
input ENUM_GLOT InpGridLotMode   = GL_LINEAR; // Lot mode: Linear / Martingale / Fibonacci / Lin+Marti / Lin+Fib / Fixed
input int    InpGridGapPts       = 300;    // Gap between legs (points)
input int    InpGridMaxLegs      = 4;      // Max legs (incl. first)
input double InpGridLotInc       = 0.01;   // Linear increase per leg
input double InpGridMult         = 1.5;    // Martingale multiplier
input int    InpGridLinLegs      = 3;      // Linear legs before Marti/Fib switch
input int    InpGridTPPts        = 200;    // Basket TP from average (points)
input int    InpGridHardSLPts    = 0;      // Hard SL beyond last leg at max legs (points, 0 = off)
input bool   InpPairClose        = false;  // Floating-loss pair close (best + worst leg)
input double InpPairProfit       = 1.0;    // Pair close when best + worst >= $

input group "===== News ====="
input bool   InpUseNews          = true;   // High-impact news filter
input bool   InpNewsGlobal       = false;  // Global (all currencies)
input string InpNewsCurrencies   = "USD";  // Currencies (comma list)
input int    InpNewsBeforeMin    = 30;     // Block N min before
input int    InpNewsAfterMin     = 30;     // Block N min after
input string InpNewsCSV          = "SRK_News_History.csv"; // Backtest news file (Common\Files)

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap
input bool          InpTradeOutside    = false;       // Allow trades outside all sessions
input bool          InpSydOn    = false;   // Sydney: enable
input string        InpSydStart = "22:00"; // Sydney start (GMT)
input string        InpSydEnd   = "07:00"; // Sydney end (GMT)
input double        InpSydLot   = 0.01;    // Sydney lot
input bool          InpTokOn    = true;    // Tokyo: enable
input string        InpTokStart = "00:00"; // Tokyo start (GMT)
input string        InpTokEnd   = "09:00"; // Tokyo end (GMT)
input double        InpTokLot   = 0.01;    // Tokyo lot
input bool          InpLonOn    = true;    // London: enable
input string        InpLonStart = "08:00"; // London start (GMT)
input string        InpLonEnd   = "17:00"; // London end (GMT)
input double        InpLonLot   = 0.01;    // London lot
input bool          InpNYOn     = true;    // New York: enable
input string        InpNYStart  = "13:00"; // New York start (GMT)
input string        InpNYEnd    = "22:00"; // New York end (GMT)
input double        InpNYLot    = 0.01;    // New York lot
input bool          InpOvlOn    = false;   // London/NY overlap: own lot
input string        InpOvlStart = "13:00"; // Overlap start (GMT)
input string        InpOvlEnd   = "17:00"; // Overlap end (GMT)
input double        InpOvlLot   = 0.01;    // Overlap lot
input bool          InpSessionLots = false; // Fixed mode: use session lots

input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy entry time window
input string InpBuySeedStart    = "00:00"; // Buy start (server)
input string InpBuySeedEnd      = "23:59"; // Buy end (server)
input bool   InpUseSellSeedTime = false;   // Use sell entry time window
input string InpSellSeedStart   = "00:00"; // Sell start (server)
input string InpSellSeedEnd     = "23:59"; // Sell end (server)
input bool   InpFridayStop      = true;    // Friday: no new trades after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = true;    // No new trades on CME holidays (2026-2036)
input bool   InpRequireRealTicks= true;    // Backtest: stop if not real ticks

input group "===== Dashboard & Lines ====="
input bool   InpShowDash  = true;          // Show dashboard
input ENUM_THEME InpTheme = TH_OCEAN;      // Dashboard style (10 styles, STYLE button cycles)
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy TP line
input color  InpSellTPClr = clrTomato;     // Sell TP line
input color  InpBEClr     = clrGold;       // Entry / BE line
#define InpTF InpEntryTF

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
//| GV store                                                         |
//+------------------------------------------------------------------+
string gGV = "";
void   DrawDashboard();
void   ThemeClick();
bool   ExtraClick(string sparam);
void   GVS(string k, double v) { GlobalVariableSet(gGV + k, v); }
double GVG(string k)            { string n = gGV + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
bool   GVX(string k)            { return GlobalVariableCheck(gGV + k); }
//+------------------------------------------------------------------+
//| Sessions (GMT)                                                   |
//+------------------------------------------------------------------+
bool   gDashForce = false;
string gSessBtnName[6] = {"SESSIONS", "SYDNEY", "TOKYO", "LONDON", "NEW YORK", "OVERLAP"};
void   DrawSessButtons(int row);
bool   gUseSess = true;   // runtime session master switch (dashboard button)
bool   gSOn[5];           // runtime Sydney/Tokyo/London/NY/Overlap switches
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
   SessCheck(gSOn[3],  InpNYStart,  InpNYEnd,  InpNYLot,  "NewYork", g, n, best);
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

//+------------------------------------------------------------------+
//| Dashboard session switches (clickable)                           |
//+------------------------------------------------------------------+

void SaveSess()
  {
   GVS("SESS_ALL", gUseSess ? 1 : 0);
   for(int i = 0; i < 5; i++) GVS("SESS_" + IntegerToString(i), gSOn[i] ? 1 : 0);
  }

void LoadSess()
  {
   gUseSess = InpUseSessions;
   gSOn[0] = InpSydOn; gSOn[1] = InpTokOn; gSOn[2] = InpLonOn; gSOn[3] = InpNYOn; gSOn[4] = InpOvlOn;
   // keep last clicked state across chart / timeframe reloads, but new inputs always win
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
   ObjectSetInteger(0, n, OBJPROP_YSIZE, 20);
   ObjectSetString(0, n, OBJPROP_TEXT, gSessBtnName[idx] + (on ? " ON" : " OFF"));
   color bg = on ? (active ? C'0,120,60' : C'60,80,70') : C'120,30,30';
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, clrDimGray);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

void DrawSessButtons(int row)
  {
   int y = InpDashY + 8 + row * 17;
   int x = InpDashX + 8;
   SessButton(0, x, y, 100);
   for(int i = 1; i <= 5; i++) SessButton(i, x + 104 + (i - 1) * 86, y, 82);
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam == PFX + "THEMEBTN") { ThemeClick(); ObjectSetInteger(0, sparam, OBJPROP_STATE, false); return; }
   if(ExtraClick(sparam)) { ObjectSetInteger(0, sparam, OBJPROP_STATE, false); gDashForce = true; DrawDashboard(); return; }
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

string SessText()
  {
   if(!gUseSess) return "Sessions: OFF (all day)  - click SESSIONS to turn on";
   SessionLot();
   return StringFormat("Sessions: ON | now: %s | GMT offset %+.1fh", gSessNames, gGMTOffSec / 3600.0);
  }
//| Dashboard: 10 styles                                             |
//+------------------------------------------------------------------+
int  gTheme = 0;
struct Theme { string name, font, sep; int size; color bg, border, title, text, dim, good, bad, warn, accent, head; bool upper; };
Theme TH;

void SetTheme(int k)
  {
   gTheme = (k % 10 + 10) % 10;
   switch(gTheme)
     {
      case 0: TH.name = "Midnight"; TH.font = "Consolas";       TH.size = 9;  TH.sep = " | ";  TH.bg = C'18,22,30';   TH.border = C'60,70,90';    TH.head = C'30,38,55';   TH.title = clrGold;        TH.text = clrWhite;      TH.dim = clrSilver;      TH.good = clrLime;       TH.bad = clrTomato;     TH.warn = clrOrange;      TH.accent = clrAqua;        TH.upper = true;  break;
      case 1: TH.name = "Ocean";    TH.font = "Segoe UI";       TH.size = 9;  TH.sep = "  ::  "; TH.bg = C'8,30,50';  TH.border = C'30,90,130';   TH.head = C'12,50,80';   TH.title = C'120,210,255'; TH.text = C'220,240,255'; TH.dim = C'140,180,205'; TH.good = C'80,230,200'; TH.bad = C'255,110,110'; TH.warn = C'255,200,90'; TH.accent = C'90,170,255'; TH.upper = false; break;
      case 2: TH.name = "Forest";   TH.font = "Calibri";        TH.size = 10; TH.sep = " - ";  TH.bg = C'14,32,20';   TH.border = C'50,100,60';   TH.head = C'22,50,30';   TH.title = C'190,230,120'; TH.text = C'230,245,225'; TH.dim = C'160,190,160'; TH.good = C'120,240,120'; TH.bad = C'240,120,90'; TH.warn = C'240,210,90'; TH.accent = C'150,220,180'; TH.upper = false; break;
      case 3: TH.name = "Sunset";   TH.font = "Tahoma";         TH.size = 9;  TH.sep = " / ";  TH.bg = C'40,18,24';   TH.border = C'140,60,60';   TH.head = C'70,28,36';   TH.title = C'255,170,90';  TH.text = C'255,235,220'; TH.dim = C'210,170,160'; TH.good = C'255,220,120'; TH.bad = C'255,90,110'; TH.warn = C'255,150,60'; TH.accent = C'255,130,170'; TH.upper = true;  break;
      case 4: TH.name = "Royal";    TH.font = "Verdana";        TH.size = 8;  TH.sep = "  >  "; TH.bg = C'26,16,48';  TH.border = C'110,80,170';  TH.head = C'45,28,80';   TH.title = C'230,190,255'; TH.text = C'240,235,255'; TH.dim = C'180,165,210'; TH.good = C'150,255,190'; TH.bad = C'255,120,160'; TH.warn = C'255,210,120'; TH.accent = C'170,150,255'; TH.upper = true;  break;
      case 5: TH.name = "Carbon";   TH.font = "Courier New";    TH.size = 9;  TH.sep = " ~ ";  TH.bg = C'22,22,22';   TH.border = C'90,90,90';    TH.head = C'40,40,40';   TH.title = C'230,230,230'; TH.text = C'210,210,210'; TH.dim = C'140,140,140'; TH.good = C'130,220,130'; TH.bad = C'230,100,100'; TH.warn = C'230,190,90'; TH.accent = C'120,190,230'; TH.upper = true;  break;
      case 6: TH.name = "Paper";    TH.font = "Arial";          TH.size = 9;  TH.sep = " || "; TH.bg = C'245,244,238'; TH.border = C'170,170,160'; TH.head = C'225,222,210'; TH.title = C'40,40,90';    TH.text = C'30,30,30';    TH.dim = C'90,90,90';    TH.good = C'0,130,60';    TH.bad = C'190,30,30';   TH.warn = C'200,110,0';   TH.accent = C'0,90,170';    TH.upper = false; break;
      case 7: TH.name = "Matrix";   TH.font = "Lucida Console"; TH.size = 9;  TH.sep = " # ";  TH.bg = C'0,12,0';     TH.border = C'0,90,0';      TH.head = C'0,30,0';     TH.title = C'120,255,120'; TH.text = C'80,230,80';   TH.dim = C'40,150,40';   TH.good = C'170,255,170'; TH.bad = C'255,80,80';   TH.warn = C'220,255,80';  TH.accent = C'0,255,160';   TH.upper = true;  break;
      case 8: TH.name = "Gold";     TH.font = "Trebuchet MS";   TH.size = 9;  TH.sep = "  *  "; TH.bg = C'30,24,10';  TH.border = C'160,130,50';  TH.head = C'60,48,18';   TH.title = C'255,215,90';  TH.text = C'250,240,210'; TH.dim = C'200,180,130'; TH.good = C'170,240,120'; TH.bad = C'255,110,90'; TH.warn = C'255,190,60'; TH.accent = C'255,225,150'; TH.upper = true;  break;
      case 9: TH.name = "Neon";     TH.font = "Bahnschrift";    TH.size = 10; TH.sep = " + ";  TH.bg = C'10,10,24';   TH.border = C'255,0,160';   TH.head = C'30,10,50';   TH.title = C'0,255,255';   TH.text = C'240,240,255'; TH.dim = C'160,160,200'; TH.good = C'57,255,20';   TH.bad = C'255,40,120';  TH.warn = C'255,230,0';   TH.accent = C'255,0,200';   TH.upper = true;  break;
     }
   GlobalVariableSet(gGV + "THEME", gTheme);
  }

void ThemeClick()
  {
   SetTheme(gTheme + 1);
   ObjectsDeleteAll(0, PFX + "D_");
   ObjectDelete(0, PFX + "THEMEBTN");
   Print("Dashboard style -> ", TH.name);
   gDashForce = true;
   DrawDashboard();
  }

int RowH() { return TH.size + 8; }

void TLbl(int row, string txt, color clr)
  {
   string n = PFX + "D_L" + IntegerToString(row);
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX + 12);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, InpDashY + 8 + row * RowH());
   ObjectSetString(0, n, OBJPROP_FONT, row == 0 ? TH.font + " Bold" : TH.font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, row == 0 ? TH.size + 1 : TH.size);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
  }

void TRect(string name, int x, int y, int w, int h, color bg, color border)
  {
   string n = PFX + "D_" + name;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, false);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);     ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);  ObjectSetInteger(0, n, OBJPROP_COLOR, border);
  }

void ThemeButton(int row)
  {
   string n = PFX + "THEMEBTN";
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_ZORDER, 10);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX + 8 + 104 + 5 * 86 + 6);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, InpDashY + 8 + row * RowH());
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 120); ObjectSetInteger(0, n, OBJPROP_YSIZE, 20);
   ObjectSetString(0, n, OBJPROP_FONT, "Consolas"); ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, n, OBJPROP_TEXT, StringFormat("STYLE %d/10: %s", gTheme + 1, TH.name));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, TH.head); ObjectSetInteger(0, n, OBJPROP_COLOR, TH.title);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, TH.border); ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

string U(string s) { if(TH.upper) StringToUpper(s); return s; }

string HM2(datetime t) { return TimeToString(t, TIME_MINUTES); }
//+------------------------------------------------------------------+
//| RSI scalper engine                                               |
//+------------------------------------------------------------------+
double   gPt = 0.01;
int      hRSI = INVALID_HANDLE, hATR = INVALID_HANDLE, hEMA = INVALID_HANDLE;
int      gTrend = 0, gTradesToday = 0, gWins = 0, gLosses = 0, gSignals = 0;
double   gR1 = 50, gR2 = 50, gATR = 0, gSpreadPts = 0, gDayBal = 0, gDayPnL = 0;
bool     gHalted = false, gHistDirty = true;
datetime gEntryBar = 0, gLastTrendBar = 0, gDayKey = 0;
string   gSigTxt = "-", gTrendTxt = "-", gBlockTxt = "-";

bool ExtraClick(string sparam) { return false; }

ENUM_APPLIED_PRICE RSIPrice() { return InpRSISource == RS_CLOSE ? PRICE_CLOSE : (InpRSISource == RS_OHLC4 ? PRICE_WEIGHTED : PRICE_TYPICAL); }

//--- higher-TF trend: structure HH/HL (state machine like the test) or EMA slope
void UpdateTrend()
  {
   datetime tb = iTime(_Symbol, InpTrendTF, 0);
   if(tb == gLastTrendBar) return;
   gLastTrendBar = tb;
   if(InpTrendMode == TM_OFF) { gTrend = 0; gTrendTxt = "OFF (both directions)"; return; }
   if(InpTrendMode == TM_EMA)
     {
      double e[]; ArraySetAsSeries(e, true);
      if(CopyBuffer(hEMA, 0, 1, InpTrendMASlope + 1, e) < InpTrendMASlope + 1) return;
      double c = iClose(_Symbol, InpTrendTF, 1);
      gTrend = (c > e[0] && e[0] > e[InpTrendMASlope]) ? 1 : ((c < e[0] && e[0] < e[InpTrendMASlope]) ? -1 : 0);
      gTrendTxt = StringFormat("%s EMA%d %s (close %s)", EnumToString(InpTrendTF), InpTrendMAPeriod, gTrend > 0 ? "UP" : (gTrend < 0 ? "DOWN" : "FLAT"), DoubleToString(c, _Digits));
      return;
     }
   MqlRates r[]; ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpTrendTF, 1, 300, r);
   int k = MathMax(1, InpSwingK);
   if(n < 4 * k + 5) return;
   double sh = 0, sl = 0, ph = 0, pl = 0; int st = 0;
   for(int i = 0; i < n; i++)
     {
      int j = i - k;
      if(j >= k)
        {
         bool isH = true, isL = true;
         for(int m = j - k; m <= j + k; m++) { if(r[m].high > r[j].high) isH = false; if(r[m].low < r[j].low) isL = false; }
         if(isH) { ph = sh; sh = r[j].high; }
         if(isL) { pl = sl; sl = r[j].low; }
        }
      if(ph > 0 && pl > 0)
        {
         if(sh > ph && sl > pl) st = 1;
         else if(sh < ph && sl < pl) st = -1;
        }
     }
   gTrend = st;
   gTrendTxt = StringFormat("%s structure %s | last swing H %s (prev %s) L %s (prev %s)", EnumToString(InpTrendTF), st > 0 ? "UP (HH+HL)" : (st < 0 ? "DOWN (LH+LL)" : "unclear"),
                            DoubleToString(sh, _Digits), DoubleToString(ph, _Digits), DoubleToString(sl, _Digits), DoubleToString(pl, _Digits));
  }

int CountPos()
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) n++; }
   return n;
  }

double DayRealized()
  {
   double real = 0;
   if(HistorySelect(gDayKey, TimeCurrent() + 60))
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0 || HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic || HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;
         real += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP) + HistoryDealGetDouble(t, DEAL_COMMISSION);
        }
   return real;
  }

double gDayReal = 0;
void DailyGuard()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayKey) { gDayKey = day; gDayBal = AccountInfoDouble(ACCOUNT_BALANCE); gTradesToday = 0; gWins = 0; gLosses = 0; gSignals = 0; gHalted = false; gHistDirty = true; }
   if(gHistDirty) { gHistDirty = false; gDayReal = DayRealized(); }
   double fl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) fl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP); }
   gDayPnL = gDayReal + fl;
   if(!gHalted && InpMaxDailyLossPct > 0 && gDayBal > 0 && gDayPnL <= -gDayBal * InpMaxDailyLossPct / 100.0)
     {
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) ClosePos(t); }
      gHalted = true; Print("DAILY LOSS LIMIT hit - halted until next server day");
     }
  }

bool EntryAllowed(bool isBuy, string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   if(gHalted) { why = "daily loss limit"; return false; }
   if(InpMaxTradesDay > 0 && gTradesToday >= InpMaxTradesDay) { why = "max trades today"; return false; }
   if(InpOneTrade && CountPos() > 0 && !InpUseGrid) { why = "trade already open"; return false; }
   if(InpUseGrid && CountPos() > 0) { why = "grid basket open"; return false; }
   if(gSpreadPts > InpMaxSpreadPts) { why = StringFormat("spread %.0f > %d", gSpreadPts, InpMaxSpreadPts); return false; }
   if(InpUseNews && gNewsBlock) { why = "news window"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(isBuy, now)) { why = isBuy ? "outside buy time" : "outside sell time"; return false; }
   why = "OK"; return true;
  }

double LotFor(double R)
  {
   if(InpLotMode == RL_RISK)
     {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv <= 0 || ts <= 0 || R <= 0) return 0;
      return NormLotRaw(AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 / (R / ts * tv), InpMaxLot);
     }
   double l = InpFixedLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) l = gSessLot; }
   return NormLotRaw(l, InpMaxLot);
  }

//--- signal on each new entry-TF bar (bar 1 = just closed)
void OnNewBar()
  {
   double r[]; ArraySetAsSeries(r, true);
   int need = InpLevelLookback + 2;
   if(CopyBuffer(hRSI, 0, 1, need, r) < need) return;      // r[0] = bar 1
   gR1 = r[0]; gR2 = r[1];
   double mn = 100, mx = 0;
   for(int k = 1; k <= InpLevelLookback; k++) { mn = MathMin(mn, r[k]); mx = MathMax(mx, r[k]); }
   double o1 = iOpen(_Symbol, InpEntryTF, 1), c1 = iClose(_Symbol, InpEntryTF, 1);
   int s = 0;
   bool upOK = InpTrendMode == TM_OFF || gTrend == 1, dnOK = InpTrendMode == TM_OFF || gTrend == -1;
   if(upOK && mn <= InpBuyLevel && r[0] > r[1] && (!InpNeedCandle || c1 > o1)) s = 1;
   else if(dnOK && mx >= InpSellLevel && r[0] < r[1] && (!InpNeedCandle || c1 < o1)) s = -1;
   if(s == 0) return;
   gSignals++;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), spr = ask - bid;
   double e = s > 0 ? ask : bid, slp = 0;
   if(InpSLMode == SL_SWING)
     {
      double lo = DBL_MAX, hi = -DBL_MAX;
      for(int k = 1; k <= InpSwingBars; k++) { lo = MathMin(lo, iLow(_Symbol, InpEntryTF, k)); hi = MathMax(hi, iHigh(_Symbol, InpEntryTF, k)); }
      slp = s > 0 ? lo - InpSLBufPts * gPt : hi + InpSLBufPts * gPt + spr;
     }
   else if(InpSLMode == SL_ATR) slp = e - s * InpSLATR * gATR;
   else slp = e - s * InpSLFixedPts * gPt;
   double R = s * (e - slp);
   gSigTxt = StringFormat("%s signal %s | RSI %.1f -> %.1f (level %s) | SL %.0f pts", s > 0 ? "BUY" : "SELL", TimeToString(iTime(_Symbol, InpEntryTF, 1), TIME_MINUTES),
                          r[1], r[0], s > 0 ? DoubleToString(InpBuyLevel, 0) : DoubleToString(InpSellLevel, 0), R / gPt);
   if(R < InpMinSLPts * gPt || R > InpMaxSLPts * gPt) { gBlockTxt = StringFormat("SL %.0f pts outside %d-%d", R / gPt, InpMinSLPts, InpMaxSLPts); return; }
   string why;
   if(!EntryAllowed(s > 0, why)) { gBlockTxt = why; return; }
   double lot = LotFor(R);
   if(lot <= 0) return;
   double tp = e + s * InpTPR * R;
   double useSL = (InpUseGrid && InpGridNoSL) ? 0 : slp;
   if(SendMarket(s > 0, lot, useSL, tp, InpComment + (s > 0 ? " B" : " S")))
     {
      gTradesToday++; gBlockTxt = "OK";
      gLastSignal = StringFormat("%s %.2f @ %s SL %s TP %s (%.1fR)", s > 0 ? "BUY" : "SELL", lot, DoubleToString(e, _Digits), DoubleToString(slp, _Digits), DoubleToString(tp, _Digits), InpTPR);
      Print("ENTRY: ", gLastSignal, " | ", gSigTxt);
     }
  }

//+------------------------------------------------------------------+
//| v1.04: BASKET PROFIT MANAGER - 8 exit modes (per side)           |
//+------------------------------------------------------------------+
double   gPeak[2], gLock[2], gOrigLots[2];
int      gStage[2];
bool     gTrailOn[2], gHalfDone[2];
string   gBasketTxt = "-";

string BXName(int m)
  {
   switch(m)
     {
      case BX_USD_PER_LOT: return "$/0.01 lot";
      case BX_POINTS_AVG:  return "points from avg";
      case BX_PER_LEG:     return "per-leg TP";
      case BX_LIFO:        return "LIFO peel-off";
      case BX_TRAIL:       return "trailing profit";
      case BX_HALF_TRAIL:  return "half + trail";
      case BX_ATR:         return "ATR target";
      case BX_TIME_DECAY:  return "time decay";
      case BX_MULTI_TP:    return "multi TP (3 targets)";
     }
   return "?";
  }

int SideOf() { return (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1; }

void CloseSideAll(int side, string why)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos() && SideOf() == side) ClosePos(t); }
   Print("BASKET ", side > 0 ? "BUY" : "SELL", " closed (", BXName(InpBasketMode), "): ", why);
  }

void SetTP(ulong t, double tp)
  {
   if(!PositionSelectByTicket(t)) return;
   double cur = PositionGetDouble(POSITION_TP), sl = PositionGetDouble(POSITION_SL);
   tp = tp > 0 ? NormalizeDouble(tp, _Digits) : 0;
   if(MathAbs(cur - tp) <= _Point * 0.5) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   if(tp > 0 && (isBuy ? tp <= bid + lvl : tp >= ask - lvl)) return;      // too close / already passed - handled virtually
   trade.PositionModify(t, sl, tp);
  }

double BasketTarget()
  {
   double lots = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) lots += PositionGetDouble(POSITION_VOLUME); }
   return InpBasketUSDPer001 * lots / 0.01;
  }

void ManageBasketSide(int side)
  {
   int k = side > 0 ? 0 : 1;
   ulong tk[]; double vol[], op[], pr[]; datetime ot[];
   int n = 0; double lots = 0, pv = 0, pl = 0; datetime first = D'2100.01.01';
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos() || SideOf() != side) continue;
      ArrayResize(tk, n + 1); ArrayResize(vol, n + 1); ArrayResize(op, n + 1); ArrayResize(pr, n + 1); ArrayResize(ot, n + 1);
      tk[n] = t; vol[n] = PositionGetDouble(POSITION_VOLUME); op[n] = PositionGetDouble(POSITION_PRICE_OPEN);
      pr[n] = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP); ot[n] = (datetime)PositionGetInteger(POSITION_TIME);
      lots += vol[n]; pv += vol[n] * op[n]; pl += pr[n]; if(ot[n] < first) first = ot[n];
      n++;
     }
   if(n == 0) { gPeak[k] = 0; gLock[k] = 0; gTrailOn[k] = false; gHalfDone[k] = false; gStage[k] = 0; gOrigLots[k] = 0; return; }
   double avg = pv / lots, target = InpBasketUSDPer001 * lots / 0.01;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), px = side > 0 ? bid : ask;
   string sd = side > 0 ? "BUY" : "SELL";
   int last = 0; for(int j = 1; j < n; j++) if(ot[j] >= ot[last]) last = j;
   switch(InpBasketMode)
     {
      case BX_USD_PER_LOT:
         gBasketTxt = StringFormat("%s %d leg(s) P/L %.2f / target %.2f", sd, n, pl, target);
         if(InpBasketUSDPer001 > 0 && pl >= target) CloseSideAll(side, StringFormat("+%.2f >= %.2f", pl, target));
         break;
      case BX_POINTS_AVG:
        {
         double tp = avg + side * InpBasketPts * gPt;
         gBasketTxt = StringFormat("%s %d leg(s) avg %s TP %s (%d pts)", sd, n, DoubleToString(avg, _Digits), DoubleToString(tp, _Digits), InpBasketPts);
         if(side > 0 ? px >= tp : px <= tp) { CloseSideAll(side, "avg + points reached"); break; }
         if(n >= 2) for(int j = 0; j < n; j++) SetTP(tk[j], tp);
         break;
        }
      case BX_PER_LEG:
      case BX_LIFO:
        {
         gBasketTxt = StringFormat("%s %d leg(s) P/L %.2f | %s %d pts%s", sd, n, pl, InpBasketMode == BX_PER_LEG ? "each leg TP" : "last leg TP", InpLegTPPts, InpLegAlsoUSD ? StringFormat(" | side target %.2f", target) : "");
         if(InpLegAlsoUSD && InpBasketUSDPer001 > 0 && pl >= target) { CloseSideAll(side, StringFormat("side target +%.2f", pl)); break; }
         if(n < 2) break;                                        // single trade keeps its own TP
         for(int j = 0; j < n; j++)
           {
            bool give = InpBasketMode == BX_PER_LEG || j == last;
            double tp = give ? op[j] + side * InpLegTPPts * gPt : 0;
            if(give && (side > 0 ? px >= tp : px <= tp)) { if(ClosePos(tk[j])) Print("BASKET leg ", tk[j], " closed at its leg TP (", BXName(InpBasketMode), ")"); continue; }
            SetTP(tk[j], tp);
           }
         break;
        }
      case BX_TRAIL:
      case BX_HALF_TRAIL:
        {
         for(int j = 0; j < n; j++) SetTP(tk[j], 0);            // trailing replaces fixed TPs
         if(!gTrailOn[k] && InpBasketUSDPer001 > 0 && pl >= target)
           {
            gTrailOn[k] = true; gPeak[k] = pl;
            if(InpBasketMode == BX_HALF_TRAIL && !gHalfDone[k])
              {
               gHalfDone[k] = true;
               double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), closed = 0, want = lots * InpHalfClosePct / 100.0;
               for(int j = 0; j < n && closed < want - 1e-9; j++)
                 {
                  double cv = MathFloor(MathMin(vol[j] * InpHalfClosePct / 100.0, want - closed) / step + 1e-9) * step;
                  if(cv >= mn && vol[j] - cv >= mn - 1e-9) { if(trade.PositionClosePartial(tk[j], NormalizeDouble(cv, 2))) closed += cv; }
                 }
               for(int j = 0; j < n && closed < want - 1e-9; j++)          // legs too small to split: close whole legs
                 if(PositionSelectByTicket(tk[j]) && PositionGetDouble(POSITION_VOLUME) <= mn + 1e-9 && n > 1) { if(ClosePos(tk[j])) closed += vol[j]; }
               Print(StringFormat("BASKET %s half closed (%.2f of %.2f lots) at +%.2f - trailing the rest", sd, closed, lots, pl));
               return;
              }
           }
         if(gTrailOn[k])
           {
            gPeak[k] = MathMax(gPeak[k], pl);
            gLock[k] = gPeak[k] * InpTrailLockPct / 100.0;
            gBasketTxt = StringFormat("%s TRAILING peak %.2f lock %.2f now %.2f", sd, gPeak[k], gLock[k], pl);
            if(pl <= gLock[k]) CloseSideAll(side, StringFormat("trail lock hit %.2f (peak %.2f)", pl, gPeak[k]));
           }
         else gBasketTxt = StringFormat("%s %d leg(s) P/L %.2f - trailing starts at %.2f", sd, n, pl, target);
         break;
        }
      case BX_ATR:
        {
         double dist = InpBasketATR * gATR, tp = avg + side * dist;
         gBasketTxt = StringFormat("%s %d leg(s) avg %s ATR target %s (%.0f pts)", sd, n, DoubleToString(avg, _Digits), DoubleToString(tp, _Digits), dist / gPt);
         if(dist > 0 && (side > 0 ? px >= tp : px <= tp)) CloseSideAll(side, StringFormat("ATR target %.2f reached", dist));
         break;
        }
      case BX_MULTI_TP:
        {
         for(int j = 0; j < n; j++) SetTP(tk[j], 0);            // the 3 basket targets replace fixed TPs
         if(gStage[k] == 0) gOrigLots[k] = lots;                 // basket size before any partial close
         double per = lots > 0 ? pl / (lots / 0.01) : 0;         // current profit per 0.01 lot
         double t1 = InpMTP1USD, t2 = InpMTP2USD, t3 = InpMTP3USD;
         gBasketTxt = StringFormat("%s stage %d/3 | %.2f per 0.01 lot | targets %.2f / %.2f / %.2f", sd, gStage[k], per, t1, t2, t3);
         if(per >= t3) { CloseSideAll(side, StringFormat("multi TP target 3 (%.2f per 0.01)", per)); break; }
         if(gStage[k] >= 1 && InpMTPBEAfter1 && pl <= 0) { CloseSideAll(side, "multi TP: back to break-even after target 1"); break; }
         int want = 0; double pct = 0;
         if(gStage[k] == 0 && per >= t1) { want = 1; pct = InpMTP1Pct; }
         else if(gStage[k] == 1 && per >= t2) { want = 2; pct = InpMTP2Pct; }
         if(want == 0) break;
         gStage[k] = want;
         double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double goal = gOrigLots[k] * pct / 100.0, closed = 0;
         for(int j = 0; j < n && closed < goal - 1e-9; j++)
           {
            double cv = MathFloor(MathMin(vol[j], goal - closed) / step + 1e-9) * step;
            if(cv < mn) continue;
            if(vol[j] - cv < mn - 1e-9) { if(ClosePos(tk[j])) closed += vol[j]; }      // close the whole leg
            else if(trade.PositionClosePartial(tk[j], NormalizeDouble(cv, 2))) closed += cv;
           }
         Print(StringFormat("BASKET %s multi TP target %d hit (%.2f per 0.01) - closed %.2f of %.2f lots", sd, want, per, closed, gOrigLots[k]));
         break;
        }
      case BX_TIME_DECAY:
        {
         int bars = (int)((TimeCurrent() - first) / PeriodSeconds(InpEntryTF));
         double per = InpBasketUSDPer001;
         if(bars > InpDecayStartBars && InpDecayBars > 0)
           {
            double f = MathMin(1.0, (bars - InpDecayStartBars) / (double)InpDecayBars);
            per = InpBasketUSDPer001 - f * (InpBasketUSDPer001 - InpDecayMinUSD);
           }
         double tg = per * lots / 0.01;
         gBasketTxt = StringFormat("%s %d leg(s) P/L %.2f / target %.2f ($%.2f per 0.01, %d bars)", sd, n, pl, tg, per, bars);
         if(pl >= tg) CloseSideAll(side, StringFormat("+%.2f >= decayed target %.2f", pl, tg));
         break;
        }
     }
  }

// modes that place their own TPs on the legs (the grid's average TP is skipped for these)
bool BasketOwnsTP() { return InpUseBasketTP && (InpBasketMode == BX_POINTS_AVG || InpBasketMode == BX_PER_LEG || InpBasketMode == BX_LIFO || InpBasketMode == BX_TRAIL || InpBasketMode == BX_HALF_TRAIL || InpBasketMode == BX_MULTI_TP); }

void BasketTP()
  {
   if(!InpUseBasketTP) { gBasketTxt = "basket management off"; return; }
   ManageBasketSide(1);
   ManageBasketSide(-1);
  }

void TimeExit()
  {
   if(InpMaxHoldBars <= 0) return;
   long maxSec = (long)InpMaxHoldBars * PeriodSeconds(InpEntryTF);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if(InpUseGrid && CountPos() > 1) continue;
      if(TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) >= maxSec) { if(ClosePos(t)) Print("Time exit ", t); }
     }
  }

//+------------------------------------------------------------------+
//| Grid add-on (standard, OFF by default)                           |
//+------------------------------------------------------------------+
double GridLot(int leg, double base)
  {
   double l = base;
   switch(InpGridLotMode)
     {
      case GL_LINEAR: l = base + InpGridLotInc * (leg - 1); break;
      case GL_FIXED:  l = base; break;
      case GL_MARTI:  l = base * MathPow(InpGridMult, leg - 1); break;
      case GL_FIB:    { double a = 1, bb = 1; for(int k = 2; k < leg; k++) { double t = a + bb; a = bb; bb = t; } l = base * (leg <= 2 ? 1 : bb); break; }
      case GL_LIN_MARTI: l = (leg <= InpGridLinLegs) ? base + InpGridLotInc * (leg - 1) : (base + InpGridLotInc * (InpGridLinLegs - 1)) * MathPow(InpGridMult, leg - InpGridLinLegs); break;
      case GL_LIN_FIB:
        {
         if(leg <= InpGridLinLegs) { l = base + InpGridLotInc * (leg - 1); break; }
         double a = base + InpGridLotInc * MathMax(0, InpGridLinLegs - 2), bb = base + InpGridLotInc * (InpGridLinLegs - 1);
         for(int k = InpGridLinLegs; k < leg; k++) { double t = a + bb; a = bb; bb = t; }
         l = bb; break;
        }
     }
   return NormLotRaw(l, InpMaxLot);
  }

void GridSide(int side)
  {
   int n = 0; double lots = 0, pv = 0, lastPx = 0, firstLot = 0; datetime lastT = 0, firstT = D'2100.01.01';
   ulong bestT = 0, worstT = 0; double bestP = -DBL_MAX, worstP = DBL_MAX;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      int d = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(d != side) continue;
      double v = PositionGetDouble(POSITION_VOLUME), op = PositionGetDouble(POSITION_PRICE_OPEN), p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
      n++; lots += v; pv += v * op;
      if(ot >= lastT) { lastT = ot; lastPx = op; }
      if(ot < firstT) { firstT = ot; firstLot = v; }
      if(p > bestP) { bestP = p; bestT = t; }
      if(p < worstP) { worstP = p; worstT = t; }
     }
   if(n == 0) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double px = side > 0 ? ask : bid, gap = InpGridGapPts * gPt;
   if(n < InpGridMaxLegs && gap > 0 && (side > 0 ? px <= lastPx - gap : px >= lastPx + gap) && !gHalted)
     {
      double lot = GridLot(n + 1, firstLot);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + " G" + IntegerToString(n + 1))) { Print("GRID leg ", n + 1, " lot ", DoubleToString(lot, 2)); return; }
     }
   if(n >= 2)
     {
      double sl = (n >= InpGridMaxLegs && InpGridHardSLPts > 0) ? NormalizeDouble(lastPx - side * InpGridHardSLPts * gPt, _Digits) : 0;
      if(BasketOwnsTP())                                          // basket mode sets the TPs itself - grid only keeps its SL
        {
         for(int i = PositionsTotal() - 1; i >= 0; i--)
           {
            ulong t = PositionGetTicket(i);
            if(t == 0 || !MyPos() || ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) != side) continue;
            if(MathAbs(PositionGetDouble(POSITION_SL) - sl) > _Point * 0.5) trade.PositionModify(t, sl, PositionGetDouble(POSITION_TP));
           }
        }
      else
        {
      double avg = pv / lots, tp = InpGridTPPts > 0 ? NormalizeDouble(avg + side * InpGridTPPts * gPt, _Digits) : 0;
      double ex = side > 0 ? bid : ask;
      if(tp > 0 && (side > 0 ? ex >= tp : ex <= tp))
        {
         for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos() && ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) == side) ClosePos(t); }
         Print("GRID basket TP"); return;
        }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !MyPos() || ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) != side) continue;
         if(MathAbs(PositionGetDouble(POSITION_TP) - tp) > _Point * 0.5 || MathAbs(PositionGetDouble(POSITION_SL) - sl) > _Point * 0.5) trade.PositionModify(t, sl, tp);
        }
        }
      if(InpPairClose && n >= 3 && bestT != worstT && bestP + worstP >= InpPairProfit) { ClosePos(bestT); ClosePos(worstT); Print("Pair close: ", DoubleToString(bestP + worstP, 2)); }
     }
  }

//+------------------------------------------------------------------+
//| Dashboard + lines                                                |
//+------------------------------------------------------------------+
void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   int rows = 15, w = 760;
   TRect("BG", InpDashX, InpDashY, w, rows * RowH() + 16, TH.bg, TH.border);
   TRect("HEAD", InpDashX + 1, InpDashY + 1, w - 2, RowH() + 6, TH.head, TH.head);
   string sp = TH.sep;
   TLbl(0, U("SRK Gold RSI Scalper") + sp + _Symbol + " " + EnumToString(InpEntryTF) + sp + "magic " + IntegerToString(InpMagic) + sp + TH.name, TH.title);
   TLbl(1, U("Trend: ") + gTrendTxt, gTrend > 0 ? TH.good : (gTrend < 0 ? TH.bad : TH.dim));
   string src = InpRSISource == RS_HLC3 ? "HLC3" : (InpRSISource == RS_CLOSE ? "close" : "OHLC4");
   TLbl(2, StringFormat("%sRSI(%d,%s) %.1f (prev %.1f)%sbuy <= %.0f in uptrend%ssell >= %.0f in downtrend", U("RSI: "), InpRSIPeriod, src, gR1, gR2, sp, InpBuyLevel, sp, InpSellLevel), TH.accent);
   TLbl(3, U("Last signal: ") + gSigTxt, TH.text);
   TLbl(4, U("Last block: ") + gBlockTxt, gBlockTxt == "OK" || gBlockTxt == "-" ? TH.dim : TH.warn);
   int np = CountPos(); double pl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) pl += PositionGetDouble(POSITION_PROFIT); }
   string bk = InpUseBasketTP ? "exit " + BXName(InpBasketMode) : "basket off";
   TLbl(5, StringFormat("%s%d open, P/L %.2f%sSL %s%sTP %.1fR%s%s%stime exit %s", U("Position: "), np, pl, sp, InpSLMode == SL_SWING ? "swing" : (InpSLMode == SL_ATR ? "ATR" : "fixed"), sp, InpTPR, sp, bk, sp,
        InpMaxHoldBars > 0 ? IntegerToString(InpMaxHoldBars) + " bars" : "off"), np > 0 ? (pl >= 0 ? TH.good : TH.bad) : TH.dim);
   TLbl(6, StringFormat("%ssignals %d%strades %d%sday P/L %.2f%sspread %.0f pts%s", U("Today: "), gSignals, sp, gTradesToday, sp, gDayPnL, sp, gSpreadPts, gHalted ? " | HALTED" : ""), gDayPnL >= 0 ? TH.good : TH.warn);
   string nw = "news: off";
   if(InpUseNews) nw = gNewsBlock ? "NEWS BLOCK " + gNextNewsTitle : (gNextNewsT > 0 ? "next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent())) : "no news loaded (" + IntegerToString(ArraySize(gNT)) + ")");
   TLbl(7, U("News: ") + nw, gNewsBlock ? TH.warn : TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(8, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%sgrid %s%slots %s", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, InpUseGrid ? "ON" : "off", sp, InpLotMode == RL_FIXED ? DoubleToString(InpFixedLot, 2) + " fixed" : DoubleToString(InpRiskPct, 1) + "% risk"), (fri || hol) ? TH.warn : TH.dim);
   TLbl(9, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(10);
   ThemeButton(10);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(14, U("Basket: ") + gBasketTxt, StringFind(gBasketTxt, "TRAILING") >= 0 ? TH.good : TH.dim);
   TLbl(12, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 5 ? TH.warn : TH.text);
   TLbl(13, StringFormat("%s%s%sGMT %s%slast: %.70s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, TimeToString(GMTNow(), TIME_MINUTES), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   double btp = 0, stp = 0, bsl = 0, ssl = 0, bop = 0, sop = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) { btp = PositionGetDouble(POSITION_TP); bsl = PositionGetDouble(POSITION_SL); bop = PositionGetDouble(POSITION_PRICE_OPEN); }
      else { stp = PositionGetDouble(POSITION_TP); ssl = PositionGetDouble(POSITION_SL); sop = PositionGetDouble(POSITION_PRICE_OPEN); }
     }
   HL("BTP", btp, InpBuyTPClr, 4, STYLE_SOLID, "Buy TP");   HL("STP", stp, InpSellTPClr, 4, STYLE_SOLID, "Sell TP");
   HL("BSL", bsl, clrRed, 2, STYLE_SOLID, "Buy SL");        HL("SSL", ssl, clrRed, 2, STYLE_SOLID, "Sell SL");
   HL("BBE", bop, InpBEClr, 3, STYLE_SOLID, "Buy entry/BE"); HL("SBE", sop, InpBEClr, 3, STYLE_SOLID, "Sell entry/BE");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   if(!gold) Print("NOTE: built for XAUUSD - point inputs use $0.01 for gold, symbol point otherwise.");
   gPt     = gold ? 0.01 : _Point;
   gMagic  = InpMagic;
   PFX     = "SRKR8_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKR8_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hRSI = iRSI(_Symbol, InpEntryTF, MathMax(2, InpRSIPeriod), RSIPrice());
   hATR = iATR(_Symbol, InpEntryTF, 14);
   hEMA = iMA(_Symbol, InpTrendTF, MathMax(2, InpTrendMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   if(hRSI == INVALID_HANDLE || hATR == INVALID_HANDLE || hEMA == INVALID_HANDLE) { Print("indicator handles failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   if(!gTester && Period() != InpEntryTF) Print("TIP: attach to a ", EnumToString(InpEntryTF), " chart.");
   gDayKey = 0; gLastTrendBar = 0;
   EventSetTimer(1);
   Print(StringFormat("SRK GOLD RSI SCALPER started | entry %s RSI %d | trend %s %s | levels %.0f/%.0f | TP %.1fR", EnumToString(InpEntryTF), InpRSIPeriod,
                      EnumToString(InpTrendTF), InpTrendMode == TM_STRUCTURE ? "structure" : (InpTrendMode == TM_EMA ? "EMA" : "off"), InpBuyLevel, InpSellLevel, InpTPR));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hRSI != INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hATR != INVALID_HANDLE) IndicatorRelease(hATR);
   if(hEMA != INVALID_HANDLE) IndicatorRelease(hEMA);
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   if(gTester) return;
   static datetime lastOff = 0;
   if(TimeCurrent() - lastOff > 3600) { UpdateGMTOffset(); lastOff = TimeCurrent(); }
   if(InpUseNews && TimeCurrent() - gLastNewsLoad > 3600) LoadNewsLive();
   UpdateNews(TimeCurrent());
   DrawDashboard();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD) gHistDirty = true;
  }

void OnTick()
  {
   if(!EveryTickOK()) return;
   UpdateNews(TimeCurrent());
   gSpreadPts = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / gPt;
   double a[]; if(CopyBuffer(hATR, 0, 1, 1, a) == 1) gATR = a[0];
   DailyGuard();
   UpdateTrend();
   datetime bt = iTime(_Symbol, InpEntryTF, 0);
   if(bt != gEntryBar && bt > 0) { gEntryBar = bt; OnNewBar(); }
   BasketTP();
   TimeExit();
   if(InpUseGrid) { GridSide(1); GridSide(-1); }
   DrawLines();
   DrawDashboard();
  }

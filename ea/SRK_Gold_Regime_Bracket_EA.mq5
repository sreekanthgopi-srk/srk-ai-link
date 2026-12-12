//+------------------------------------------------------------------+
//|                                 SRK_Gold_Regime_Bracket_EA.mq5   |
//|  XAUUSD bracket EA for M1 / M5 (Exness hedging), SRK ALGOS.      |
//|  - Breakout mode: Buy Stop above range high + offset + spread,   |
//|    Sell Stop below range low - offset.  Range-Fade mode: Buy     |
//|    Limit at range low (+spread), Sell Limit at range high.       |
//|  - Range = previous candle high/low, last N candles, or ATR chan. |
//|  - OCO toggle (off needs a HEDGING account - checked at start).  |
//|  - 4-regime state machine every tick (server time inputs):       |
//|    A RANGE  (Asia)        tight fixed offset/SL/TP, expiry 15m   |
//|    B TREND  (LDN + NY)    ATR(M5) offset/SL/TP + BE + ATR trail  |
//|    C NEWS   (USD high)    FREEZE or WIDE BRACKET mode            |
//|    D ROLLOVER             hard freeze, pendings cancelled        |
//|    + IDLE outside the windows (optional: trade with RANGE rules)|
//|  - Spread guards: distance >= 4x spread, SL >= 6x spread, stops  |
//|    and freeze level checks, ORDER_TIME_SPECIFIED expiry.         |
//|  - Fixed 0.01 lot or risk %, daily loss $/% guard, max positions.|
//|  - Gold points: 100 points = $1.00 on every broker (2/3 digits). |
//|  - SRK standard add-ons + 10 dashboard styles (THEME button).    |
//|  NOTE: plain M1 gold brackets tested weak in SRK tests (2026);   |
//|  backtest with real ticks and demo before live.                  |
//|  v1.01: faster tester - daily P/L history only after deals, news |
//|  window cached 10 s, range recalculated once per candle.         |
//|  v1.02: grid ON + InpGridNoSL -> bracket trades open without SL. |
//|  v1.03: range source PREVIOUS CANDLE high/low (default), bracket |
//|  moves to every new candle until a leg fills.                    |
//|  v1.04: GRID MODE default - no SL anywhere, grid legs + basket TP|
//|  (hard SL 0, BE/trailing off). Daily loss guard still active.    |
//|  v1.05: user settings built in (Lin+Marti 25, 100 legs, TP 300,  |
//|  pair close 0.5, daily guard OFF) + basket profit in $ option.   |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.05"
#property description "SRK Gold Regime Bracket: breakout / range-fade brackets with Range-Trend-News-Rollover regimes, spread compensation and guards, OCO, expiry, daily loss guard. 10 dashboard styles."
#property description "Backtest: Modelling = Every tick based on real ticks (M1 or M5)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
enum ENUM_BRK_MODE   { MODE_BREAKOUT = 0, MODE_RANGE_FADE = 1 };
enum ENUM_RANGE_SRC  { RANGE_HIGHLOW = 0, RANGE_ATR_CHANNEL = 1, RANGE_PREV_CANDLE = 2 };
enum ENUM_NEWS_MODE  { MODE_FREEZE = 0, MODE_WIDE_BRACKET = 1 };
enum ENUM_RB_LOT     { RB_FIXED = 0, RB_RISK = 1 };
enum ENUM_GLOT       { GL_LINEAR = 0, GL_MARTI = 1, GL_FIB = 2, GL_LIN_MARTI = 3, GL_LIN_FIB = 4, GL_FIXED = 5 };
enum ENUM_THEME      { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };

input group "===== Bracket Execution ====="
input ENUM_BRK_MODE  InpMode       = MODE_BREAKOUT;  // Mode: Breakout (stops) / Range-Fade (limits)
input ENUM_RANGE_SRC InpRangeSrc   = RANGE_PREV_CANDLE; // Range source: previous candle high/low, consolidation high/low or ATR channel
input ENUM_TIMEFRAMES InpRangeTF   = PERIOD_CURRENT; // Range / previous candle timeframe (chart M1 / M5)
input int    InpRangeBars          = 20;    // Consolidation range: last N closed candles
input bool   InpPrevCandleRefresh  = true;  // Previous candle: move the untriggered bracket to each new candle
input double InpChannelATR         = 1.0;   // ATR channel: half-width x ATR(M5) around last close
input bool   Enable_OCO            = true;  // OCO: delete the opposite pending when one leg fills
input bool   InpUseBuys            = true;  // Allow buy leg
input bool   InpUseSells           = true;  // Allow sell leg
input bool   InpTradeIdle          = false; // Outside all windows: trade with RANGE rules (false = idle)

input group "===== Regime A: RANGE (Asian session) ====="
input string InpRangeStart     = "00:00"; // Range start (server; Exness GMT+0 = 03:00 GMT+3 Bahrain)
input string InpRangeEnd       = "07:00"; // Range end   (server; = 10:00 GMT+3)
input int    MaxSpread_Range   = 25;      // Max spread (points, 25 = $0.25)
input int    InpRangeOffset    = 100;     // Bracket offset (points, 80-150 = $0.80-1.50)
input int    InpRangeSL        = 200;     // SL (points, $2.00)
input int    InpRangeTP        = 250;     // TP (points, $2.50)
input int    InpRangeExpiry    = 15;      // Pending expiry (minutes)

input group "===== Regime B: TREND & MOMENTUM (London + NY overlap) ====="
input string InpTrend1Start    = "07:00"; // Window 1 start (server; = 10:00 GMT+3)
input string InpTrend1End      = "09:00"; // Window 1 end   (server; = 12:00 GMT+3)
input string InpTrend2Start    = "12:30"; // Window 2 start (server; = 15:30 GMT+3)
input string InpTrend2End      = "17:00"; // Window 2 end   (server; = 20:00 GMT+3)
input int    MaxSpread_Trend   = 35;      // Max spread (points, $0.35)
input int    InpATRPeriod      = 14;      // ATR period (M5)
input double InpTrendOffATR    = 0.75;    // Bracket offset (x ATR M5)
input double InpTrendSLATR     = 1.5;     // SL (x ATR)
input double InpTrendTPATR     = 2.5;     // TP (x ATR)
input bool   InpTrendBE        = true;    // Break-even when profit >= BE trigger
input double InpTrendBEATR     = 1.0;     // BE trigger (x ATR)
input int    InpBEOffsetPts    = 10;      // BE lock (points beyond entry, covers spread)
input bool   InpTrendTrail     = true;    // ATR trailing stop
input double InpTrailATR       = 1.0;     // Trailing distance (x ATR), starts at the BE trigger
input int    InpTrendExpiry    = 10;      // Pending expiry (minutes)

input group "===== Regime C: HIGH-IMPACT NEWS ====="
input ENUM_NEWS_MODE NewsMode  = MODE_FREEZE; // News behaviour
input int    News_MinsBefore   = 5;       // Window starts N min before release
input int    News_MinsAfter    = 10;      // Window ends N min after release
input bool   InpNewsGlobal     = false;   // Global (all currencies) - default USD only
input string InpNewsCurrencies = "USD";   // Currencies (comma list)
input string InpNewsCSV        = "SRK_News_History.csv"; // Backtest file (Common\Files, from SRK_NewsExport)
input datetime NewsTime1       = D'1970.01.01 00:00'; // Manual news time 1 (server, backtest override)
input datetime NewsTime2       = D'1970.01.01 00:00'; // Manual news time 2 (server, backtest override)
input int    FreezeSpreadSec   = 30;      // FREEZE: spread must stay <= MaxSpread_Trend this long after the window
input int    MaxSpread_News    = 80;      // WIDE: max spread (points, $0.80)
input int    InpNewsOffset     = 450;     // WIDE: distance from Bid/Ask (points, $4.50)
input int    InpNewsSL         = 500;     // WIDE: SL (points, $5.00)
input int    InpNewsTP         = 1000;    // WIDE: TP (points, $10.00)
input int    InpNewsExpiry     = 5;       // WIDE: pending expiry (minutes)

input group "===== Regime D: ROLLOVER / DEAD ZONE ====="
input string InpRollStart      = "20:50"; // Freeze start (server; = 23:50 GMT+3)
input string InpRollEnd        = "22:15"; // Freeze end   (server; = 01:15 GMT+3)
input int    InpServerToGMT3   = 3;       // Hours to add to server time for GMT+3 display (Exness 3, VT Markets 0/1)

input group "===== Spread Guard Floors ====="
input double InpSpreadMultDist = 4.0;     // Min bracket distance = max(offset, spread x this)
input double InpSpreadMultSL   = 6.0;     // Min SL distance = max(SL, spread x this)

input group "===== Risk ====="
input ENUM_RB_LOT InpLotMode   = RB_FIXED; // Lot mode
input double FixedLot          = 0.01;    // Fixed lot
input double RiskPercent       = 1.0;     // Risk % of balance (risk mode, from SL)
input double InpMaxLot         = 5.0;     // Max lot per order
input double MaxDailyLoss_USD  = 0;       // Daily loss guard $ (realized + floating, 0 = off)
input double MaxDailyLoss_Pct  = 0;       // Daily loss guard % of day-start balance (0 = off)
input int    MaxOpenPositions  = 2;       // Max open bracket positions
input long   MagicNumber       = 2026121300; // Magic number
input int    MaxSlippagePoints = 30;      // Max slippage (points)
input string InpComment        = "SRKRB"; // Order comment

input group "===== Grid mode (ON by default: no SL, grid + basket TP) ====="
input bool   InpUseGrid        = true;    // GRID MODE: no SL, add legs when a bracket trade goes against you (false = normal SL mode)
input bool   InpGridNoSL       = true;    // Grid ON: open bracket trades WITHOUT SL (basket TP + hard SL + daily loss guard protect)
input ENUM_GLOT InpGridLotMode = GL_LIN_MARTI; // Lot mode: Linear / Martingale / Fibonacci / Lin+Marti / Lin+Fib / Fixed
input int    InpGridGapPts     = 300;     // Gap between legs (points)
input int    InpGridMaxLegs    = 100;     // Max legs per side (incl. first)
input double InpGridLotInc     = 0.01;    // Linear increase per leg
input double InpGridMult       = 1.5;     // Martingale multiplier
input int    InpGridLinLegs    = 25;      // Linear legs before Marti/Fib switch
input double InpGridTPUSD       = 0;       // PROFIT 2: close a side basket when its total profit >= $ (0 = off, works from 1 leg)
input int    InpGridTPPts      = 300;     // PROFIT 1: basket TP from average price (points, 300 = $3.00 move; 0 = off)
input int    InpGridHardSLPts  = 0;       // Hard SL beyond the last leg when max legs reached (points, 0 = off = no SL at all)
input bool   InpPairClose      = true;    // Floating-loss pair close (best + worst leg)
input double InpPairProfit     = 0.5;     // PROFIT 3: pair close when best + worst >= $

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter for new brackets (on top of regimes)
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs (Exness 0, VT Markets 2/3)
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap
input bool          InpTradeOutside    = false;       // Allow brackets outside all sessions
input bool          InpSydOn    = false;   // Sydney: enable
input string        InpSydStart = "22:00"; // Sydney start (GMT)
input string        InpSydEnd   = "07:00"; // Sydney end (GMT)
input double        InpSydLot   = 0.01;    // Sydney lot (fixed mode + session lots)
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
input bool          InpSessionLots = false; // Fixed mode: use session lots instead of FixedLot

input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy entry time window
input string InpBuySeedStart    = "00:00"; // Buy start (HH:MM, server)
input string InpBuySeedEnd      = "23:59"; // Buy end (HH:MM, server)
input bool   InpUseSellSeedTime = false;   // Use sell entry time window
input string InpSellSeedStart   = "00:00"; // Sell start (HH:MM, server)
input string InpSellSeedEnd     = "23:59"; // Sell end (HH:MM, server)
input bool   InpFridayStop      = true;    // Friday: no new brackets after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = true;    // No new brackets on CME holidays (2026-2036)
input bool   InpRequireRealTicks= true;    // Backtest: stop if 1m OHLC / Open prices (use real ticks)
input ENUM_TIMEFRAMES InpTF     = PERIOD_CURRENT; // Chart timeframe (display)

input group "===== Dashboard & Lines ====="
input bool   InpShowDash  = true;          // Show dashboard
input ENUM_THEME InpTheme = TH_MIDNIGHT;   // Dashboard style (10 styles, THEME button cycles live)
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy TP line
input color  InpSellTPClr = clrTomato;     // Sell TP line
input color  InpBEClr     = clrGold;       // Entry / BE line
// map core add-on names to this EA's inputs
#define InpUseNews        true
#define InpNewsBeforeMin  News_MinsBefore
#define InpNewsAfterMin   News_MinsAfter
#define InpSlippage       MaxSlippagePoints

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
//+------------------------------------------------------------------+
//| REGIME BRACKET ENGINE                                            |
//+------------------------------------------------------------------+
#define RG_IDLE     0
#define RG_RANGE    1
#define RG_TREND    2
#define RG_NEWS     3
#define RG_ROLLOVER 4
string RGName[5] = {"IDLE", "RANGE (Asia)", "TREND / MOMENTUM", "NEWS", "ROLLOVER FREEZE"};
string RGTag[5]  = {"I", "R", "T", "N", "X"};

double   gPt = 0.01;                // price per input point (gold: 100 points = $1)
int      hATR = INVALID_HANDLE;
int      gRegime = RG_IDLE, gPrevRegime = -1;
bool     gOCO = true, gHalted = false, gIsHedge = true;
datetime gHaltDay = 0, gDayKey = 0, gSpreadOkSince = 0, gLastNewsT = 0;
double   gDayBal = 0, gDayPnL = 0, gATR = 0, gSpreadPts = 0;
string   gStatus = "starting", gBlock = "-", gNewsTxt = "-";
int      gTheme = 0;

//--- regime parameters for the current tick
struct RParams { int maxSpread, expiryMin; double off, sl, tp; bool trail; };
RParams gRP;

double SpreadPrice() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID); }

// is now inside a news window? sets the release time used
datetime gNewsWinCheck = 0, gNewsWinRel = 0;
bool     gNewsWinIn = false;
bool InNewsWindow(datetime now, datetime &rel)
  {
   if(gNewsWinCheck != 0 && now - gNewsWinCheck < 10 && now >= gNewsWinCheck) { rel = gNewsWinRel; return gNewsWinIn; }  // v1.01: 10 s cache
   gNewsWinCheck = now;
   gNewsWinIn = InNewsWindowScan(now, gNewsWinRel);
   rel = gNewsWinRel;
   return gNewsWinIn;
  }

bool InNewsWindowScan(datetime now, datetime &rel)
  {
   rel = 0;
   for(int i = 0; i < ArraySize(gNT); i++)
     {
      if(!CurMatch(gNC[i])) continue;
      datetime t = gNT[i];
      if(now >= t - News_MinsBefore * 60 && now <= t + News_MinsAfter * 60) { rel = t; return true; }
     }
   return false;
  }

int DetectRegime(datetime now)
  {
   if(InWindow(now, InpRollStart, InpRollEnd)) return RG_ROLLOVER;
   datetime rel;
   if(InNewsWindow(now, rel)) { gLastNewsT = rel; gSpreadOkSince = 0; return RG_NEWS; }
   // FREEZE: after the window, wait until spread is normal for FreezeSpreadSec
   if(NewsMode == MODE_FREEZE && gLastNewsT > 0 && now > gLastNewsT + News_MinsAfter * 60 && now < gLastNewsT + News_MinsAfter * 60 + 3600)
     {
      if(gSpreadPts <= MaxSpread_Trend) { if(gSpreadOkSince == 0) gSpreadOkSince = now; }
      else gSpreadOkSince = 0;
      if(gSpreadOkSince == 0 || now - gSpreadOkSince < FreezeSpreadSec) return RG_NEWS;
      gLastNewsT = 0;
     }
   if(InWindow(now, InpTrend1Start, InpTrend1End) || InWindow(now, InpTrend2Start, InpTrend2End)) return RG_TREND;
   if(InWindow(now, InpRangeStart, InpRangeEnd)) return RG_RANGE;
   return InpTradeIdle ? RG_RANGE : RG_IDLE;
  }

void LoadParams(int rg)
  {
   gRP.trail = false;
   if(rg == RG_TREND)
     {
      gRP.maxSpread = MaxSpread_Trend; gRP.expiryMin = InpTrendExpiry;
      gRP.off = InpTrendOffATR * gATR; gRP.sl = InpTrendSLATR * gATR; gRP.tp = InpTrendTPATR * gATR; gRP.trail = true;
     }
   else if(rg == RG_NEWS)
     {
      gRP.maxSpread = MaxSpread_News; gRP.expiryMin = InpNewsExpiry;
      gRP.off = InpNewsOffset * gPt; gRP.sl = InpNewsSL * gPt; gRP.tp = InpNewsTP * gPt;
     }
   else
     {
      gRP.maxSpread = MaxSpread_Range; gRP.expiryMin = InpRangeExpiry;
      gRP.off = InpRangeOffset * gPt; gRP.sl = InpRangeSL * gPt; gRP.tp = InpRangeTP * gPt;
     }
  }

//--- orders / positions of this EA
int CountPos(int &buys, int &sells, double &pl)
  {
   buys = 0; sells = 0; pl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) buys++; else sells++;
      pl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   return buys + sells;
  }

int CountPend(ulong &buyTk, ulong &sellTk, double &buyPx, double &sellPx)
  {
   buyTk = 0; sellTk = 0; buyPx = 0; sellPx = 0; int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !MyOrder()) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_BUY_LIMIT) { buyTk = t; buyPx = OrderGetDouble(ORDER_PRICE_OPEN); n++; }
      if(ot == ORDER_TYPE_SELL_STOP || ot == ORDER_TYPE_SELL_LIMIT) { sellTk = t; sellPx = OrderGetDouble(ORDER_PRICE_OPEN); n++; }
     }
   return n;
  }

void DeleteAllPend(string why)
  {
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !MyOrder()) continue;
      if(trade.OrderDelete(t)) n++; else Print("Delete pending failed rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
     }
   if(n > 0) Print("Pending bracket deleted (", n, "): ", why);
  }

void CloseAllPos(string why)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if(ClosePos(t)) n++;
     }
   if(n > 0) Print("Positions closed (", n, "): ", why);
  }

// manual expiry for brokers that refuse ORDER_TIME_SPECIFIED (expiry minutes are in the comment tag)
void ManualExpiry()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !MyOrder()) continue;
      if(OrderGetInteger(ORDER_TIME_EXPIRATION) > 0) continue;
      string c = OrderGetString(ORDER_COMMENT); int p = StringFind(c, "#");
      int mins = p >= 0 ? (int)StringToInteger(StringSubstr(c, p + 1)) : 15;
      if(TimeCurrent() - (datetime)OrderGetInteger(ORDER_TIME_SETUP) >= mins * 60) { if(trade.OrderDelete(t)) Print("Pending expired (manual, ", mins, " min)"); }
     }
  }

double LotFor(double slDist)
  {
   if(InpLotMode == RB_RISK)
     {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv <= 0 || ts <= 0 || slDist <= 0) return 0;
      return NormLotRaw(AccountInfoDouble(ACCOUNT_BALANCE) * RiskPercent / 100.0 / (slDist / ts * tv), InpMaxLot);
     }
   double l = FixedLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) l = gSessLot; }
   return NormLotRaw(l, InpMaxLot);
  }

bool PlacePending(ENUM_ORDER_TYPE type, double lot, double price, double sl, double tp, int expiryMin, string cmt)
  {
   price = NormalizeDouble(price, _Digits); sl = NormalizeDouble(sl, _Digits); tp = NormalizeDouble(tp, _Digits);
   long em = SymbolInfoInteger(_Symbol, SYMBOL_EXPIRATION_MODE);
   bool spec = (em & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED;
   ENUM_ORDER_TYPE_TIME tt = spec ? ORDER_TIME_SPECIFIED : ORDER_TIME_GTC;
   datetime exp = spec ? TimeCurrent() + expiryMin * 60 : 0;
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_RETURN; list[2] = ORDER_FILLING_FOK; list[3] = ORDER_FILLING_IOC;
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      bool r = trade.OrderOpen(_Symbol, type, lot, 0, price, sl, tp, tt, exp, cmt);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { trade.SetTypeFilling(gFill); return true; }
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      if(rc == TRADE_RETCODE_INVALID_EXPIRATION && tt == ORDER_TIME_SPECIFIED) { tt = ORDER_TIME_GTC; exp = 0; i--; continue; }
      Print("Pending order failed rc=", rc, " ", trade.ResultRetcodeDescription(), " | ", EnumToString(type), " @ ", DoubleToString(price, _Digits));
      break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

// common entry gates (add-ons)
bool EntryAllowed(bool isBuy, string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   if(gHalted) { why = "HALTED - daily loss guard"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(isBuy, now)) { why = "outside entry time window"; return false; }
   why = "OK"; return true;
  }

// v1.02: grid ON + "no SL" -> bracket trades open without SL (basket TP / hard SL / daily guard manage risk)
double GSL(double sl) { return (InpUseGrid && InpGridNoSL) ? 0.0 : sl; }

void PlaceBracket()
  {
   if(gRegime == RG_IDLE || gRegime == RG_ROLLOVER) return;
   if(gRegime == RG_NEWS && NewsMode == MODE_FREEZE) return;
   int b, s; double pl; int np = CountPos(b, s, pl);
   ulong bt, st; double bp, sp; int pend = CountPend(bt, st, bp, sp);
   if(pend > 0) return;                                            // bracket already working
   if(gOCO && np > 0) { gBlock = "OCO: waiting for the open trade to close"; return; }
   if(np >= MaxOpenPositions) { gBlock = StringFormat("max positions (%d)", np); return; }
   if(gSpreadPts > gRP.maxSpread) { gBlock = StringFormat("spread %.0f > %d pts", gSpreadPts, gRP.maxSpread); return; }
   if(gRegime == RG_TREND && gATR <= 0) { gBlock = "ATR loading"; return; }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), spr = ask - bid;
   double stopLvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   double minDist = MathMax(gRP.off, spr * InpSpreadMultDist);
   double slDist  = MathMax(gRP.sl, spr * InpSpreadMultSL);
   double tpDist  = gRP.tp;
   // range
   double hi = 0, lo = 0;
   if(gRegime == RG_NEWS) { hi = ask; lo = bid; }
   else if(InpRangeSrc == RANGE_HIGHLOW || InpRangeSrc == RANGE_PREV_CANDLE)
     {
      int nb = (InpRangeSrc == RANGE_PREV_CANDLE) ? 1 : InpRangeBars;   // v1.03: previous candle = bar 1 only
      static datetime rBar = 0; static double rHi = 0, rLo = 0; static int rSrc = -1;       // v1.01: range recalculated once per candle
      datetime cb = iTime(_Symbol, InpRangeTF, 0);
      if(cb != rBar || rHi <= 0 || rSrc != (int)InpRangeSrc)
        {
         double h[], l[];
         if(CopyHigh(_Symbol, InpRangeTF, 1, nb, h) < nb || CopyLow(_Symbol, InpRangeTF, 1, nb, l) < nb) { gBlock = "range data loading"; return; }
         rHi = h[ArrayMaximum(h)]; rLo = l[ArrayMinimum(l)]; rBar = cb; rSrc = (int)InpRangeSrc;
        }
      hi = rHi; lo = rLo;
     }
   else
     {
      if(gATR <= 0) { gBlock = "ATR loading"; return; }
      double c = iClose(_Symbol, InpRangeTF, 1); hi = c + InpChannelATR * gATR; lo = c - InpChannelATR * gATR;
     }
   string tag = RGTag[gRegime] + "#" + IntegerToString(gRP.expiryMin);
   bool okB = InpUseBuys, okS = InpUseSells; string why;
   if(okB && !EntryAllowed(true, why))  { okB = false; gBlock = why; }
   if(okS && !EntryAllowed(false, why)) { okS = false; gBlock = why; }
   if(!okB && !okS) return;
   int placed = 0;
   if(InpMode == MODE_BREAKOUT || gRegime == RG_NEWS)
     {
      double buyPx  = (gRegime == RG_NEWS) ? ask + gRP.off : hi + gRP.off + spr;      // spread compensation (Ask trigger)
      double sellPx = (gRegime == RG_NEWS) ? bid - gRP.off : lo - gRP.off;            // Bid trigger
      buyPx  = MathMax(buyPx, ask + MathMax(minDist, stopLvl + _Point));
      sellPx = MathMin(sellPx, bid - MathMax(minDist, stopLvl + _Point));
      if(okB) { double lot = LotFor(slDist); if(lot > 0 && PlacePending(ORDER_TYPE_BUY_STOP, lot, buyPx, GSL(buyPx - slDist), buyPx + tpDist, gRP.expiryMin, InpComment + " B" + tag)) placed++; }
      if(okS) { double lot = LotFor(slDist); if(lot > 0 && PlacePending(ORDER_TYPE_SELL_STOP, lot, sellPx, GSL(sellPx + slDist), sellPx - tpDist, gRP.expiryMin, InpComment + " S" + tag)) placed++; }
     }
   else
     {
      double buyPx = lo + spr, sellPx = hi;                                          // limits at the range edges (buy compensated)
      if(okB && buyPx <= ask - MathMax(minDist, stopLvl + _Point)) { double lot = LotFor(slDist); if(lot > 0 && PlacePending(ORDER_TYPE_BUY_LIMIT, lot, buyPx, GSL(buyPx - slDist), buyPx + tpDist, gRP.expiryMin, InpComment + " B" + tag)) placed++; }
      if(okS && sellPx >= bid + MathMax(minDist, stopLvl + _Point)) { double lot = LotFor(slDist); if(lot > 0 && PlacePending(ORDER_TYPE_SELL_LIMIT, lot, sellPx, GSL(sellPx + slDist), sellPx - tpDist, gRP.expiryMin, InpComment + " S" + tag)) placed++; }
      if(placed == 0) gBlock = "range too narrow for limits (price too close to edges)";
     }
   if(placed > 0)
     {
      gLastSignal = StringFormat("%s %s bracket: range %s-%s | off %.0f SL %.0f TP %.0f pts | exp %dm", RGName[gRegime], InpMode == MODE_BREAKOUT || gRegime == RG_NEWS ? "BREAKOUT" : "FADE",
                                 DoubleToString(lo, _Digits), DoubleToString(hi, _Digits), minDist / gPt, slDist / gPt, tpDist / gPt, gRP.expiryMin);
      gBlock = "OK"; Print(gLastSignal);
     }
  }

// v1.03: previous-candle bracket follows each new candle while nothing has filled
void PrevCandleRefresh()
  {
   if(InpRangeSrc != RANGE_PREV_CANDLE || !InpPrevCandleRefresh) return;
   static datetime lastBar = 0;
   datetime cb = iTime(_Symbol, InpRangeTF, 0);
   if(cb == lastBar) return;
   bool first = (lastBar == 0);
   lastBar = cb;
   if(first || gRegime == RG_NEWS) return;                  // news bracket is anchored to Bid/Ask, not the candle
   int b, s; double pl;
   if(gOCO && CountPos(b, s, pl) > 0) return;               // a leg filled - OCO handles the rest
   ulong bt, st; double bp, sp;
   if(CountPend(bt, st, bp, sp) > 0) DeleteAllPend("new candle - bracket moves to the previous candle high/low");
  }

void OCOCheck()
  {
   if(!gOCO) return;
   int b, s; double pl; if(CountPos(b, s, pl) == 0) return;
   ulong bt, st; double bp, sp;
   if(CountPend(bt, st, bp, sp) > 0) DeleteAllPend("OCO - one leg filled");
  }

// Trend positions: break-even + ATR trailing (tag T in the comment)
void ManageTrend()
  {
   if(InpUseGrid && InpGridNoSL) return;     // v1.04: pure grid mode - no SL is ever set (BE / trailing off)
   if(gATR <= 0) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if(StringFind(PositionGetString(POSITION_COMMENT), "T#") < 0) continue;
      bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double op = PositionGetDouble(POSITION_PRICE_OPEN), cs = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double px = isBuy ? bid : ask, prof = isBuy ? px - op : op - px, ns = cs;
      if(InpTrendBE && prof >= InpTrendBEATR * gATR) { double be = isBuy ? op + InpBEOffsetPts * gPt : op - InpBEOffsetPts * gPt; ns = isBuy ? MathMax(ns, be) : (ns == 0 ? be : MathMin(ns, be)); }
      if(InpTrendTrail && prof >= InpTrendBEATR * gATR) { double tr = isBuy ? px - InpTrailATR * gATR : px + InpTrailATR * gATR; ns = isBuy ? MathMax(ns, tr) : (ns == 0 ? tr : MathMin(ns, tr)); }
      ns = NormalizeDouble(ns, _Digits);
      if(MathAbs(ns - cs) < _Point * 0.5) continue;
      if(isBuy ? ns > bid - lvl : ns < ask + lvl) continue;
      if(trade.PositionModify(t, ns, tp)) Print(isBuy ? "BUY" : "SELL", " trend SL -> ", DoubleToString(ns, _Digits));
      else Print("SL modify failed rc=", trade.ResultRetcode(), " ", trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Grid add-on (OFF by default)                                     |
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
   double sumP = 0;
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
      sumP += p;
      if(p > bestP) { bestP = p; bestT = t; }
      if(p < worstP) { worstP = p; worstT = t; }
     }
   if(n == 0) return;
   if(InpGridTPUSD > 0 && sumP >= InpGridTPUSD)                       // v1.05: basket profit in $
     {
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos() && ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) == side) ClosePos(t); }
      Print(StringFormat("GRID basket $ TP: %s side closed at +%.2f (%d legs)", side > 0 ? "BUY" : "SELL", sumP, n));
      return;
     }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double px = side > 0 ? ask : bid, gap = InpGridGapPts * gPt;
   if(n < InpGridMaxLegs && gap > 0 && (side > 0 ? px <= lastPx - gap : px >= lastPx + gap) && !gHalted)
     {
      double lot = GridLot(n + 1, firstLot);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + (side > 0 ? " BG" : " SG") + IntegerToString(n + 1))) { Print("GRID leg ", n + 1, " ", side > 0 ? "BUY" : "SELL", " lot ", DoubleToString(lot, 2)); return; }
     }
   if(n >= 2)
     {
      double avg = pv / lots, tp = InpGridTPPts > 0 ? NormalizeDouble(avg + side * InpGridTPPts * gPt, _Digits) : 0;
      double sl = (n >= InpGridMaxLegs && InpGridHardSLPts > 0) ? NormalizeDouble(lastPx - side * InpGridHardSLPts * gPt, _Digits) : 0;
      double ex = side > 0 ? bid : ask;
      if(tp > 0 && (side > 0 ? ex >= tp : ex <= tp)) { for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos() && ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) == side) ClosePos(t); } Print("GRID basket TP"); return; }
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !MyPos() || ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) != side) continue;
         if(MathAbs(PositionGetDouble(POSITION_TP) - tp) > _Point * 0.5 || MathAbs(PositionGetDouble(POSITION_SL) - sl) > _Point * 0.5) trade.PositionModify(t, sl, tp);
        }
      if(InpPairClose && n >= 3 && bestT != worstT && bestP + worstP >= InpPairProfit) { ClosePos(bestT); ClosePos(worstT); Print("Pair close: ", DoubleToString(bestP + worstP, 2)); }
     }
  }

//+------------------------------------------------------------------+
//| Daily loss guard (realized + floating, this EA)                  |
//+------------------------------------------------------------------+
bool   gHistDirty = true;
double gDayReal = 0;
double DayRealized()
  {
   double real = 0;
   if(HistorySelect(gDayKey, TimeCurrent() + 60))
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0 || HistoryDealGetInteger(t, DEAL_MAGIC) != MagicNumber || HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;
         real += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP) + HistoryDealGetDouble(t, DEAL_COMMISSION);
        }
   return real;
  }

void DailyGuard()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayKey) { gDayKey = day; gDayBal = AccountInfoDouble(ACCOUNT_BALANCE); gHistDirty = true; if(gHalted && gHaltDay != day) { gHalted = false; Print("New server day - trading resumed"); } }
   if(gHistDirty)                                                  // v1.01: re-read history only after a deal
     {
      gHistDirty = false;
      gDayReal = DayRealized();
     }
   int b, s; double fl; CountPos(b, s, fl);
   gDayPnL = gDayReal + fl;
   if(gHalted) return;
   bool hitUsd = MaxDailyLoss_USD > 0 && gDayPnL <= -MaxDailyLoss_USD;
   bool hitPct = MaxDailyLoss_Pct > 0 && gDayBal > 0 && gDayPnL <= -gDayBal * MaxDailyLoss_Pct / 100.0;
   if(hitUsd || hitPct)
     {
      CloseAllPos("DAILY LOSS GUARD"); DeleteAllPend("DAILY LOSS GUARD");
      gHalted = true; gHaltDay = gDayKey;
      Print(StringFormat("DAILY LOSS GUARD: day P/L %.2f (limit $%.2f / %.1f%%) - halted until next server day", gDayPnL, MaxDailyLoss_USD, MaxDailyLoss_Pct));
     }
  }

void UpdateMarket()
  {
   gSpreadPts = SpreadPrice() / gPt;
   double a[]; if(CopyBuffer(hATR, 0, 1, 1, a) == 1) gATR = a[0];
  }

void RegimeTick()
  {
   datetime now = TimeCurrent();
   gRegime = DetectRegime(now);
   LoadParams(gRegime);
   if(gRegime != gPrevRegime)
     {
      if(gPrevRegime >= 0) { Print("REGIME: ", RGName[gPrevRegime], " -> ", RGName[gRegime]); DeleteAllPend("regime change to " + RGName[gRegime]); }
      gPrevRegime = gRegime;
     }
   if(gRegime == RG_ROLLOVER) gStatus = "FROZEN (rollover)";
   else if(gRegime == RG_NEWS && NewsMode == MODE_FREEZE) gStatus = "FROZEN (news)";
   else if(gRegime == RG_IDLE) gStatus = "IDLE (outside windows)";
   else gStatus = gHalted ? "HALTED (daily loss)" : "ACTIVE";
  }

//+------------------------------------------------------------------+
//| Dashboard: 10 styles                                             |
//+------------------------------------------------------------------+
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

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   int rows = 15, w = 720;
   TRect("BG", InpDashX, InpDashY, w, rows * RowH() + 16, TH.bg, TH.border);
   TRect("HEAD", InpDashX + 1, InpDashY + 1, w - 2, RowH() + 6, TH.head, TH.head);
   string sp = TH.sep;
   TLbl(0, U("SRK Gold Regime Bracket") + sp + _Symbol + " " + EnumToString((ENUM_TIMEFRAMES)Period()) + sp + "magic " + IntegerToString(MagicNumber) + sp + U("style ") + TH.name, TH.title);
   color rc = gRegime == RG_TREND ? TH.good : (gRegime == RG_RANGE ? TH.accent : (gRegime == RG_IDLE ? TH.dim : TH.warn));
   TLbl(1, U("Regime: ") + RGName[gRegime] + sp + (InpMode == MODE_BREAKOUT ? "BREAKOUT stops" : "RANGE-FADE limits") + sp + "OCO " + (gOCO ? "ON" : "OFF") + (gIsHedge ? " (hedging)" : " (netting)") + sp + U("status: ") + gStatus,
        gHalted ? TH.bad : rc);
   bool spOK = gSpreadPts <= gRP.maxSpread;
   TLbl(2, StringFormat("%s%.0f pts ($%.2f)%smax %d pts ($%.2f)%s%s", U("Spread: "), gSpreadPts, gSpreadPts * gPt, sp, gRP.maxSpread, gRP.maxSpread * gPt, sp, spOK ? "VALID" : "BLOCKED"), spOK ? TH.good : TH.bad);
   TLbl(3, StringFormat("%s%.0f pts ($%.2f)%soffset %.0f%sSL %.0f%sTP %.0f pts (%s)", U("ATR M5: "), gATR / gPt, gATR, sp, gRP.off / gPt, sp, gRP.sl / gPt, sp, gRP.tp / gPt, RGName[gRegime]), TH.text);
   ulong bt, st; double bp, spx; CountPend(bt, st, bp, spx);
   TLbl(4, StringFormat("%sbuy %s%ssell %s%sexpiry %d min%slast block: %s", U("Bracket: "), bp > 0 ? DoubleToString(bp, _Digits) : "-", sp, spx > 0 ? DoubleToString(spx, _Digits) : "-", sp, gRP.expiryMin, sp, gBlock), (bp > 0 || spx > 0) ? TH.accent : TH.dim);
   int b, s; double pl; int np = CountPos(b, s, pl);
   TLbl(5, StringFormat("%s%d / %d (buy %d, sell %d)%sP/L %.2f%sgrid %s", U("Positions: "), np, MaxOpenPositions, b, s, sp, pl, sp, InpUseGrid ? (InpGridNoSL ? "ON (no SL)" : "ON") : "off"), np > 0 ? (pl >= 0 ? TH.good : TH.bad) : TH.dim);
   string nw = "none upcoming (" + IntegerToString(ArraySize(gNT)) + " loaded)";
   if(gNextNewsT > 0) nw = gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent()));
   TLbl(6, U("Next USD news: ") + nw + sp + "mode " + (NewsMode == MODE_FREEZE ? "FREEZE" : "WIDE BRACKET") + sp + StringFormat("-%d/+%d min", News_MinsBefore, News_MinsAfter), gRegime == RG_NEWS ? TH.warn : TH.text);
   TLbl(7, StringFormat("%s%.2f%slimit $%.2f / %.1f%%%sday start %.2f%s%s", U("Daily P/L: $"), gDayPnL, sp, MaxDailyLoss_USD, MaxDailyLoss_Pct, sp, gDayBal, sp, gHalted ? "HALTED" : "OK"), gHalted ? TH.bad : (gDayPnL >= 0 ? TH.good : TH.warn));
   TLbl(8, StringFormat("%sRange %s-%s%sTrend %s-%s & %s-%s%sRoll %s-%s (server)", U("Windows: "), InpRangeStart, InpRangeEnd, sp, InpTrend1Start, InpTrend1End, InpTrend2Start, InpTrend2End, sp, InpRollStart, InpRollEnd), TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(9, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%slots %s", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, InpLotMode == RB_FIXED ? DoubleToString(FixedLot, 2) + " fixed" : DoubleToString(RiskPercent, 1) + "% risk"), (fri || hol) ? TH.warn : TH.dim);
   TLbl(10, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(11);
   ThemeButton(11);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(13, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 5 ? TH.warn : TH.text);
   datetime g3 = (datetime)((long)TimeCurrent() + InpServerToGMT3 * 3600);
   TLbl(14, StringFormat("%s%s%sGMT+3 (Bahrain) %s%slast: %.70s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, HM2(g3), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   ulong bt, st; double bp, spx; CountPend(bt, st, bp, spx);
   HL("BUYPEND", bp, InpBuyTPClr, 2, STYLE_DASH, "Buy pending");
   HL("SELLPEND", spx, InpSellTPClr, 2, STYLE_DASH, "Sell pending");
   double btp = 0, stp = 0, bsl = 0, ssl = 0, bop = 0, sop = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) { btp = PositionGetDouble(POSITION_TP); bsl = PositionGetDouble(POSITION_SL); bop = PositionGetDouble(POSITION_PRICE_OPEN); }
      else { stp = PositionGetDouble(POSITION_TP); ssl = PositionGetDouble(POSITION_SL); sop = PositionGetDouble(POSITION_PRICE_OPEN); }
     }
   HL("BTP", btp, InpBuyTPClr, 4, STYLE_SOLID, "Buy TP");   HL("STP", stp, InpSellTPClr, 4, STYLE_SOLID, "Sell TP");
   HL("BSL", bsl, clrRed, 3, STYLE_SOLID, "Buy SL");        HL("SSL", ssl, clrRed, 3, STYLE_SOLID, "Sell SL");
   HL("BBE", bop, InpBEClr, 3, STYLE_SOLID, "Buy entry/BE"); HL("SBE", sop, InpBEClr, 3, STYLE_SOLID, "Sell entry/BE");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   if(!gold) Print("NOTE: SRK Gold Regime Bracket is designed for XAUUSD (points = $0.01 rule applies to gold only).");
   gPt     = gold ? 0.01 : _Point;
   gMagic  = MagicNumber;
   PFX     = "SRKRB_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKRB_" + _Symbol + "_" + IntegerToString(MagicNumber) + "_";
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(MaxSlippagePoints);
   trade.SetTypeFilling(gFill);
   gIsHedge = (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING;
   gOCO = Enable_OCO;
   if(!Enable_OCO && !gIsHedge) { gOCO = true; Print("OCO=false needs a HEDGING account - this is a netting account, OCO forced ON."); }
   if(Period() != PERIOD_M1 && Period() != PERIOD_M5) Print("TIP: designed for M1 / M5 charts.");
   hATR = iATR(_Symbol, PERIOD_M5, MathMax(2, InpATRPeriod));
   if(hATR == INVALID_HANDLE) { Print("ATR handle failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   UpdateGMTOffset();
   LoadSess();
   if(gTester) LoadNewsCSV(); else LoadNewsLive();
   if(NewsTime1 > D'1971.01.01') AddNews(NewsTime1, "USD", "Manual news 1");
   if(NewsTime2 > D'1971.01.01') AddNews(NewsTime2, "USD", "Manual news 2");
   gDayKey = 0;
   EventSetTimer(1);
   Print(StringFormat("SRK GOLD REGIME BRACKET started | %s | OCO %s | %s account | style %s", InpMode == MODE_BREAKOUT ? "BREAKOUT" : "RANGE-FADE", gOCO ? "ON" : "OFF", gIsHedge ? "hedging" : "netting", TH.name));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hATR != INVALID_HANDLE) IndicatorRelease(hATR);
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   if(gTester) return;
   static datetime lastOff = 0;
   if(TimeCurrent() - lastOff > 3600) { UpdateGMTOffset(); lastOff = TimeCurrent(); }
   UpdateNews(TimeCurrent());
   DrawDashboard();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD) gHistDirty = true;   // v1.01: refresh daily P/L only after a deal
  }

void OnTick()
  {
   if(!EveryTickOK()) return;
   datetime now = TimeCurrent();
   if(!gTester && now - gLastNewsLoad > 3600)
     {
      LoadNewsLive();
      if(NewsTime1 > D'1971.01.01') AddNews(NewsTime1, "USD", "Manual news 1");
      if(NewsTime2 > D'1971.01.01') AddNews(NewsTime2, "USD", "Manual news 2");
     }
   UpdateNews(now);
   UpdateMarket();
   DailyGuard();
   RegimeTick();
   PrevCandleRefresh();
   OCOCheck();
   ManualExpiry();
   ManageTrend();
   if(InpUseGrid) { GridSide(1); GridSide(-1); }
   if(!gHalted) PlaceBracket();
   DrawLines();
   DrawDashboard();
  }

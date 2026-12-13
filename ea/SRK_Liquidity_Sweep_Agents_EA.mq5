//+------------------------------------------------------------------+
//|                              SRK_Liquidity_Sweep_Agents_EA.mq5   |
//|  7-agent liquidity sweep (stop hunt) EA for XAUUSD / BTCUSD.     |
//|   1 SCOUT       price, spread, ATR, EMA200 trend, session        |
//|   2 MAPPER      liquidity levels: unswept swing highs / lows     |
//|                 (+ optional previous day high / low)             |
//|   3 HUNTER      sweep = wick beyond a level, close back inside   |
//|   4 ANALYST     hard rules + score; optional Claude check (live) |
//|   5 GUARDIAN    daily loss, trades/day, losing-streak pause,     |
//|                 spread, news, Friday, CME, sessions, KILL switch |
//|   6 EXECUTION   stop entry on break of the sweep candle, SL past |
//|                 the sweep wick, TP 3R (optional TP1 50% + BE +   |
//|                 trailing), time exit                             |
//|   7 CHRONICLE   CSV journal of every signal and trade            |
//|  SRK test (gold M15, Dec 2025 - Dec 2026, worst-case fills):     |
//|  with-trend + confirmation + 3R: +0.32R/trade, PF 1.50, 129 trades|
//|  54/54 nearby settings positive. TP1 50% partial lowered results.|
//|  v1.01: DIRECTION & ZONES (TradeOS bias) - manual inputs or auto |
//|  text file (OFF). Narrows trades only; EMA200 rule stays on.     |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.01"
#property description "SRK Liquidity Sweep 7-Agent EA: Scout, Liquidity Mapper, Sweep Hunter, Analyst (rules + optional Claude), Guardian (risk + kill switch), Execution (TP1/TP2/BE/trail), Chronicle (journal)."
#property description "Backtest: Every tick based on real ticks, chart M15 (signal TF input)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
enum ENUM_SW_LOT  { SW_FIXED = 0, SW_RISK = 1 };
enum ENUM_TREND_F { TF_WITH = 0, TF_OFF = 1, TF_AGAINST = 2 };
enum ENUM_GLOT    { GL_LINEAR = 0, GL_MARTI = 1, GL_FIB = 2, GL_LIN_MARTI = 3, GL_LIN_FIB = 4, GL_FIXED = 5 };
enum ENUM_DIR     { DIR_AUTO = 0, DIR_BUY_ONLY = 1, DIR_SELL_ONLY = 2, DIR_NO_TRADE = 3 };
enum ENUM_BIASSRC { BIAS_MANUAL = 0, BIAS_URL_FILE = 1 };
enum ENUM_THEME   { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };

input group "===== 1 SCOUT + 2 LIQUIDITY MAPPER ====="
input ENUM_TIMEFRAMES InpSigTF   = PERIOD_M15; // Signal timeframe (tested: M15)
input int    InpSwingK           = 3;      // Swing strength (bars each side)
input int    InpLookback         = 100;    // Liquidity lookback (bars)
input bool   InpUsePDHL          = false;  // Also map previous day high / low (untested extra)
input int    InpATRPeriod        = 14;     // ATR period (signal TF)
input int    InpEMAPeriod        = 200;    // Trend EMA period (signal TF)

input group "===== 3 HUNTER (sweep detection) ====="
input double InpMinSweepATR      = 0.05;   // Min wick beyond the level (x ATR)
input double InpMaxSweepATR      = 1.5;    // Max wick beyond the level (x ATR)
input double InpMinWick          = 0.5;    // Rejection wick share of the candle range (0.5 = 50%)

input group "===== 4 ANALYST ====="
input ENUM_TREND_F InpTrendFilter = TF_WITH; // Trend filter vs EMA (tested best: WITH trend)
input int    InpMinScore         = 0;      // Min analyst score 0-100 (0 = hard rules only, as tested)
input bool   InpUseClaude        = false;  // Claude check before each trade (LIVE/DEMO only, needs WebRequest)
input string InpClaudeKey        = "";     // Claude API key (type it here on your PC only - never share it)
input string InpClaudeModel      = "claude-haiku-5-5"; // Claude model
input int    InpClaudeTimeoutMs  = 3000;   // Claude timeout (ms) - slower = rules decide
input bool   InpClaudeFailTake   = true;   // If Claude fails / times out: true = take (rules), false = skip

input group "===== DIRECTION & ZONES (TradeOS bias - narrows trades, EMA200 rule stays on) ====="
input ENUM_BIASSRC InpBiasSource = BIAS_MANUAL;   // Bias source: manual inputs below / auto text file (URL)
input ENUM_DIR  InpDirection     = DIR_SELL_ONLY;  // Direction while the bias is valid (AUTO = EMA200 rule only)
input datetime  InpBiasStart     = D'2026.12.13 22:00'; // Bias valid from (server time; Exness GMT+0 = 01:00 Mon Bahrain)
input int       InpBiasHours     = 26;     // Bias valid for N hours, then back to AUTO
input bool      InpUseZones      = true;   // Only trade sweeps of levels inside the zones below
input double    InpSellZoneLow   = 3740.0; // Sell zone low  (buy-side liquidity to be swept)
input double    InpSellZoneHigh  = 3757.0; // Sell zone high
input double    InpBuyZoneLow    = 3641.0; // Buy zone low   (sell-side liquidity to be swept)
input double    InpBuyZoneHigh   = 3683.0; // Buy zone high
input int       InpZoneTolPts    = 100;    // Zone tolerance (points, 100 = $1)
input double    InpInvalidUp     = 3756.75; // Signal-TF close ABOVE this blocks sells until bias ends (0 = off)
input double    InpInvalidDown   = 3641.13; // Signal-TF close BELOW this blocks buys until bias ends (0 = off)
input string    InpBiasURL       = "https://raw.githubusercontent.com/sreekanthgopi-srk/srk-ai-link/main/bias/xauusd_bias.txt"; // Auto bias file (allow raw.githubusercontent.com in WebRequest)
input int       InpBiasRefreshMin= 15;     // Auto file refresh (minutes)

input group "===== 5 GUARDIAN (risk) ====="
input ENUM_SW_LOT InpLotMode     = SW_FIXED; // Lot mode
input double InpFixedLot         = 0.01;   // Fixed lot
input double InpRiskPct          = 1.0;    // Risk % per trade (risk mode)
input double InpMaxLot           = 5.0;    // Max lot
input double InpMaxDailyLossUSD  = 0;      // Daily loss limit $ (0 = off)
input double InpMaxDailyLossPct  = 5.0;    // Daily loss limit % of day-start balance (0 = off)
input int    InpMaxTradesDay     = 6;      // Max new trades per day
input int    InpMaxOpen          = 1;      // Max open trades
input int    InpLossStreak       = 3;      // Losing trades in a row ...
input int    InpLossPauseMin     = 120;    // ... pause new trades for N minutes
input int    InpMaxSpreadPts     = 40;     // Max spread (gold points, 40 = $0.40)
input double InpMaxSpreadATR     = 0.15;   // Max spread x ATR (used for non-gold symbols)

input group "===== 6 EXECUTION ====="
input int    InpConfirmBars      = 4;      // Entry stop at the sweep candle break, valid N bars
input double InpSLBufATR         = 0.1;    // SL beyond the sweep wick (x ATR)
input double InpMinRATR          = 0.3;    // Min risk distance (x ATR)
input double InpMaxRATR          = 3.0;    // Max risk distance (x ATR)
input double InpTP2R             = 3.0;    // Final TP (R multiple)
input bool   InpUseTP1           = false;  // TP1 partial close (tested worse - off by default)
input double InpTP1R             = 1.0;    // TP1 at R multiple
input double InpTP1ClosePct      = 50.0;   // TP1 close % of the position
input bool   InpBEAfterTP1       = true;   // Move SL to break-even after TP1
input int    InpBEOffsetPts      = 10;     // BE lock (points beyond entry)
input bool   InpTrailAfterTP1    = false;  // ATR trailing after TP1
input double InpTrailATR         = 1.5;    // Trailing distance (x ATR)
input int    InpMaxHoldBars      = 96;     // Time exit after N signal bars (0 = off; 96 x M15 = 24 h)
input long   InpMagic            = 2026121400; // Magic number
input int    InpSlippage         = 30;     // Max slippage (points)
input string InpComment          = "SRKSW"; // Order comment

input group "===== Grid add-on (standard, OFF) ====="
input bool   InpUseGrid          = false;  // Add legs when a trade goes against you
input bool   InpGridNoSL         = true;   // Grid ON: trades open without SL
input ENUM_GLOT InpGridLotMode   = GL_LINEAR; // Lot mode: Linear / Martingale / Fibonacci / Lin+Marti / Lin+Fib / Fixed
input int    InpGridGapPts       = 300;    // Gap between legs (points)
input int    InpGridMaxLegs      = 4;      // Max legs (incl. first)
input double InpGridLotInc       = 0.01;   // Linear increase per leg
input double InpGridMult         = 1.5;    // Martingale multiplier
input int    InpGridLinLegs      = 3;      // Linear legs before Marti/Fib switch
input int    InpGridTPPts        = 300;    // Basket TP from average (points)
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
input ENUM_THEME InpTheme = TH_GOLD;       // Dashboard style (10 styles, STYLE button cycles)
input bool   InpDrawLevels= true;          // Draw liquidity levels and sweep markers
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy TP line
input color  InpSellTPClr = clrTomato;     // Sell TP line
input color  InpBEClr     = clrGold;       // Entry / BE line
#define InpTF InpSigTF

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
//| 7 AGENTS                                                         |
//+------------------------------------------------------------------+
double   gPt = 0.01;
bool     gGold = true;
int      hATR = INVALID_HANDLE, hEMA = INVALID_HANDLE;
double   gATR = 0, gEMA = 0, gSpreadPts = 0;
int      gTheme = 0;

//--- 2 MAPPER state
struct Liq { double price; datetime t; int side; string kind; };   // side +1 = buy-side (highs), -1 = sell-side (lows)
Liq      gLiq[];
int      gLiqN = 0;

//--- 3/4/6 setup state
struct Setup { bool active; int side; double trig, ext, level, sl, tp, R; datetime expiry, barT; int score; string kind; };
Setup    gSet;

//--- 5 GUARDIAN / 7 CHRONICLE state
bool     gKill = false, gClaudeOn = false, gHalted = false, gHistDirty = true;
datetime gPauseUntil = 0, gDayKey = 0, gHaltDay = 0, gLastSigBar = 0;
double   gDayBal = 0, gDayReal = 0, gDayPnL = 0;
int      gTradesToday = 0, gLossStreak = 0, gSigToday = 0, gTakenToday = 0, gVetoToday = 0, gWinsToday = 0, gLossToday = 0;
string   gLastSweep = "-", gLastAnalyst = "-", gLastClaude = "-", gLastVeto = "-", gExecTxt = "-";

int TFSec() { return PeriodSeconds(InpSigTF); }

//+------------------------------------------------------------------+
//| DIRECTION & ZONES (TradeOS bias, manual or auto file)            |
//+------------------------------------------------------------------+
struct Bias { int dir; double sZL, sZH, bZL, bZH, invUp, invDn; datetime from, until; bool upHit, dnHit; string src, note; };
Bias     gB;
datetime gBiasFetch = 0;

string DirName(int d) { return d == DIR_BUY_ONLY ? "BUY ONLY" : (d == DIR_SELL_ONLY ? "SELL ONLY" : (d == DIR_NO_TRADE ? "NO TRADE" : "AUTO")); }

bool BiasActive() { datetime n = TimeCurrent(); return gB.dir != DIR_AUTO && n >= gB.from && n < gB.until; }

void BiasManual()
  {
   gB.dir = InpDirection; gB.sZL = InpSellZoneLow; gB.sZH = InpSellZoneHigh; gB.bZL = InpBuyZoneLow; gB.bZH = InpBuyZoneHigh;
   gB.invUp = InpInvalidUp; gB.invDn = InpInvalidDown; gB.from = InpBiasStart; gB.until = InpBiasStart + InpBiasHours * 3600;
   gB.upHit = false; gB.dnHit = false; gB.src = "manual"; gB.note = "";
  }

// auto file: key=value lines - direction=SELL|BUY|AUTO|NONE, sell_zone_low/high, buy_zone_low/high, invalid_up/down,
// valid_from / valid_until = yyyy.mm.dd hh:mi (server time), note=...
void BiasFetch()
  {
   if(InpBiasSource != BIAS_URL_FILE || gTester) return;
   if(gBiasFetch > 0 && TimeLocal() - gBiasFetch < InpBiasRefreshMin * 60) return;
   gBiasFetch = TimeLocal();
   char data[], res[]; string rh;
   ResetLastError();
   int code = WebRequest("GET", InpBiasURL, "", 5000, data, res, rh);
   if(code != 200)
     {
      gB.dir = DIR_AUTO; gB.src = code == -1 ? StringFormat("file error %d (allow raw.githubusercontent.com)", GetLastError()) : StringFormat("file HTTP %d", code);
      return;
     }
   string txt = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8), lines[];
   int n = StringSplit(txt, '\n', lines);
   Bias b; b.dir = DIR_AUTO; b.sZL = 0; b.sZH = 0; b.bZL = 0; b.bZH = 0; b.invUp = 0; b.invDn = 0; b.from = 0; b.until = 0; b.note = "";
   for(int k = 0; k < n; k++)
     {
      string ln = lines[k]; StringTrimLeft(ln); StringTrimRight(ln);
      int eq = StringFind(ln, "=");
      if(eq <= 0 || StringSubstr(ln, 0, 1) == "#") continue;
      string key = StringSubstr(ln, 0, eq), v = StringSubstr(ln, eq + 1);
      StringTrimRight(key); StringTrimLeft(v); StringToLower(key);
      string vu = v; StringToUpper(vu);
      if(key == "direction") b.dir = StringFind(vu, "SELL") >= 0 ? DIR_SELL_ONLY : (StringFind(vu, "BUY") >= 0 ? DIR_BUY_ONLY : (StringFind(vu, "NONE") >= 0 ? DIR_NO_TRADE : DIR_AUTO));
      else if(key == "sell_zone_low") b.sZL = StringToDouble(v);
      else if(key == "sell_zone_high") b.sZH = StringToDouble(v);
      else if(key == "buy_zone_low") b.bZL = StringToDouble(v);
      else if(key == "buy_zone_high") b.bZH = StringToDouble(v);
      else if(key == "invalid_up") b.invUp = StringToDouble(v);
      else if(key == "invalid_down") b.invDn = StringToDouble(v);
      else if(key == "valid_from") b.from = StringToTime(v);
      else if(key == "valid_until") b.until = StringToTime(v);
      else if(key == "note") b.note = v;
     }
   if(b.until <= TimeCurrent()) { gB.dir = DIR_AUTO; gB.src = "file expired"; return; }
   bool changed = b.dir != gB.dir || b.until != gB.until || b.invUp != gB.invUp || b.invDn != gB.invDn;
   b.upHit = changed ? false : gB.upHit; b.dnHit = changed ? false : gB.dnHit;
   b.src = "auto file"; 
   gB = b;
   if(changed) Print("BIAS from file: ", DirName(gB.dir), " until ", TimeToString(gB.until), " ", gB.note);
  }

// new signal bar: invalidation by close beyond the levels
void BiasInvalidation(double close1)
  {
   if(!BiasActive()) return;
   if(gB.invUp > 0 && close1 > gB.invUp && !gB.upHit) { gB.upHit = true; Print("BIAS: close ", DoubleToString(close1, _Digits), " above ", DoubleToString(gB.invUp, _Digits), " - sells blocked until bias ends"); }
   if(gB.invDn > 0 && close1 < gB.invDn && !gB.dnHit) { gB.dnHit = true; Print("BIAS: close ", DoubleToString(close1, _Digits), " below ", DoubleToString(gB.invDn, _Digits), " - buys blocked until bias ends"); }
  }

bool BiasAllows(int side, double lvl, string &why)
  {
   why = "";
   if(!BiasActive()) return true;
   if(gB.dir == DIR_NO_TRADE) { why = "bias NO TRADE"; return false; }
   if(gB.dir == DIR_BUY_ONLY && side < 0) { why = "bias BUY ONLY"; return false; }
   if(gB.dir == DIR_SELL_ONLY && side > 0) { why = "bias SELL ONLY"; return false; }
   if(side < 0 && gB.upHit) { why = "bias invalidated (close above " + DoubleToString(gB.invUp, _Digits) + ")"; return false; }
   if(side > 0 && gB.dnHit) { why = "bias invalidated (close below " + DoubleToString(gB.invDn, _Digits) + ")"; return false; }
   bool useZ = (gB.src == "manual") ? InpUseZones : true;
   double tol = InpZoneTolPts * gPt;
   if(useZ && side < 0 && gB.sZH > 0 && (lvl < gB.sZL - tol || lvl > gB.sZH + tol)) { why = StringFormat("level %s outside sell zone %s-%s", DoubleToString(lvl, _Digits), DoubleToString(gB.sZL, 2), DoubleToString(gB.sZH, 2)); return false; }
   if(useZ && side > 0 && gB.bZH > 0 && (lvl < gB.bZL - tol || lvl > gB.bZH + tol)) { why = StringFormat("level %s outside buy zone %s-%s", DoubleToString(lvl, _Digits), DoubleToString(gB.bZL, 2), DoubleToString(gB.bZH, 2)); return false; }
   return true;
  }

string BiasText()
  {
   if(!BiasActive())
     {
      if(gB.dir != DIR_AUTO && TimeCurrent() < gB.from) return "Bias: " + DirName(gB.dir) + " starts " + TimeToString(gB.from) + " (" + gB.src + ") - now AUTO (EMA200)";
      return "Bias: AUTO - EMA200 rule only (" + gB.src + ")";
     }
   string z = "";
   if(gB.dir != DIR_BUY_ONLY && gB.sZH > 0) z += StringFormat(" | sell zone %.2f-%.2f", gB.sZL, gB.sZH);
   if(gB.dir != DIR_SELL_ONLY && gB.bZH > 0) z += StringFormat(" | buy zone %.2f-%.2f", gB.bZL, gB.bZH);
   string inv = "";
   if(gB.invUp > 0) inv += StringFormat(" | invalid > %.2f%s", gB.invUp, gB.upHit ? " HIT" : "");
   if(gB.invDn > 0) inv += StringFormat(" | invalid < %.2f%s", gB.invDn, gB.dnHit ? " HIT" : "");
   return "Bias: " + DirName(gB.dir) + z + inv + " | until " + TimeToString(gB.until, TIME_DATE | TIME_MINUTES) + " (" + gB.src + ")";
  }

//+------------------------------------------------------------------+
//| 7 CHRONICLE - CSV journal (Common\Files)                         |
//+------------------------------------------------------------------+
void Journal(string ev, int side, double level, double ext, double trig, double sl, double tp, int score, string claude, string decision, string reason, double profit)
  {
   string fn = "SRK_Sweep_Journal_" + _Symbol + ".csv";
   int h = FileOpen(fn, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
   if(h == INVALID_HANDLE) return;
   if(FileSize(h) == 0) FileWriteString(h, "time,event,side,level,sweep_ext,trigger,sl,tp,score,claude,decision,reason,profit\r\n");
   FileSeek(h, 0, SEEK_END);
   StringReplace(reason, ",", ";"); StringReplace(claude, ",", ";");
   FileWriteString(h, StringFormat("%s,%s,%s,%s,%s,%s,%s,%s,%d,%s,%s,%s,%.2f\r\n", TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), ev,
                   side > 0 ? "BUY" : (side < 0 ? "SELL" : "-"), DoubleToString(level, _Digits), DoubleToString(ext, _Digits), DoubleToString(trig, _Digits),
                   DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), score, claude, decision, reason, profit));
   FileClose(h);
  }

//+------------------------------------------------------------------+
//| 1 SCOUT                                                          |
//+------------------------------------------------------------------+
void Scout()
  {
   gSpreadPts = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / gPt;
   double a[], e[];
   if(CopyBuffer(hATR, 0, 1, 1, a) == 1) gATR = a[0];
   if(CopyBuffer(hEMA, 0, 1, 1, e) == 1) gEMA = e[0];
  }

//+------------------------------------------------------------------+
//| 2 LIQUIDITY MAPPER - unswept swing highs / lows before bar 1     |
//+------------------------------------------------------------------+
void AddLiq(double p, datetime t, int side, string kind)
  {
   ArrayResize(gLiq, gLiqN + 1);
   gLiq[gLiqN].price = p; gLiq[gLiqN].t = t; gLiq[gLiqN].side = side; gLiq[gLiqN].kind = kind;
   gLiqN++;
  }

bool MapLiquidity(MqlRates &r[], int n)
  {
   gLiqN = 0; ArrayResize(gLiq, 0);
   int k = MathMax(1, InpSwingK);
   int last = n - 1;                       // bar 1 = candidate sweep candle
   int lo = MathMax(k, last - InpLookback);
   for(int j = last - k - 1; j >= lo; j--)  // newest first
     {
      if(j + k > last - 1) continue;
      bool sh = true, sl = true;
      for(int m = j - k; m <= j + k; m++)
        {
         if(r[m].high > r[j].high) sh = false;
         if(r[m].low < r[j].low) sl = false;
        }
      if(sh)
        {
         bool swept = false;
         for(int m = j + 1; m <= last - 1; m++) if(r[m].high > r[j].high) { swept = true; break; }
         if(!swept) AddLiq(r[j].high, r[j].time, 1, "SWING");
        }
      if(sl)
        {
         bool swept = false;
         for(int m = j + 1; m <= last - 1; m++) if(r[m].low < r[j].low) { swept = true; break; }
         if(!swept) AddLiq(r[j].low, r[j].time, -1, "SWING");
        }
     }
   // equal highs / lows (two levels within 0.1 ATR) = stronger liquidity
   for(int i = 0; i < gLiqN; i++)
      for(int j = 0; j < gLiqN; j++)
         if(i != j && gLiq[i].side == gLiq[j].side && MathAbs(gLiq[i].price - gLiq[j].price) <= 0.1 * gATR) gLiq[i].kind = gLiq[i].side > 0 ? "EQH" : "EQL";
   if(InpUsePDHL)
     {
      double pdh = iHigh(_Symbol, PERIOD_D1, 1), pdl = iLow(_Symbol, PERIOD_D1, 1);
      datetime d0 = iTime(_Symbol, PERIOD_D1, 0);
      double th = -DBL_MAX, tl = DBL_MAX;
      for(int m = 0; m <= last - 1; m++) if(r[m].time >= d0) { th = MathMax(th, r[m].high); tl = MathMin(tl, r[m].low); }
      if(pdh > 0 && th <= pdh) AddLiq(pdh, d0 - 86400, 1, "PDH");
      if(pdl > 0 && tl >= pdl) AddLiq(pdl, d0 - 86400, -1, "PDL");
     }
   return true;
  }

//+------------------------------------------------------------------+
//| 4 ANALYST - score + optional Claude                              |
//+------------------------------------------------------------------+
int AnalystScore(int side, double depthATR, double wick, string kind, bool withTrend)
  {
   int s = 50;
   if(withTrend) s += 15;
   if(wick >= 0.6) s += 10;
   if(kind == "EQH" || kind == "EQL" || kind == "PDH" || kind == "PDL") s += 10;
   if(depthATR >= 0.1 && depthATR <= 0.8) s += 10;
   MqlDateTime g; TimeToStruct(GMTNow(), g);
   if(g.hour >= 7 && g.hour < 17) s += 5;
   if(gATR > 0 && gSpreadPts * gPt > 0.1 * gATR) s -= 10;
   return MathMax(0, MathMin(100, s));
  }

string JsonEsc(string s) { StringReplace(s, "\\", "\\\\"); StringReplace(s, "\"", "\\\""); StringReplace(s, "\n", " "); StringReplace(s, "\r", " "); return s; }

// 1 = TAKE, 0 = SKIP, -1 = failed
int AskClaude(string summary, string &reason)
  {
   reason = "";
   if(gTester) { reason = "tester (no internet)"; return -1; }
   if(InpClaudeKey == "") { reason = "no API key"; return -1; }
   string sys = "You are the analyst of an XAUUSD liquidity-sweep trading bot. A stop hunt just swept a liquidity level and closed back inside. "
                "Decide if the reversal trade should be taken. Reply with exactly TAKE or SKIP, then a reason under 12 words.";
   string body = "{\"model\":\"" + InpClaudeModel + "\",\"max_tokens\":60,\"system\":\"" + JsonEsc(sys) + "\",\"messages\":[{\"role\":\"user\",\"content\":\"" + JsonEsc(summary) + "\"}]}";
   char data[], res[];
   string rh;
   int len = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(data, len - 1);
   string headers = "Content-Type: application/json\r\nx-api-key: " + InpClaudeKey + "\r\nanthropic-version: 2023-06-01\r\n";
   ResetLastError();
   uint t0 = GetTickCount();
   int code = WebRequest("POST", "https://api.anthropic.com/v1/messages", headers, InpClaudeTimeoutMs, data, res, rh);
   uint ms = GetTickCount() - t0;
   if(code == -1) { reason = StringFormat("WebRequest error %d - allow https://api.anthropic.com in Tools > Options > Expert Advisors", GetLastError()); return -1; }
   if(code != 200) { reason = StringFormat("HTTP %d", code); return -1; }
   string txt = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   int p = StringFind(txt, "\"text\":\"");
   if(p < 0) { reason = "no text in reply"; return -1; }
   string t = StringSubstr(txt, p + 8, 160);
   int q = StringFind(t, "\"");
   if(q > 0) t = StringSubstr(t, 0, q);
   reason = t + StringFormat(" (%d ms)", ms);
   string up = t; StringToUpper(up);
   if(StringFind(up, "SKIP") >= 0) return 0;
   if(StringFind(up, "TAKE") >= 0) return 1;
   return -1;
  }

//+------------------------------------------------------------------+
//| 5 GUARDIAN                                                       |
//+------------------------------------------------------------------+
int CountMine(int &pos, int &pend)
  {
   pos = 0; pend = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) pos++; }
   for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && MyOrder()) pend++; }
   return pos + pend;
  }

bool Guardian(int side, string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   int pos, pend; CountMine(pos, pend);
   if(gKill) { why = "KILL switch ON"; return false; }
   if(gHalted) { why = "daily loss limit - halted until tomorrow"; return false; }
   if(now < gPauseUntil) { why = StringFormat("losing streak pause (%d min left)", (int)((gPauseUntil - now) / 60) + 1); return false; }
   if(gTradesToday >= InpMaxTradesDay) { why = StringFormat("max trades today (%d)", InpMaxTradesDay); return false; }
   if(pos + pend >= InpMaxOpen && !InpUseGrid) { why = "max open trades"; return false; }
   if(pos + pend >= InpMaxOpen && InpUseGrid && pend > 0) { why = "pending order working"; return false; }
   if(gGold) { if(gSpreadPts > InpMaxSpreadPts) { why = StringFormat("spread %.0f > %d pts", gSpreadPts, InpMaxSpreadPts); return false; } }
   else if(gATR > 0 && gSpreadPts * gPt > InpMaxSpreadATR * gATR) { why = "spread too wide vs ATR"; return false; }
   if(InpUseNews && gNewsBlock) { why = "news window"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(side > 0, now)) { why = side > 0 ? "outside buy time window" : "outside sell time window"; return false; }
   why = "OK"; return true;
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

void CloseAll(string why)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) ClosePos(t); }
   for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && MyOrder()) trade.OrderDelete(t); }
   gSet.active = false;
   Print("GUARDIAN: all closed - ", why);
  }

void DailyGuard()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayKey)
     {
      gDayKey = day; gDayBal = AccountInfoDouble(ACCOUNT_BALANCE); gHistDirty = true;
      gTradesToday = 0; gSigToday = 0; gTakenToday = 0; gVetoToday = 0; gWinsToday = 0; gLossToday = 0;
      if(gHalted && gHaltDay != day) { gHalted = false; Print("New server day - trading resumed"); }
     }
   if(gHistDirty) { gHistDirty = false; gDayReal = DayRealized(); }
   double fl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) fl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP); }
   gDayPnL = gDayReal + fl;
   if(gHalted) return;
   bool hu = InpMaxDailyLossUSD > 0 && gDayPnL <= -InpMaxDailyLossUSD;
   bool hp = InpMaxDailyLossPct > 0 && gDayBal > 0 && gDayPnL <= -gDayBal * InpMaxDailyLossPct / 100.0;
   if(hu || hp) { CloseAll("daily loss limit"); gHalted = true; gHaltDay = gDayKey; Journal("HALT", 0, 0, 0, 0, 0, 0, 0, "-", "HALT", StringFormat("daily loss %.2f", gDayPnL), gDayPnL); }
  }

//+------------------------------------------------------------------+
//| 6 EXECUTION                                                      |
//+------------------------------------------------------------------+
double GSL(double sl) { return (InpUseGrid && InpGridNoSL) ? 0.0 : sl; }

double LotFor(double R)
  {
   if(InpLotMode == SW_RISK)
     {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv <= 0 || ts <= 0 || R <= 0) return 0;
      return NormLotRaw(AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 / (R / ts * tv), InpMaxLot);
     }
   double l = InpFixedLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) l = gSessLot; }
   return NormLotRaw(l, InpMaxLot);
  }

bool PlaceStop(int side, double lot, double price, double sl, double tp, datetime expiry, string cmt)
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point + _Point;
   price = NormalizeDouble(price, _Digits); sl = sl > 0 ? NormalizeDouble(sl, _Digits) : 0; tp = NormalizeDouble(tp, _Digits);
   // price already through the trigger -> market entry
   if(side > 0 && ask >= price - lvl) return SendMarket(true, lot, sl, tp, cmt);
   if(side < 0 && bid <= price + lvl) return SendMarket(false, lot, sl, tp, cmt);
   long em = SymbolInfoInteger(_Symbol, SYMBOL_EXPIRATION_MODE);
   bool spec = (em & SYMBOL_EXPIRATION_SPECIFIED) == SYMBOL_EXPIRATION_SPECIFIED;
   ENUM_ORDER_TYPE_TIME tt = spec ? ORDER_TIME_SPECIFIED : ORDER_TIME_GTC;
   datetime exp = spec ? expiry : 0;
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_RETURN; list[2] = ORDER_FILLING_FOK; list[3] = ORDER_FILLING_IOC;
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      bool r = trade.OrderOpen(_Symbol, side > 0 ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP, lot, 0, price, sl, tp, tt, exp, cmt);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { trade.SetTypeFilling(gFill); return true; }
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      if(rc == TRADE_RETCODE_INVALID_EXPIRATION && tt == ORDER_TIME_SPECIFIED) { tt = ORDER_TIME_GTC; exp = 0; i--; continue; }
      Print("Stop order failed rc=", rc, " ", trade.ResultRetcodeDescription());
      break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

//--- position management: R memory, TP1 partial, BE, trailing, time exit
void ManagePositions()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if(StringFind(PositionGetString(POSITION_COMMENT), " G") >= 0) continue;      // grid legs are basket-managed
      bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP), vol = PositionGetDouble(POSITION_VOLUME);
      string kR = "R_" + IntegerToString((long)t), k1 = "T1_" + IntegerToString((long)t);
      if(!GVX(kR)) GVS(kR, sl > 0 ? MathAbs(op - sl) : MathMax(gATR, gPt));
      double R = GVG(kR);
      double px = isBuy ? bid : ask, prof = isBuy ? px - op : op - px;
      // time exit
      if(InpMaxHoldBars > 0 && TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) >= (long)InpMaxHoldBars * TFSec())
        { if(ClosePos(t)) { Print("EXECUTION: time exit ", t); continue; } }
      // TP1 partial + BE
      if(InpUseTP1 && !GVX(k1) && R > 0 && prof >= InpTP1R * R)
        {
         double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double cv = MathFloor(vol * InpTP1ClosePct / 100.0 / step + 1e-9) * step;
         if(cv >= mn && vol - cv >= mn - 1e-9) { if(trade.PositionClosePartial(t, NormalizeDouble(cv, 2))) Print("EXECUTION: TP1 partial ", DoubleToString(cv, 2), " closed"); }
         GVS(k1, 1);
         if(InpBEAfterTP1)
           {
            double be = NormalizeDouble(isBuy ? op + InpBEOffsetPts * gPt : op - InpBEOffsetPts * gPt, _Digits);
            bool better = isBuy ? (sl == 0 || be > sl) : (sl == 0 || be < sl);
            bool valid = isBuy ? be < bid - lvl : be > ask + lvl;
            if(better && valid) trade.PositionModify(t, be, tp);
           }
         continue;
        }
      // trailing after TP1
      if(InpUseTP1 && InpTrailAfterTP1 && GVX(k1) && gATR > 0)
        {
         double ns = NormalizeDouble(isBuy ? px - InpTrailATR * gATR : px + InpTrailATR * gATR, _Digits);
         bool better = isBuy ? ns > sl + _Point : (sl == 0 || ns < sl - _Point);
         bool valid = isBuy ? ns < bid - lvl : ns > ask + lvl;
         if(better && valid) trade.PositionModify(t, ns, tp);
        }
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
   if(n < InpGridMaxLegs && gap > 0 && (side > 0 ? px <= lastPx - gap : px >= lastPx + gap) && !gHalted && !gKill)
     {
      double lot = GridLot(n + 1, firstLot);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + " G" + IntegerToString(n + 1))) { Print("GRID leg ", n + 1, " lot ", DoubleToString(lot, 2)); return; }
     }
   if(n >= 2)
     {
      double avg = pv / lots, tp = InpGridTPPts > 0 ? NormalizeDouble(avg + side * InpGridTPPts * gPt, _Digits) : 0;
      double sl = (n >= InpGridMaxLegs && InpGridHardSLPts > 0) ? NormalizeDouble(lastPx - side * InpGridHardSLPts * gPt, _Digits) : 0;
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
      if(InpPairClose && n >= 3 && bestT != worstT && bestP + worstP >= InpPairProfit) { ClosePos(bestT); ClosePos(worstT); Print("Pair close: ", DoubleToString(bestP + worstP, 2)); }
     }
  }

//+------------------------------------------------------------------+
//| 3 HUNTER + pipeline on each new signal bar                       |
//+------------------------------------------------------------------+
void DrawLevels(MqlRates &r[], int n)
  {
   if(!gDraw || !InpDrawLevels) return;
   ObjectsDeleteAll(0, PFX + "LQ_");
   datetime tEnd = TimeCurrent() + 6 * TFSec();
   int shown = 0;
   for(int i = 0; i < gLiqN && shown < 24; i++)
     {
      string nm = PFX + "LQ_" + IntegerToString(i);
      ObjectCreate(0, nm, OBJ_TREND, 0, gLiq[i].t, gLiq[i].price, tEnd, gLiq[i].price);
      ObjectSetInteger(0, nm, OBJPROP_COLOR, gLiq[i].side > 0 ? clrTomato : clrMediumSeaGreen);
      ObjectSetInteger(0, nm, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, nm, OBJPROP_WIDTH, gLiq[i].kind == "SWING" ? 1 : 2);
      ObjectSetInteger(0, nm, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
      ObjectSetString(0, nm, OBJPROP_TOOLTIP, (gLiq[i].side > 0 ? "Buy-side liquidity " : "Sell-side liquidity ") + gLiq[i].kind);
      shown++;
     }
  }

void SweepMarker(int side, datetime t, double price, string txt)
  {
   if(!gDraw || !InpDrawLevels) return;
   string n = PFX + "SW_" + IntegerToString((long)t);
   ObjectCreate(0, n, side < 0 ? OBJ_ARROW_DOWN : OBJ_ARROW_UP, 0, t, price);
   ObjectSetInteger(0, n, OBJPROP_COLOR, side < 0 ? clrTomato : clrLime);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, side < 0 ? ANCHOR_BOTTOM : ANCHOR_TOP);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, txt);
  }

void NewBarPipeline()
  {
   int need = InpLookback + InpSwingK + 5;
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpSigTF, 1, need, r);
   if(n < InpSwingK * 2 + 10 || gATR <= 0 || gEMA <= 0) return;
   MapLiquidity(r, n);
   DrawLevels(r, n);
   int i = n - 1;                                    // bar 1
   double hi = r[i].high, lo = r[i].low, op = r[i].open, cl = r[i].close, rng = hi - lo;
   if(rng <= 0) return;
   double A = gATR;
   BiasInvalidation(cl);
   for(int q = 0; q < gLiqN; q++)
     {
      double lvl = gLiq[q].price;
      int side = 0; double depth = 0, wick = 0;
      if(gLiq[q].side > 0 && hi > lvl + InpMinSweepATR * A && hi - lvl < InpMaxSweepATR * A && cl < lvl)
        { wick = (hi - MathMax(op, cl)) / rng; if(wick >= InpMinWick) { side = -1; depth = (hi - lvl) / A; } }
      if(side == 0 && gLiq[q].side < 0 && lo < lvl - InpMinSweepATR * A && lvl - lo < InpMaxSweepATR * A && cl > lvl)
        { wick = (MathMin(op, cl) - lo) / rng; if(wick >= InpMinWick) { side = 1; depth = (lvl - lo) / A; } }
      if(side == 0) continue;
      // ---- 3 HUNTER found a sweep
      gSigToday++;
      bool withTrend = side > 0 ? cl > gEMA : cl < gEMA;
      gLastSweep = StringFormat("%s swept %s %s @ %s (wick %.0f%%, depth %.2f ATR) %s", side < 0 ? "Buy-side" : "Sell-side", gLiq[q].kind,
                                side < 0 ? "high" : "low", DoubleToString(lvl, _Digits), wick * 100, depth, TimeToString(r[i].time, TIME_MINUTES));
      SweepMarker(side, r[i].time, side < 0 ? hi : lo, gLastSweep);
      // ---- 4 ANALYST hard rules
      double spr = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double trig = side < 0 ? lo : hi + spr;
      double sl = side < 0 ? hi + InpSLBufATR * A + spr : lo - InpSLBufATR * A;
      double R = MathAbs(trig - sl), tp = trig + side * InpTP2R * R;
      int score = AnalystScore(side, depth, wick, gLiq[q].kind, withTrend);
      string why = "";
      string bw;
      if(!BiasAllows(side, lvl, bw)) why = bw;
      else if(InpTrendFilter == TF_WITH && !withTrend) why = "against EMA trend";
      else if(InpTrendFilter == TF_AGAINST && withTrend) why = "with EMA trend (filter = against)";
      else if(R < InpMinRATR * A || R > InpMaxRATR * A) why = StringFormat("risk %.2f ATR outside %.1f-%.1f", R / A, InpMinRATR, InpMaxRATR);
      else if(score < InpMinScore) why = StringFormat("score %d < %d", score, InpMinScore);
      string claude = gClaudeOn ? "pending" : "off";
      if(why == "" && gClaudeOn)
        {
         string summary = StringFormat("%s %s. Swept %s %s at %s, sweep candle H %s L %s O %s C %s. Wick %.0f%%, depth %.2f ATR. ATR %.2f. EMA%d %s (price %s it). "
                                       "Spread %.0f pts. Session %s. Entry stop %s, SL %s, TP %s (%.1fR). Analyst score %d.", _Symbol, EnumToString(InpSigTF), gLiq[q].kind,
                                       side < 0 ? "high" : "low", DoubleToString(lvl, _Digits), DoubleToString(hi, _Digits), DoubleToString(lo, _Digits), DoubleToString(op, _Digits),
                                       DoubleToString(cl, _Digits), wick * 100, depth, A, InpEMAPeriod, DoubleToString(gEMA, _Digits), cl > gEMA ? "above" : "below", gSpreadPts,
                                       gSessNames, DoubleToString(trig, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), InpTP2R, score);
         string rs;
         int v = AskClaude(summary, rs);
         if(v == 0) { why = "Claude SKIP: " + rs; claude = "SKIP"; }
         else if(v == 1) claude = "TAKE";
         else { claude = "FAIL"; if(!InpClaudeFailTake) why = "Claude failed: " + rs; }
         gLastClaude = claude + ": " + rs;
        }
      gLastAnalyst = StringFormat("score %d | %s | trend %s | R %.2f ATR", score, why == "" ? "APPROVED" : "REJECTED: " + why, withTrend ? "with" : "against", R / A);
      if(why != "") { gVetoToday++; gLastVeto = why; Journal("SIGNAL", side, lvl, side < 0 ? hi : lo, trig, sl, tp, score, claude, "VETO", why, 0); return; }
      // ---- 5 GUARDIAN
      string g;
      if(!Guardian(side, g)) { gVetoToday++; gLastVeto = g; gLastAnalyst += " | GUARDIAN VETO: " + g; Journal("SIGNAL", side, lvl, side < 0 ? hi : lo, trig, sl, tp, score, claude, "VETO", g, 0); return; }
      // ---- 6 EXECUTION
      double lot = LotFor(R);
      if(lot <= 0) return;
      datetime expiry = iTime(_Symbol, InpSigTF, 0) + InpConfirmBars * TFSec();
      string cmt = InpComment + (side > 0 ? " B" : " S") + IntegerToString(score);
      if(PlaceStop(side, lot, trig, GSL(sl), tp, expiry, cmt))
        {
         gSet.active = true; gSet.side = side; gSet.trig = trig; gSet.ext = side < 0 ? hi : lo; gSet.level = lvl; gSet.sl = sl; gSet.tp = tp; gSet.R = R;
         gSet.expiry = expiry; gSet.barT = r[i].time; gSet.score = score; gSet.kind = gLiq[q].kind;
         gTakenToday++; gTradesToday++;
         gLastSignal = StringFormat("%s stop %s SL %s TP %s (%.1fR) lot %.2f", side > 0 ? "BUY" : "SELL", DoubleToString(trig, _Digits), DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), InpTP2R, lot);
         Print("EXECUTION: ", gLastSignal);
         Journal("SIGNAL", side, lvl, gSet.ext, trig, sl, tp, score, claude, "TAKEN", "sweep " + gSet.kind, 0);
        }
      return;                                       // one setup per bar
     }
  }

void SetupExpiry()
  {
   if(!gSet.active) return;
   int pos, pend; CountMine(pos, pend);
   if(pend == 0) { gSet.active = pos > 0; return; }
   if(TimeCurrent() >= gSet.expiry)
     {
      for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && MyOrder()) trade.OrderDelete(t); }
      gSet.active = false;
      Print("EXECUTION: entry not confirmed within ", InpConfirmBars, " bars - order removed");
      Journal("EXPIRE", gSet.side, gSet.level, gSet.ext, gSet.trig, gSet.sl, gSet.tp, gSet.score, "-", "EXPIRED", "no break of the sweep candle", 0);
     }
  }

//--- extra buttons: KILL + CLAUDE
void ExtraButton(string id, string txt, int x, int y, int w, color bg)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_ZORDER, 10);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w); ObjectSetInteger(0, n, OBJPROP_YSIZE, 20);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg); ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

bool ExtraClick(string sparam)
  {
   if(sparam == PFX + "KILLBTN")
     {
      gKill = !gKill;
      GVS("KILL", gKill ? 1 : 0);
      if(gKill) { CloseAll("KILL switch"); Journal("KILL", 0, 0, 0, 0, 0, 0, 0, "-", "KILL", "kill switch pressed", 0); }
      else Print("KILL switch released - trading resumes");
      return true;
     }
   if(sparam == PFX + "CLAUDEBTN")
     {
      if(InpClaudeKey == "") { Print("CLAUDE: no API key in the inputs"); gClaudeOn = false; return true; }
      gClaudeOn = !gClaudeOn;
      Print("CLAUDE analyst ", gClaudeOn ? "ON" : "OFF");
      return true;
     }
   return false;
  }
//+------------------------------------------------------------------+
//| Dashboard (10 styles) + lines                                    |
//+------------------------------------------------------------------+
void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   int rows = 18, w = 760;
   TRect("BG", InpDashX, InpDashY, w, rows * RowH() + 22, TH.bg, TH.border);
   TRect("HEAD", InpDashX + 1, InpDashY + 1, w - 2, RowH() + 6, TH.head, TH.head);
   string sp = TH.sep;
   TLbl(0, U("SRK Liquidity Sweep - 7 Agents") + sp + _Symbol + " " + EnumToString(InpSigTF) + sp + "magic " + IntegerToString(InpMagic) + sp + TH.name, TH.title);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool spOK = gGold ? gSpreadPts <= InpMaxSpreadPts : (gATR <= 0 || gSpreadPts * gPt <= InpMaxSpreadATR * gATR);
   TLbl(1, StringFormat("1 %s%s%sspread %.0f pts%sATR %.2f%sEMA%d %s (%s)%ssession %s", U("Scout: "), DoubleToString(bid, _Digits), sp, gSpreadPts, sp, gATR, sp, InpEMAPeriod,
        DoubleToString(gEMA, _Digits), bid > gEMA ? "UP" : "DOWN", sp, gSessNames), spOK ? TH.text : TH.bad);
   int nb = 0, ns = 0; double nearB = 0, nearS = 0;
   for(int i = 0; i < gLiqN; i++)
     {
      if(gLiq[i].side > 0) { nb++; if(gLiq[i].price > bid && (nearB == 0 || gLiq[i].price < nearB)) nearB = gLiq[i].price; }
      else { ns++; if(gLiq[i].price < bid && (nearS == 0 || gLiq[i].price > nearS)) nearS = gLiq[i].price; }
     }
   TLbl(2, StringFormat("2 %sbuy-side %d (nearest %s)%ssell-side %d (nearest %s)", U("Mapper: "), nb, nearB > 0 ? DoubleToString(nearB, _Digits) : "-", sp, ns, nearS > 0 ? DoubleToString(nearS, _Digits) : "-"), TH.accent);
   TLbl(3, "3 " + U("Hunter: ") + gLastSweep, gLastSweep == "-" ? TH.dim : TH.warn);
   TLbl(4, "4 " + U("Analyst: ") + gLastAnalyst, StringFind(gLastAnalyst, "APPROVED") >= 0 ? TH.good : (gLastAnalyst == "-" ? TH.dim : TH.bad));
   TLbl(5, "  " + U("Claude: ") + (gClaudeOn ? "ON (" + InpClaudeModel + ")" : (InpClaudeKey == "" ? "OFF (no key)" : "OFF")) + sp + "last: " + gLastClaude, gClaudeOn ? TH.accent : TH.dim);
   string gs = gKill ? "KILL SWITCH ON" : (gHalted ? "HALTED (daily loss)" : (TimeCurrent() < gPauseUntil ? "PAUSED (losing streak)" : "OK"));
   TLbl(6, StringFormat("5 %sday P/L %.2f%strades %d/%d%sloss streak %d/%d%s%s%slast veto: %s", U("Guardian: "), gDayPnL, sp, gTradesToday, InpMaxTradesDay, sp, gLossStreak, InpLossStreak, sp, gs, sp, gLastVeto),
        gs == "OK" ? TH.good : TH.bad);
   int pos, pend; CountMine(pos, pend);
   string ex = "idle - waiting for a sweep";
   if(pend > 0) ex = StringFormat("%s stop %s waiting break (until %s) SL %s TP %s", gSet.side > 0 ? "BUY" : "SELL", DoubleToString(gSet.trig, _Digits), TimeToString(gSet.expiry, TIME_MINUTES), DoubleToString(gSet.sl, _Digits), DoubleToString(gSet.tp, _Digits));
   if(pos > 0)
     {
      double pl = 0; for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) pl += PositionGetDouble(POSITION_PROFIT); }
      ex = StringFormat("%d position(s) open, P/L %.2f%sTP1 %s%sTP %.1fR", pos, pl, sp, InpUseTP1 ? DoubleToString(InpTP1R, 1) + "R " + DoubleToString(InpTP1ClosePct, 0) + "%" : "off", sp, InpTP2R);
     }
   TLbl(7, "6 " + U("Execution: ") + ex, pos > 0 ? TH.good : (pend > 0 ? TH.accent : TH.dim));
   TLbl(8, StringFormat("7 %stoday signals %d%staken %d%svetoed %d%swins %d losses %d%sjournal: Common\\Files\\SRK_Sweep_Journal_%s.csv", U("Chronicle: "), gSigToday, sp, gTakenToday, sp, gVetoToday, sp, gWinsToday, gLossToday, sp, _Symbol), TH.text);
   string nw = "news: off";
   if(InpUseNews) nw = gNewsBlock ? "NEWS BLOCK " + gNextNewsTitle : (gNextNewsT > 0 ? "next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent())) : "no news loaded (" + IntegerToString(ArraySize(gNT)) + ")");
   TLbl(9, U("News: ") + nw + sp + StringFormat("-%d/+%d min", InpNewsBeforeMin, InpNewsAfterMin), gNewsBlock ? TH.warn : TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(10, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%sgrid %s%slots %s", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, InpUseGrid ? "ON" : "off", sp, InpLotMode == SW_FIXED ? DoubleToString(InpFixedLot, 2) + " fixed" : DoubleToString(InpRiskPct, 1) + "% risk"), (fri || hol) ? TH.warn : TH.dim);
   TLbl(11, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(12);
   ThemeButton(12);
   int y = InpDashY + 8 + 13 * 17 + 6;
   ExtraButton("KILLBTN", gKill ? "KILL ON - click to resume" : "KILL SWITCH", InpDashX + 8, y, 200, gKill ? C'200,0,0' : C'110,20,20');
   ExtraButton("CLAUDEBTN", gClaudeOn ? "CLAUDE ANALYST ON" : "CLAUDE ANALYST OFF", InpDashX + 214, y, 180, gClaudeOn ? C'90,60,160' : C'50,50,70');
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(15, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 5 ? TH.warn : TH.text);
   TLbl(17, BiasText(), BiasActive() ? (gB.upHit || gB.dnHit ? TH.warn : TH.accent) : TH.dim);
   TLbl(16, StringFormat("%s%s%sGMT %s%slast: %.70s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, TimeToString(GMTNow(), TIME_MINUTES), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   double btp = 0, stp = 0, bsl = 0, ssl = 0, bop = 0, sop = 0, bp = 0, spn = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) { btp = PositionGetDouble(POSITION_TP); bsl = PositionGetDouble(POSITION_SL); bop = PositionGetDouble(POSITION_PRICE_OPEN); }
      else { stp = PositionGetDouble(POSITION_TP); ssl = PositionGetDouble(POSITION_SL); sop = PositionGetDouble(POSITION_PRICE_OPEN); }
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || !MyOrder()) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(ot == ORDER_TYPE_BUY_STOP) { bp = OrderGetDouble(ORDER_PRICE_OPEN); if(btp == 0) btp = OrderGetDouble(ORDER_TP); if(bsl == 0) bsl = OrderGetDouble(ORDER_SL); }
      if(ot == ORDER_TYPE_SELL_STOP) { spn = OrderGetDouble(ORDER_PRICE_OPEN); if(stp == 0) stp = OrderGetDouble(ORDER_TP); if(ssl == 0) ssl = OrderGetDouble(ORDER_SL); }
     }
   HL("BTP", btp, InpBuyTPClr, 4, STYLE_SOLID, "Buy TP");   HL("STP", stp, InpSellTPClr, 4, STYLE_SOLID, "Sell TP");
   HL("BSL", bsl, clrRed, 2, STYLE_SOLID, "Buy SL");        HL("SSL", ssl, clrRed, 2, STYLE_SOLID, "Sell SL");
   HL("BBE", bop, InpBEClr, 3, STYLE_SOLID, "Buy entry/BE"); HL("SBE", sop, InpBEClr, 3, STYLE_SOLID, "Sell entry/BE");
   HL("BPEND", bp, InpBuyTPClr, 1, STYLE_DASH, "Buy stop (sweep break)"); HL("SPEND", spn, InpSellTPClr, 1, STYLE_DASH, "Sell stop (sweep break)");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   gGold   = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   gPt     = gGold ? 0.01 : _Point;
   gMagic  = InpMagic;
   PFX     = "SRKSW_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKSW_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hATR = iATR(_Symbol, InpSigTF, MathMax(2, InpATRPeriod));
   hEMA = iMA(_Symbol, InpSigTF, MathMax(2, InpEMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   if(hATR == INVALID_HANDLE || hEMA == INVALID_HANDLE) { Print("indicator handles failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   gKill = !gTester && GVX("KILL") && GVG("KILL") > 0.5;
   gClaudeOn = InpUseClaude && InpClaudeKey != "" && !gTester;
   if(InpUseClaude && gTester) Print("CLAUDE: not available in the Strategy Tester (no internet) - rule-based analyst only");
   if(InpUseClaude && InpClaudeKey == "") Print("CLAUDE: InpUseClaude=true but no API key - rule-based analyst only");
   if(!gTester && Period() != InpSigTF) Print("TIP: open the chart on ", EnumToString(InpSigTF), " to see the levels and sweeps on the same candles.");
   BiasManual();
   if(InpBiasSource == BIAS_URL_FILE) { gB.dir = DIR_AUTO; gB.src = gTester ? "file (tester: AUTO)" : "file loading"; BiasFetch(); }
   if(!gTester) Print(BiasText());
   gSet.active = false;
   gDayKey = 0;
   EventSetTimer(1);
   Print(StringFormat("SRK LIQUIDITY SWEEP 7-AGENT EA started | %s | trend filter %s | TP %.1fR | TP1 %s | Claude %s%s", EnumToString(InpSigTF),
                      InpTrendFilter == TF_WITH ? "WITH" : (InpTrendFilter == TF_OFF ? "OFF" : "AGAINST"), InpTP2R, InpUseTP1 ? "ON" : "off", gClaudeOn ? "ON" : "off", gKill ? " | KILL SWITCH ON" : ""));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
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
   BiasFetch();
   UpdateNews(TimeCurrent());
   DrawDashboard();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   gHistDirty = true;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic || HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol) return;
   long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY) return;
   double p = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_SWAP) + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
   long pid = HistoryDealGetInteger(trans.deal, DEAL_POSITION_ID);
   long rsn = HistoryDealGetInteger(trans.deal, DEAL_REASON);
   string why = rsn == DEAL_REASON_SL ? "SL" : (rsn == DEAL_REASON_TP ? "TP" : "EA close");
   if(PositionSelectByTicket((ulong)pid)) { Journal("PARTIAL", 0, 0, 0, 0, 0, 0, 0, "-", "TP1", "partial close", p); return; }
   if(p >= 0) { gWinsToday++; gLossStreak = 0; }
   else
     {
      gLossToday++; gLossStreak++;
      if(InpLossStreak > 0 && gLossStreak >= InpLossStreak)
        {
         gPauseUntil = TimeCurrent() + InpLossPauseMin * 60;
         Print(StringFormat("GUARDIAN: %d losses in a row - pause %d min", gLossStreak, InpLossPauseMin));
         gLossStreak = 0;
        }
     }
   GlobalVariableDel(gGV + "R_" + IntegerToString(pid));
   GlobalVariableDel(gGV + "T1_" + IntegerToString(pid));
   Journal("CLOSE", 0, 0, 0, 0, 0, 0, 0, "-", p >= 0 ? "WIN" : "LOSS", why, p);
  }

void OnTick()
  {
   if(!EveryTickOK()) return;
   UpdateNews(TimeCurrent());
   Scout();
   DailyGuard();
   datetime bt = iTime(_Symbol, InpSigTF, 0);
   if(bt != gLastSigBar && bt > 0)
     {
      gLastSigBar = bt;
      if(!gKill && !gHalted) NewBarPipeline();
     }
   SetupExpiry();
   ManagePositions();
   if(InpUseGrid) { GridSide(1); GridSide(-1); }
   DrawLines();
   DrawDashboard();
  }

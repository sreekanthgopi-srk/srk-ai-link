//+------------------------------------------------------------------+
//|                            SRK_XAU_BiDirection_Scalper_v2_EA.mq5 |
//|  XAUUSD port of SRK BTC BiDirection Scalper v2 - same logic:     |
//|  M15 strong-trend filter (ADX rising + EMA50/200 stack + slope + |
//|  Choppiness < 50), H1 VOLATILITY FILTER (ATR >= 1.2x median),    |
//|  AI safety layer, offset buy/sell stops that follow price, fixed |
//|  SL, break-even, distance trailing, no TP.                       |
//|  GOLD VALUES = BTC values x 0.0366 (gold M1 ATR $1.41 vs BTC     |
//|  $38.49, 2026): offset $1.10, SL $3.30, BE $1.10/+0.22, trail    |
//|  start $1.65 dist $1.10, slope $1.10, round step $20.            |
//|  TEST NOTE: this exact port on 12 gold M1 weeks 2026 = -0.22R     |
//|  per trade, PF 0.54 (worst case). DEMO ONLY - confirm with real  |
//|  ticks. BTC v2 itself tested PF 1.49 on BTC.                     |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "2.00"
#property description "XAUUSD port of BTC BiDirection v2: bracket scalper with M15 strong-trend + choppiness filter + H1 volatility filter + AI safety. SL + trailing SL, no TP. Gold-scaled values."
#property description "Mode 2: auto round-level stops with level trailing."
#property description "Backtest: Strategy Tester Modelling = Every tick based on real ticks."

#include <Trade\Trade.mqh>

enum ENUM_AI_SOURCE
  {
   AISRC_LOCAL_THEN_URL = 0, // VPS local file first, GitHub as backup
   AISRC_LOCAL          = 1, // VPS local file only
   AISRC_URL            = 2  // GitHub file only
  };

enum ENUM_LOT_MODE
  {
   LOTM_RISK  = 0, // Risk % of balance per trade (from SL)
   LOTM_FIXED = 1  // Fixed lot (session lots when sessions on)
  };

enum ENUM_LEVEL_MODE
  {
   LVL_OFFSET = 0, // Scalping: stops at price +/- offset, follow price (HexaFX style)
   LVL_ROUND  = 1  // Round levels: next $ step above / below
  };

enum ENUM_TRAIL_MODE
  {
   TRAIL_OFF        = 0, // Off: fixed TP at next level
   TRAIL_LEVEL      = 1, // Level trailing: lock SL at each passed level, no TP (video)
   TRAIL_DISTANCE   = 2, // Distance trailing: SL follows price by fixed $
   TRAIL_LEVEL_DIST = 3  // Both: level lock + distance trail (tighter wins)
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

input group "===== Entry Levels ====="
input ENUM_LEVEL_MODE InpLevelMode = LVL_OFFSET; // Level mode
input double InpOffset       = 1.10;  // Scalping: stop distance from price ($, gold = BTC 30 x 0.0366)
input double InpRecenter     = 0.37;  // Scalping: pull a stop closer when price moves away more than this ($)
input double InpLevelStep    = 20;    // Round mode: level step $ (also used by LEVEL trailing)
input double InpMinDist      = 2.2;   // Round mode: min distance price -> level ($)
input bool   InpUseBuys      = true;  // Place buy stops
input bool   InpUseSells     = true;  // Place sell stops
input bool   InpOCO          = false; // OCO: cancel the other side when one triggers
input int    InpCooldownMin  = 0;     // Wait N minutes after a trade closes before re-arming that side
input ENUM_TIMEFRAMES InpTF  = PERIOD_M1; // Chart / dashboard timeframe

input group "===== Strong Trend Filter (no trend / chop = no trade) ====="
input bool   InpUseTrend     = true;       // Trade only with a strong trend
input ENUM_TIMEFRAMES InpTrendTF = PERIOD_M15; // Trend timeframe
input int    InpADXPeriod    = 14;         // ADX period
input double InpADXMin       = 25;         // ADX must be >= this (strength)
input bool   InpADXRising    = true;       // ADX must be rising (momentum building)
input int    InpEMAFast      = 50;         // Fast EMA
input int    InpEMASlow      = 200;        // Slow EMA
input bool   InpUseEMAStack  = true;       // Buys: price > EMA fast > EMA slow (mirror for sells)
input double InpMinSlope     = 1.10;       // EMA fast slope over 3 bars must be >= $ (0 = off)
input bool   InpUseChop      = true;       // Choppiness Index filter
input int    InpChopPeriod   = 14;         // Choppiness period
input double InpChopMax      = 50;         // CHOP must be below this (lower = stronger trend, 38.2 strict)

input group "===== Volatility Filter (v2, tested) ====="
input bool   InpUseVolFilter    = true;      // Trade only when gold moves faster than normal
input ENUM_TIMEFRAMES InpVolTF  = PERIOD_H1; // Volatility timeframe
input int    InpVolATR          = 14;        // ATR period
input int    InpVolLookback     = 200;       // Normal = median ATR of the last N candles
input double InpVolMin          = 1.2;       // Arm orders only when ATR >= this x normal (tested 1.2)

input group "===== AI Safety Layer (brain file) ====="
input bool   InpUseAILink       = true;      // Read the AI brain (live only)
input ENUM_AI_SOURCE InpAISource = AISRC_LOCAL_THEN_URL; // Source: VPS file first, GitHub as backup
input string InpAILocalFile     = "srk_signals.json"; // VPS file in Common\Files (srk_ai_live.py)
input int    InpAILocalMaxAgeMin= 5;         // VPS file older than this = stale
input string InpAILinkURL       = "https://raw.githubusercontent.com/sreekanthgopi-srk/srk-ai-link/main/signals.json"; // GitHub file (hourly)
input string InpAILinkToken     = "";        // Private repo only: GitHub token
input int    InpAILinkPollMin   = 5;         // Read the GitHub file every N minutes
input int    InpAILinkMaxAgeMin = 180;       // GitHub file older than this = stale
input bool   InpAILinkMode      = true;      // Obey AI PAUSE (no new orders while the brain says PAUSE)
input bool   InpAILinkSides     = false;     // Obey AI buy/sell (off: tested worse for the scalper)
input bool   InpAILinkRisk      = true;      // Obey AI risk multiplier (0.5x in volatility spikes)

input group "===== SL / TP / Trailing ====="
input double InpSL           = 3.30;  // Stop loss ($ from entry, gold)
input double InpTP           = 5.50;  // Take profit $ when trailing OFF
input double InpBEAt         = 1.10;  // Move SL to break-even at +$
input double InpBEOff        = 0.22;  // BE offset ($ locked, covers spread/commission)
input ENUM_TRAIL_MODE InpTrailMode = TRAIL_DISTANCE; // Trailing mode (scalping: DISTANCE)
input double InpLevelTrigger = 11;    // Level trail: lock a level when price is this $ beyond it
input double InpLevelLockBuf = 0;     // Level trail: lock SL this $ before the level (0 = at the level)
input double InpTrailStart   = 1.65;  // Distance trail: start after +$
input double InpTrailDist    = 1.10;  // Distance trail: SL $ behind price
input double InpSafetyTP     = 0;     // Trailing modes: TP $ (0 = NO TP, exit by SL / trailing SL only)

input group "===== Lot / Risk / Safety ====="
input ENUM_LOT_MODE InpLotMode   = LOTM_RISK; // Lot mode
input double InpRiskPct      = 0.5;   // Risk % per trade (SL $ based) - v2 default 0.5
input double InpFixedLot     = 0.01;  // Fixed lot
input double InpMaxLot       = 5.0;   // Max lot per trade
input double InpMaxSpread    = 0.50;  // Max spread to arm orders ($, gold)
input double InpDailyLossPct = 3.0;   // Stop for the day after this loss % (0 = off)
input bool   InpDeleteBlocked= true;  // Delete pending stops during news / closed sessions / Friday

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter (off = always in the market)
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs (Exness 0, VT Markets 2/3)
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap
input bool          InpTradeOutside    = false;       // Allow orders outside all sessions
input bool          InpSydOn    = false;   // Sydney: enable
input string        InpSydStart = "22:00"; // Sydney start (GMT)
input string        InpSydEnd   = "07:00"; // Sydney end (GMT)
input double        InpSydLot   = 0.01;    // Sydney lot (Fixed mode)
input bool          InpTokOn    = true;    // Tokyo: enable
input string        InpTokStart = "00:00"; // Tokyo start (GMT)
input string        InpTokEnd   = "09:00"; // Tokyo end (GMT)
input double        InpTokLot   = 0.01;    // Tokyo lot (Fixed mode)
input bool          InpLonOn    = true;    // London: enable
input string        InpLonStart = "08:00"; // London start (GMT, winter; summer 07:00)
input string        InpLonEnd   = "17:00"; // London end (GMT, winter; summer 16:00)
input double        InpLonLot   = 0.01;    // London lot (Fixed mode)
input bool          InpNYOn     = true;    // New York: enable
input string        InpNYStart  = "13:00"; // New York start (GMT, winter; summer 12:00)
input string        InpNYEnd    = "22:00"; // New York end (GMT, winter; summer 21:00)
input double        InpNYLot    = 0.01;    // New York lot (Fixed mode)
input bool          InpOvlOn    = false;   // London/NY overlap: own lot
input string        InpOvlStart = "13:00"; // Overlap start (GMT)
input string        InpOvlEnd   = "17:00"; // Overlap end (GMT)
input double        InpOvlLot   = 0.01;    // Overlap lot (Fixed mode)

input group "===== General ====="
input long   InpMagic    = 2026121232; // Magic number (gold port)
input string InpComment  = "SRKXAU2";  // Order comment
input int    InpSlippage = 30;         // Max slippage (points)
input bool   InpRequireRealTicks = true; // Backtest: stop if 1m OHLC / Open prices (use real ticks)

input group "===== Seed Timers ====="
input bool   InpUseBuySeedTime  = false;   // Use buy arming time window
input string InpBuySeedStart    = "00:00"; // Buy start (HH:MM)
input string InpBuySeedEnd      = "23:59"; // Buy end (HH:MM)
input bool   InpUseSellSeedTime = false;   // Use sell arming time window
input string InpSellSeedStart   = "00:00"; // Sell start (HH:MM)
input string InpSellSeedEnd     = "23:59"; // Sell end (HH:MM)
input bool   InpFridayStop      = true;    // Friday: stop new orders (gold closes for the weekend)
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = true;    // Block on CME holidays (2026-2036)

input group "===== High-Impact News Filter ====="
input bool   InpUseNews        = true;                   // Use news filter
input bool   InpNewsGlobal     = false;                  // Global (all currencies)
input string InpNewsCurrencies = "USD";                  // Currencies (comma list)
input int    InpNewsBeforeMin  = 30;                     // Minutes before news
input int    InpNewsAfterMin   = 30;                     // Minutes after news
input string InpNewsCSV        = "SRK_News_History.csv"; // Backtest file (Common\Files)

input group "===== Dashboard & Lines ====="
input bool  InpShowDash  = true;        // Show dashboard
input int   InpDashX     = 10;          // Dashboard X
input int   InpDashY     = 25;          // Dashboard Y
input color InpDashBg    = C'18,22,30'; // Dashboard background
input color InpBuyTPClr  = clrLime;     // Buy level / TP lines
input color InpSellTPClr = clrTomato;   // Sell level / TP lines
input color InpBEClr     = clrGold;     // SL / BE line

//+------------------------------------------------------------------+
//| Shared core: globals, add-ons, trading helpers, drawing          |
//+------------------------------------------------------------------+
CTrade   trade;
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
   return (PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic);
  }

bool MyOrder()
  {
   return (OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == InpMagic);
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

#define REG_NEUTRAL 0
#define REG_TREND   1
#define REG_RANGE   2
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
//| Globals                                                          |
//+------------------------------------------------------------------+
string gGV = "";
void   DrawDashboard();
void   GVS(string k, double v) { GlobalVariableSet(gGV + k, v); }
double GVG(string k)            { string n = gGV + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
void   GVD(string k)            { GlobalVariableDel(gGV + k); }

double Buf(int h, int buf, int s)
  {
   double b[1];
   if(h == INVALID_HANDLE || CopyBuffer(h, buf, s, 1, b) != 1) return EMPTY_VALUE;
   return b[0];
  }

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
//| Strategy: auto round-level bi-direction stops + level trailing   |
//+------------------------------------------------------------------+
int      gTrades[2], gWins[2];
int      gPrevPos[2] = {0, 0};
datetime gOpenT[2], gLastClose[2];
datetime gDayStart = 0;
double   gDayBal = 0;
bool     gDayStop = false;
string   gBlockWhy = "-";
double   gBuyLvl = 0, gSellLvl = 0;

//--- tester guard: stop on 1 minute OHLC / Open prices
datetime gTkBar = 0;
int      gTkCnt = 0, gTkMax = 0, gTkBars = 0;
bool     gTkChecked = false;

bool EveryTickOK()
  {
   if(!gTester || !InpRequireRealTicks || gTkChecked) return true;
   datetime m1 = iTime(_Symbol, PERIOD_M1, 0);
   if(m1 != gTkBar)
     {
      if(gTkBar > 0) { gTkBars++; if(gTkCnt > gTkMax) gTkMax = gTkCnt; }
      gTkBar = m1;
      gTkCnt = 0;
     }
   gTkCnt++;
   if(gTkBars < 60) return false;
   gTkChecked = true;
   if(gTkMax <= 4)
     {
      Print("BACKTEST STOPPED: modelling is '1 minute OHLC' or 'Open prices only' (max ", gTkMax,
            " ticks/min). Set Modelling = 'Every tick based on real ticks' and run again.");
      TesterStop();
      return false;
     }
   Print("Tick modelling OK (", gTkMax, " ticks in busiest minute) - trading enabled");
   return true;
  }

//+------------------------------------------------------------------+
//| Strong trend filter: ADX + DI + EMA stack/slope + Choppiness     |
//+------------------------------------------------------------------+
int    gAdxH = INVALID_HANDLE, gEmaFH = INVALID_HANDLE, gEmaSH = INVALID_HANDLE;
int    gTrend = 0;          // +1 strong up, -1 strong down, 0 no trade
string gTrendTxt = "-";
double gADX = 0, gPDI = 0, gMDI = 0, gCHOP = 0, gSlope = 0;

double TB(int h, int b, int s)
  {
   double v[1];
   if(h == INVALID_HANDLE || CopyBuffer(h, b, s, 1, v) != 1) return EMPTY_VALUE;
   return v[0];
  }

double Choppiness(int n)
  {
   double sumTR = 0, hh = -DBL_MAX, ll = DBL_MAX;
   for(int s = 1; s <= n; s++)
     {
      double h = iHigh(_Symbol, InpTrendTF, s), l = iLow(_Symbol, InpTrendTF, s), pc = iClose(_Symbol, InpTrendTF, s + 1);
      if(h <= 0 || l <= 0 || pc <= 0) return 100;
      sumTR += MathMax(h, pc) - MathMin(l, pc);
      hh = MathMax(hh, h); ll = MathMin(ll, l);
     }
   if(hh - ll <= 0 || sumTR <= 0) return 100;
   return 100.0 * MathLog10(sumTR / (hh - ll)) / MathLog10((double)n);
  }

void UpdateTrend()
  {
   if(!InpUseTrend) { gTrend = 0; gTrendTxt = "filter OFF"; return; }
   gADX = TB(gAdxH, 0, 1); gPDI = TB(gAdxH, 1, 1); gMDI = TB(gAdxH, 2, 1);
   double adx3 = TB(gAdxH, 0, 3);
   double ef = TB(gEmaFH, 0, 1), ef4 = TB(gEmaFH, 0, 4), es = TB(gEmaSH, 0, 1);
   double c = iClose(_Symbol, InpTrendTF, 1);
   gCHOP = InpUseChop ? Choppiness(MathMax(2, InpChopPeriod)) : 0;
   gTrend = 0;
   if(gADX == EMPTY_VALUE || ef == EMPTY_VALUE || es == EMPTY_VALUE || ef4 == EMPTY_VALUE) { gTrendTxt = "no data"; return; }
   gSlope = ef - ef4;
   if(gADX < InpADXMin)                       { gTrendTxt = StringFormat("NO TRADE: weak (ADX %.1f < %.0f)", gADX, InpADXMin); return; }
   if(InpADXRising && adx3 != EMPTY_VALUE && gADX <= adx3) { gTrendTxt = StringFormat("NO TRADE: ADX %.1f falling", gADX); return; }
   if(InpUseChop && gCHOP >= InpChopMax)      { gTrendTxt = StringFormat("NO TRADE: choppy (CHOP %.1f)", gCHOP); return; }
   bool up = gPDI > gMDI, dn = gMDI > gPDI;
   if(InpUseEMAStack) { up = up && c > ef && ef > es; dn = dn && c < ef && ef < es; }
   if(InpMinSlope > 0) { up = up && gSlope >= InpMinSlope; dn = dn && gSlope <= -InpMinSlope; }
   if(up)      { gTrend = 1;  gTrendTxt = StringFormat("STRONG UP (ADX %.1f, +DI %.0f > -DI %.0f, CHOP %.0f)", gADX, gPDI, gMDI, gCHOP); }
   else if(dn) { gTrend = -1; gTrendTxt = StringFormat("STRONG DOWN (ADX %.1f, -DI %.0f > +DI %.0f, CHOP %.0f)", gADX, gMDI, gPDI, gCHOP); }
   else          gTrendTxt = "NO TRADE: direction not aligned (DI / EMA / slope)";
  }

//+------------------------------------------------------------------+
//| Levels                                                           |
//+------------------------------------------------------------------+
double LevelAbove(double px)
  {
   double st = MathMax(InpLevelStep, _Point);
   double l = MathCeil(px / st - 1e-9) * st;
   if(l - px < InpMinDist) l += st;
   return NormalizeDouble(l, _Digits);
  }

double LevelBelow(double px)
  {
   double st = MathMax(InpLevelStep, _Point);
   double l = MathFloor(px / st + 1e-9) * st;
   if(px - l < InpMinDist) l -= st;
   return NormalizeDouble(l, _Digits);
  }

//+------------------------------------------------------------------+
//| Orders / positions                                               |
//+------------------------------------------------------------------+
int PosCount(bool isBuy)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      if(((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) == isBuy) n++;
     }
   return n;
  }

// returns number of pending stops on this side, price of the first one
ulong gPendTk = 0;
int PendInfo(bool isBuy, double &price)
  {
   int n = 0;
   price = 0;
   gPendTk = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !MyOrder()) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if((isBuy && ot == ORDER_TYPE_BUY_STOP) || (!isBuy && ot == ORDER_TYPE_SELL_STOP))
        { n++; if(price == 0) { price = OrderGetDouble(ORDER_PRICE_OPEN); gPendTk = tk; } }
     }
   return n;
  }

void DeletePend(bool isBuy, string why)
  {
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !MyOrder()) continue;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if((isBuy && ot == ORDER_TYPE_BUY_STOP) || (!isBuy && ot == ORDER_TYPE_SELL_STOP))
         if(trade.OrderDelete(tk)) n++;
     }
   if(n > 0) Print(isBuy ? "BUY" : "SELL", " stop deleted: ", why);
  }

double LotFor()
  {
   if(InpLotMode == LOTM_FIXED)
     {
      double l = InpFixedLot;
      if(gUseSess && gSessLot > 0) l = gSessLot;
      return NormLotRaw(l * AIRiskMult(), InpMaxLot);
     }
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0 || ts <= 0 || InpSL <= 0) return 0;
   double risk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0;
   return NormLotRaw(risk / (InpSL / ts * tv) * AIRiskMult(), InpMaxLot);
  }

//+------------------------------------------------------------------+
//| Daily loss limit                                                 |
//+------------------------------------------------------------------+
void UpdateDay()
  {
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayStart) { gDayStart = day; gDayBal = AccountInfoDouble(ACCOUNT_BALANCE); gDayStop = false; }
   if(InpDailyLossPct > 0 && !gDayStop && gDayBal > 0 &&
      AccountInfoDouble(ACCOUNT_EQUITY) <= gDayBal * (1.0 - InpDailyLossPct / 100.0))
     {
      gDayStop = true;
      Print("Daily loss limit hit (", DoubleToString(InpDailyLossPct, 1), "%) - no new orders today");
     }
  }

// can this side be armed right now?
//+------------------------------------------------------------------+
//| v2 volatility filter: H1 ATR vs its median                       |
//+------------------------------------------------------------------+
int      gVolH = INVALID_HANDLE;
double   gVolRatio = 0;
datetime gVolBar = 0;
void UpdateVol()
  {
   datetime bt = iTime(_Symbol, InpVolTF, 0);
   if(bt == 0 || bt == gVolBar) return;
   int n = MathMax(20, InpVolLookback);
   double a[];
   ArraySetAsSeries(a, true);
   if(CopyBuffer(gVolH, 0, 1, n, a) != n) return;              // closed candles only
   gVolBar = bt;
   double srt[];
   ArrayCopy(srt, a);
   ArraySort(srt);
   double med = (n % 2 == 1) ? srt[n / 2] : 0.5 * (srt[n / 2 - 1] + srt[n / 2]);
   gVolRatio = (med > 0) ? a[0] / med : 0;
  }

bool ArmAllowed(bool isBuy, datetime now)
  {
   string why;
   if(!SeedAllowedCommon(now, why)) { gBlockWhy = why; return false; }
   if(gDayStop)                   { gBlockWhy = "Daily loss stop"; return false; }
   if(!SessionOK())               { gBlockWhy = "Outside sessions"; return false; }
   if(!SeedTimeOK(isBuy, now))    { gBlockWhy = "Time window"; return false; }
   if(InpUseVolFilter && gVolRatio < InpVolMin) { gBlockWhy = StringFormat("Low volatility %.2fx < %.2fx", gVolRatio, InpVolMin); return false; }
   if(gAIOn && gAIFresh && InpAILinkMode && gAIMode == AI_PAUSE) { gBlockWhy = "AI brain: PAUSE"; return false; }
   if(!AISideOK(isBuy) || AIRiskMult() <= 0) { gBlockWhy = "AI brain: side / risk off"; return false; }
   double spr = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(spr > InpMaxSpread)         { gBlockWhy = "Spread " + DoubleToString(spr, 2); return false; }
   gBlockWhy = "OK";
   return true;
  }

//+------------------------------------------------------------------+
//| Arm / re-arm one side                                            |
//+------------------------------------------------------------------+
void ArmSide(bool isBuy, datetime now)
  {
   int sd = isBuy ? 0 : 1;
   if(isBuy && !InpUseBuys) return;
   if(!isBuy && !InpUseSells) return;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   bool scalp = (InpLevelMode == LVL_OFFSET);
   double lvl = scalp ? NormalizeDouble(isBuy ? ask + InpOffset : bid - InpOffset, _Digits)
                      : (isBuy ? LevelAbove(ask) : LevelBelow(bid));
   if(isBuy) gBuyLvl = lvl; else gSellLvl = lvl;

   double pp;
   int pend = PendInfo(isBuy, pp);
   if(PosCount(isBuy) > 0) return;                         // one trade per side
   if(InpOCO && PosCount(!isBuy) > 0) { if(pend > 0) DeletePend(isBuy, "OCO"); return; }
   if(InpUseTrend && ((isBuy && gTrend <= 0) || (!isBuy && gTrend >= 0)))
     { if(pend > 0) DeletePend(isBuy, gTrend == 0 ? "no strong trend" : "against trend"); return; }
   if(!ArmAllowed(isBuy, now)) { if(pend > 0 && InpDeleteBlocked) DeletePend(isBuy, gBlockWhy); return; }
   if(InpCooldownMin > 0 && gLastClose[sd] > 0 && now - gLastClose[sd] < InpCooldownMin * 60) return;

   double sl = isBuy ? lvl - InpSL : lvl + InpSL;
   double tp = 0;
   if(InpTrailMode == TRAIL_OFF) tp = isBuy ? lvl + InpTP : lvl - InpTP;
   else if(InpSafetyTP > 0)      tp = isBuy ? lvl + InpSafetyTP : lvl - InpSafetyTP;
   if(pend > 0)
     {
      if(scalp)
        {
         // HexaFX style: only pull the stop toward price when price moves away
         bool away = isBuy ? (lvl < pp - InpRecenter) : (lvl > pp + InpRecenter);
         if(!away) return;
         if(trade.OrderModify(gPendTk, lvl, NormalizeDouble(sl, _Digits), tp > 0 ? NormalizeDouble(tp, _Digits) : 0, ORDER_TIME_GTC, 0)) return;
         DeletePend(isBuy, "modify failed, re-place");
        }
      else
        {
         if(MathAbs(pp - lvl) < _Point * 0.5) return;          // already at the right level
         DeletePend(isBuy, "level moved to " + DoubleToString(lvl, _Digits));
        }
     }
   double lot = LotFor();
   if(lot <= 0) return;
   if(SendPending(isBuy, lot, lvl, sl, tp, InpComment + (isBuy ? " BUY " : " SELL ") + DoubleToString(lvl, 0)))
      Print(isBuy ? "BUY STOP " : "SELL STOP ", DoubleToString(lvl, _Digits), " lot ", DoubleToString(lot, 2),
            " SL ", DoubleToString(sl, _Digits), " TP ", tp > 0 ? DoubleToString(tp, _Digits) : "trail");
  }

//+------------------------------------------------------------------+
//| Manage open trades: BE, level trailing, distance trailing        |
//+------------------------------------------------------------------+
void ManagePositions()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double st = MathMax(InpLevelStep, _Point);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      bool isBuy = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double op = PositionGetDouble(POSITION_PRICE_OPEN), cs = PositionGetDouble(POSITION_SL), ct = PositionGetDouble(POSITION_TP);
      double px = isBuy ? bid : ask;
      double prof = isBuy ? px - op : op - px;
      double ns = cs;

      if(InpBEAt > 0 && prof >= InpBEAt)
        {
         double be = isBuy ? op + InpBEOff : op - InpBEOff;
         if(isBuy ? (ns < be) : (ns > be || ns == 0)) ns = be;
        }
      if(InpTrailMode == TRAIL_LEVEL || InpTrailMode == TRAIL_LEVEL_DIST)
        {
         if(isBuy)
           {
            double lk = MathFloor((px - InpLevelTrigger) / st + 1e-9) * st;   // highest level passed by trigger $
            if(lk > op + _Point) { double t = lk - InpLevelLockBuf; if(t > ns) ns = t; }
           }
         else
           {
            double lk = MathCeil((px + InpLevelTrigger) / st - 1e-9) * st;
            if(lk < op - _Point) { double t = lk + InpLevelLockBuf; if(ns == 0 || t < ns) ns = t; }
           }
        }
      if((InpTrailMode == TRAIL_DISTANCE || InpTrailMode == TRAIL_LEVEL_DIST) && prof >= InpTrailStart)
        {
         double t = isBuy ? px - InpTrailDist : px + InpTrailDist;
         if(isBuy ? (t > ns) : (ns == 0 || t < ns)) ns = t;
        }
      ns = NormalizeDouble(ns, _Digits);
      if(MathAbs(ns - cs) < _Point * 0.5) continue;
      if(isBuy && ns > bid - lvl) continue;
      if(!isBuy && ns < ask + lvl) continue;
      if(trade.PositionModify(tk, ns, ct))
         Print(isBuy ? "BUY" : "SELL", " SL moved to ", DoubleToString(ns, _Digits), " (price ", DoubleToString(px, _Digits), ")");
     }
  }

// count trades / wins when a side goes from open to flat
void TrackStats()
  {
   for(int sd = 0; sd < 2; sd++)
     {
      bool isBuy = (sd == 0);
      int n = PosCount(isBuy);
      if(n > 0 && gPrevPos[sd] == 0) { gOpenT[sd] = TimeCurrent(); gTrades[sd]++; }
      if(n == 0 && gPrevPos[sd] > 0)
        {
         gLastClose[sd] = TimeCurrent();
         double p = 0;
         if(HistorySelect(gOpenT[sd] - 60, TimeCurrent() + 60))
            for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
              {
               ulong d = HistoryDealGetTicket(i);
               if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
               if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;
               if((ENUM_DEAL_TYPE)HistoryDealGetInteger(d, DEAL_TYPE) != (isBuy ? DEAL_TYPE_SELL : DEAL_TYPE_BUY)) continue;
               p += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
              }
         if(p > 0) gWins[sd]++;
         Print(isBuy ? "BUY" : "SELL", " trade closed, result ", DoubleToString(p, 2));
        }
      gPrevPos[sd] = n;
      // OCO: one side triggered -> remove the other side's stop
      if(InpOCO && n > 0) { double pp; if(PendInfo(!isBuy, pp) > 0) DeletePend(!isBuy, "OCO - other side triggered"); }
     }
  }

//+------------------------------------------------------------------+
//| Dashboard                                                        |
//+------------------------------------------------------------------+
string TrailName()
  {
   switch(InpTrailMode)
     {
      case TRAIL_OFF:        return "OFF (fixed TP)";
      case TRAIL_LEVEL:      return "LEVEL lock (+$" + DoubleToString(InpLevelTrigger, 1) + " past level)";
      case TRAIL_DISTANCE:   return "DISTANCE $" + DoubleToString(InpTrailDist, 2) + " after +$" + DoubleToString(InpTrailStart, 2);
      case TRAIL_LEVEL_DIST: return "LEVEL + DISTANCE";
     }
   return "-";
  }

void DrawDashboard()
  {
   if(!InpShowDash) return;
   static datetime last = 0;
   if(!gDashForce && TimeLocal() == last) return;
   last = TimeLocal();
   gDashForce = false;
   DashBG(17, 680);
   Lbl(0, "SRK XAU BI-DIRECTION SCALPER v2 (BTC port)  |  " + _Symbol + "  |  magic " + IntegerToString(InpMagic), clrGold);
   Lbl(1, StringFormat("%s | SL $%.2f | TP $%.2f | BE +$%.2f | Trail: %s | OCO %s",
       InpLevelMode == LVL_OFFSET ? "SCALP offset $" + DoubleToString(InpOffset, 2) : "ROUND step $" + DoubleToString(InpLevelStep, 0),
       InpSL, InpTrailMode == TRAIL_OFF ? InpTP : InpSafetyTP, InpBEAt, TrailName(), InpOCO ? "ON" : "off"), clrWhite);
   double bp, sp;
   int bpn = PendInfo(true, bp), spn = PendInfo(false, sp);
   Lbl(2, StringFormat("BUY level %s %s | SELL level %s %s", DoubleToString(gBuyLvl, _Digits), bpn > 0 ? "(armed)" : "(not armed)",
       DoubleToString(gSellLvl, _Digits), spn > 0 ? "(armed)" : "(not armed)"), clrYellow);
   Lbl(14, "Trend " + EnumToString(InpTrendTF) + ": " + gTrendTxt, gTrend > 0 ? clrLime : (gTrend < 0 ? clrTomato : clrOrange));
   Lbl(15, InpUseVolFilter ? StringFormat("Volatility %s: %.2fx normal (need >= %.2fx) -> %s", EnumToString(InpVolTF), gVolRatio, InpVolMin,
       gVolRatio >= InpVolMin ? "ACTIVE" : "WAIT (quiet market)") : "Volatility filter OFF", gVolRatio >= InpVolMin ? clrLime : clrOrange);
   Lbl(16, AIText(), AIColor());
   string pos = "";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      bool b = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      pos += StringFormat("%s %.2f @%s SL %s P/L %.2f  ", b ? "BUY" : "SELL", PositionGetDouble(POSITION_VOLUME),
                          DoubleToString(PositionGetDouble(POSITION_PRICE_OPEN), _Digits),
                          DoubleToString(PositionGetDouble(POSITION_SL), _Digits), PositionGetDouble(POSITION_PROFIT));
     }
   Lbl(3, "Open: " + (pos == "" ? "none" : pos), pos == "" ? clrSilver : clrLime);
   Lbl(4, StringFormat("Trades: Long %d (wins %d) | Short %d (wins %d)", gTrades[0], gWins[0], gTrades[1], gWins[1]), clrAqua);
   Lbl(5, StringFormat("Lot %s | Arming: %s | Daily loss stop %s", InpLotMode == LOTM_RISK ? "RISK " + DoubleToString(InpRiskPct, 2) + "%" : "FIXED",
       gBlockWhy, gDayStop ? "ACTIVE" : DoubleToString(InpDailyLossPct, 1) + "%"), gBlockWhy == "OK" ? clrSilver : clrOrange);
   SessionLot();
   Lbl(6, StringFormat("Sessions: %s | now: %s | GMT offset %+.1fh", gUseSess ? "ON" : "OFF", gSessNames, gGMTOffSec / 3600.0), clrSilver);
   DrawSessButtons(7);
   DashCommonRows(9);
   HL("BUYLVL", bpn > 0 ? bp : 0, InpBuyTPClr, 3, STYLE_SOLID, "Buy stop " + DoubleToString(bp, _Digits));
   HL("SELLLVL", spn > 0 ? sp : 0, InpSellTPClr, 3, STYLE_SOLID, "Sell stop " + DoubleToString(sp, _Digits));
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   PFX     = "SRKXAUSC_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKXAUSC_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   ArrayInitialize(gTrades, 0);
   ArrayInitialize(gWins, 0);
   gPrevPos[0] = PosCount(true);
   gPrevPos[1] = PosCount(false);
   if(InpLevelStep <= 0 || InpSL <= 0) { Print("Level step and SL must be > 0"); return INIT_PARAMETERS_INCORRECT; }
   gAdxH  = iADX(_Symbol, InpTrendTF, MathMax(2, InpADXPeriod));
   gEmaFH = iMA(_Symbol, InpTrendTF, MathMax(2, InpEMAFast), 0, MODE_EMA, PRICE_CLOSE);
   gEmaSH = iMA(_Symbol, InpTrendTF, MathMax(2, InpEMASlow), 0, MODE_EMA, PRICE_CLOSE);
   if(gAdxH == INVALID_HANDLE || gEmaFH == INVALID_HANDLE || gEmaSH == INVALID_HANDLE) { Print("Trend indicator handle failed"); return INIT_FAILED; }
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   gVolH = iATR(_Symbol, InpVolTF, MathMax(2, InpVolATR));
   if(gVolH == INVALID_HANDLE) { Print("Volatility ATR handle failed"); return INIT_FAILED; }
   string su = _Symbol; StringToUpper(su);
   if(StringFind(su, "XAU") < 0 && StringFind(su, "GOLD") < 0) Print("NOTE: this is the XAUUSD port - values are scaled for gold. Use SRK_BTC_BiDirection_Scalper_v2_EA on BTC.");
   AIInit(StringFind(su, "XAU") >= 0 ? "XAUUSD" : (StringFind(su, "BTC") >= 0 ? "BTCUSD" : _Symbol));
   AIPoll(true);
   if(!gTester) EventSetTimer(1);
   Print("SRK XAU Bi-Direction Scalper v2 started | mode ", InpLevelMode == LVL_OFFSET ? "SCALP offset $" + DoubleToString(InpOffset, 2) : "ROUND step $" + DoubleToString(InpLevelStep, 0),
         " | SL $", InpSL, " | trail ", TrailName());
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   Print("SRK Bi-Direction summary | Long ", gTrades[0], " (wins ", gWins[0], ") | Short ", gTrades[1], " (wins ", gWins[1], ")");
   EventKillTimer();
   if(gAdxH != INVALID_HANDLE)  IndicatorRelease(gAdxH);
   if(gEmaFH != INVALID_HANDLE) IndicatorRelease(gEmaFH);
   if(gEmaSH != INVALID_HANDLE) IndicatorRelease(gEmaSH);
   if(gVolH != INVALID_HANDLE) IndicatorRelease(gVolH);
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   AIPoll();
   static datetime lastOff = 0;
   if(TimeCurrent() - lastOff > 3600) { UpdateGMTOffset(); lastOff = TimeCurrent(); }
   if(InpUseNews) UpdateNews(TimeCurrent());
   DrawDashboard();
  }

void OnTick()
  {
   if(!EveryTickOK()) return;
   datetime now = TimeCurrent();
   if(InpUseNews && !gTester && now - gLastNewsLoad > 3600) LoadNewsLive();
   UpdateNews(now);
   UpdateDay();
   TrackStats();
   ManagePositions();
   static datetime lastArm = 0;
   if(now != lastArm)            // re-check levels at most once per second
     {
      lastArm = now;
      UpdateTrend();
      UpdateVol();
      ArmSide(true, now);
      ArmSide(false, now);
     }
   DrawDashboard();
  }
//+------------------------------------------------------------------+

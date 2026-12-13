//+------------------------------------------------------------------+
//|                                    SRK_10Stop_Selector_EA.mq5    |
//|  10 toggleable Buy Stop / Sell Stop entry strategies for XAUUSD  |
//|  M1 / M5, Exness hedging account. SRK ALGOS.                     |
//|  S1 previous candle  S2 inside bar  S3 NR7  S4 midpoint straddle |
//|  S5 rejection wick   S6 swing break S7 ORB  S8 pullback (EMA50)  |
//|  S9 BB/Keltner squeeze  S10 round number                          |
//|  Modes: SINGLE (one setup at a time, one magic) or PARALLEL       |
//|  (each strategy own magic = base + 1..10).                        |
//|  Safety engine: spread filter, stop level + freeze level + buffer |
//|  distance, freeze guard on modify / delete, OCO, bar expiry,      |
//|  trailing, daily $ kill switch, trading hours (rollover block).  |
//|  EXNESS: gold points are $0.01 (100 points = $1) on 2 or 3 digit  |
//|  quotes; hours are SERVER time (Exness = GMT+0, GMT+3 = +3h).    |
//|  v1.00                                                            |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "SRK 10-Stop Selector: 10 buy-stop / sell-stop breakout strategies with on/off switches, single or parallel mode, Exness spread / stop-level / freeze-level engine, SRK standard add-ons and 10 dashboard styles."
#property description "Backtest: Every tick based on real ticks, M1 or M5 chart, hedging account."
enum ENUM_EXECUTION_MODE { SINGLE_ACTIVE_STRATEGY = 0, MULTI_STRATEGY_PARALLEL = 1 };
enum ENUM_THEME { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };

input group "===== Strategy switches ====="
input ENUM_EXECUTION_MODE InpExecMode = SINGLE_ACTIVE_STRATEGY; // SINGLE = one setup at a time (priority S1..S10) | PARALLEL = each strategy runs alone, magic base+N
input bool   InpEnable_S1_PrevCandle    = true;   // S1  Previous candle high / low breakout
input bool   InpEnable_S2_InsideBar     = false;  // S2  Inside bar -> mother candle breakout
input bool   InpEnable_S3_NarrowRange   = false;  // S3  Narrow range NR4 / NR7 breakout
input bool   InpEnable_S4_Midpoint      = false;  // S4  Candle midpoint + offset straddle
input bool   InpEnable_S5_RejectionWick = false;  // S5  Rejection wick (one side)
input bool   InpEnable_S6_SwingBreakout = false;  // S6  Multi-bar swing high / low breakout
input bool   InpEnable_S7_ORB           = false;  // S7  Opening range breakout (once a day)
input bool   InpEnable_S8_PullbackStop  = false;  // S8  Pullback micro-swing continuation (EMA trend)
input bool   InpEnable_S9_Squeeze       = false;  // S9  Bollinger inside Keltner squeeze breakout
input bool   InpEnable_S10_RoundNumber  = false;  // S10 Round number / psychological level

input group "===== Strategy settings ====="
input int    InpNRPeriod          = 7;     // S3: bar 1 range smaller than bars 2..N (4 = NR4, 7 = NR7)
input int    InpMidOffsetPoints   = 150;   // S4: mid +/- offset (points, 150 = $1.50)
input double InpWickRatio         = 2.0;   // S5: wick >= ratio x body, close in the outer 35%
input int    InpSwingLookback     = 15;    // S6: highest high / lowest low of N bars
input int    InpORBStartHour      = 7;     // S7: ORB start hour SERVER (Exness GMT+0; 7 = 10:00 GMT+3)
input int    InpORBStartMin       = 0;     // S7: ORB start minute
input int    InpORBDurationMins   = 30;    // S7: ORB length (minutes)
input int    InpTrendEMAPeriod    = 50;    // S8: trend EMA
input int    InpBBPeriod          = 20;    // S9: Bollinger period
input double InpBBDev             = 2.0;   // S9: Bollinger deviation
input int    InpKCPeriod          = 20;    // S9: Keltner EMA / ATR period
input double InpKCMult            = 1.5;   // S9: Keltner ATR multiplier
input double InpRoundStepDollars  = 10.0;  // S10: round level step ($10 -> 4650.00, 4660.00)
input int    InpRoundMaxDistPts   = 300;   // S10: level must be within N points of price

input group "===== Orders & risk (Exness gold points: 100 = $1) ====="
input double InpFixedLot          = 0.01;  // Fixed lot size
input long   InpBaseMagic         = 202612; // Base magic (parallel: + strategy 1..10)
input int    InpMaxSpreadPoints   = 50;    // Max spread to place / keep pendings (points, 50 = $0.50)
input bool   InpDeleteOnWideSpread= true;  // Delete pendings while the spread is above the max
input int    InpExtraBufferPoints = 20;    // Extra buffer on top of spread / stop level (points)
input bool   InpSkipCrossed       = true;  // Skip a side whose level price already passed (else move it to the min distance)
input int    InpOrderExpiryBars   = 3;     // Cancel unfilled pendings after N closed bars (0 = never)
input bool   InpUseOCO            = true;  // One-cancels-other
input int    InpStopLossPoints    = 300;   // SL (points, 300 = $3; 0 = off)
input int    InpTakeProfitPoints  = 600;   // TP (points, 600 = $6; 0 = off)
input bool   InpUseTrailingStop   = true;  // Trailing stop
input int    InpTrailStartPoints  = 250;   // Trail: starts at +N points, keeps SL N points behind price
input int    InpTrailStepPoints   = 50;    // Trail: move only when SL improves by N points
input int    InpTradeStartHour    = 6;     // New entries from hour (SERVER, Exness GMT+0; 6 = 09:00 GMT+3)
input int    InpTradeEndHour      = 20;    // ... until hour (SERVER; 20 = 23:00 GMT+3, blocks rollover)
input double InpMaxDailyLossUSD   = 20.0;  // Daily kill switch $ (closes all + deletes pendings; 0 = off)
input int    InpSlippage          = 30;    // Max slippage (points)
input string InpComment           = "SRK10S"; // Order comment prefix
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
input ENUM_THEME InpTheme = TH_NEON;       // Dashboard style (10 styles, STYLE button cycles)
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy TP line
input color  InpSellTPClr = clrTomato;     // Sell TP line
input color  InpBEClr     = clrGold;       // Entry / BE line
#define InpTF PERIOD_CURRENT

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
//| 10-Stop engine                                                   |
//+------------------------------------------------------------------+
double   gPt = 0.01;
int      hEMA = INVALID_HANDLE, hBB = INVALID_HANDLE, hKC = INVALID_HANDLE, hATR = INVALID_HANDLE;
double   gSpreadPts = 0, gStopLvl = 0, gFreezeLvl = 0, gDayReal = 0, gDayFloat = 0;
bool     gHalted = false, gHistDirty = true;
datetime gNewBar = 0, gDayKey = 0, gORBDay = 0;
double   gORBHi = 0, gORBLo = 0;
string   gBlockTxt = "-", gSessState = "-";
string   gSName[11] = { "", "PrevCandle", "InsideBar", "NR", "Midpoint", "RejWick", "Swing", "ORB", "Pullback", "Squeeze", "Round" };
int      gSigCnt[11], gFillCnt[11];
string   gSLast[11];

bool ExtraClick(string sparam) { return false; }
void ExpireOrders();
void Trail();

bool SOn(int k)
  {
   switch(k)
     {
      case 1: return InpEnable_S1_PrevCandle;   case 2: return InpEnable_S2_InsideBar;
      case 3: return InpEnable_S3_NarrowRange;  case 4: return InpEnable_S4_Midpoint;
      case 5: return InpEnable_S5_RejectionWick; case 6: return InpEnable_S6_SwingBreakout;
      case 7: return InpEnable_S7_ORB;          case 8: return InpEnable_S8_PullbackStop;
      case 9: return InpEnable_S9_Squeeze;      case 10: return InpEnable_S10_RoundNumber;
     }
   return false;
  }

long MagicOf(int k) { return InpExecMode == MULTI_STRATEGY_PARALLEL ? InpBaseMagic + k : InpBaseMagic; }
bool IsMine(long mg) { return mg >= InpBaseMagic && mg <= InpBaseMagic + 10; }

//--- strategy index from comment "SRK10S_S7" (single mode shares one magic)
int StratOfComment(string c)
  {
   int p = StringFind(c, "_S");
   return p < 0 ? 0 : (int)StringToInteger(StringSubstr(c, p + 2));
  }

void Counts(long mg, int &pos, int &pend)
  {
   pos = 0; pend = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     { ulong t = PositionGetTicket(i); if(t > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == mg) pos++; }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     { ulong t = OrderGetTicket(i); if(t > 0 && OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == mg) pend++; }
  }

//+------------------------------------------------------------------+
//| Spread / stop-level / freeze-level engine                        |
//+------------------------------------------------------------------+
void Market(double &ask, double &bid, double &spread, double &minDist)
  {
   ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   spread = ask - bid;
   double stopLevel   = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   double freezeLevel = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * _Point;
   gStopLvl = stopLevel / gPt; gFreezeLvl = freezeLevel / gPt;
   minDist = MathMax(stopLevel, freezeLevel) + InpExtraBufferPoints * gPt;
  }

double FreezeLvl() { return (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL) * _Point; }

//--- true if the pending order can be modified / deleted now (outside the freeze zone)
bool OutsideFreeze(ulong tk)
  {
   if(!OrderSelect(tk)) return false;
   ENUM_ORDER_TYPE ty = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   double trig = (ty == ORDER_TYPE_BUY_STOP || ty == ORDER_TYPE_BUY_LIMIT) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return MathAbs(OrderGetDouble(ORDER_PRICE_OPEN) - trig) > FreezeLvl();
  }

bool DeleteOrder(ulong tk, string why)
  {
   if(!OutsideFreeze(tk)) return false;                    // inside freeze zone: retry next tick
   bool ok = trade.OrderDelete(tk);
   if(ok) Print("Pending ", tk, " deleted: ", why);
   return ok;
  }

void DeleteAllPending(string why)
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol || !IsMine(OrderGetInteger(ORDER_MAGIC))) continue;
      DeleteOrder(t, why);
     }
  }

void CloseAllMine(string why)
  {
   for(int pass = 0; pass < 3; pass++)
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong t = PositionGetTicket(i);
         if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || !IsMine(PositionGetInteger(POSITION_MAGIC))) continue;
         ClosePos(t);
        }
   DeleteAllPending(why);
   Print("CLOSE ALL: ", why);
  }

//--- place one side with the full validation
bool PlaceStop(int k, bool isBuy, double raw, string &res)
  {
   double ask, bid, spread, minDist;
   Market(ask, bid, spread, minDist);
   if(spread / gPt > InpMaxSpreadPoints) { res = StringFormat("spread %.0f > %d", spread / gPt, InpMaxSpreadPoints); return false; }
   double price;
   if(isBuy)
     {
      price = raw + spread + InpExtraBufferPoints * gPt;            // buy stop triggers on Ask
      if(price < ask + minDist)
        {
         if(InpSkipCrossed && raw + spread < ask) { res = "buy level already passed"; return false; }
         price = ask + minDist;
        }
     }
   else
     {
      price = raw - InpExtraBufferPoints * gPt;                     // sell stop triggers on Bid
      if(price > bid - minDist)
        {
         if(InpSkipCrossed && raw > bid) { res = "sell level already passed"; return false; }
         price = bid - minDist;
        }
     }
   price = NormalizeDouble(price, _Digits);
   double sl = 0, tp = 0;
   if(InpStopLossPoints > 0)   sl = isBuy ? price - InpStopLossPoints * gPt : price + InpStopLossPoints * gPt;
   if(InpTakeProfitPoints > 0) tp = isBuy ? price + InpTakeProfitPoints * gPt : price - InpTakeProfitPoints * gPt;
   double lot = InpFixedLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) lot = gSessLot; }
   lot = NormLotRaw(lot, 100);
   trade.SetExpertMagicNumber(MagicOf(k));
   bool ok = SendPending(isBuy, lot, price, sl, tp, InpComment + "_S" + IntegerToString(k));
   res = ok ? StringFormat("%s STOP %.2f @ %s", isBuy ? "BUY" : "SELL", lot, DoubleToString(price, _Digits)) : "order rejected";
   return ok;
  }

//+------------------------------------------------------------------+
//| The 10 strategies: fill raw prices (0 = no order that side)      |
//+------------------------------------------------------------------+
double Buf(int h, int b, int s) { double v[]; ArraySetAsSeries(v, true); return CopyBuffer(h, b, s, 1, v) == 1 ? v[0] : 0; }

bool Signal(int k, double &rb, double &rs, string &txt)
  {
   rb = 0; rs = 0;
   double H1 = H(1), L1 = L(1), O1 = O(1), C1 = C(1), H2 = H(2), L2 = L(2);
   if(H1 <= 0 || H2 <= 0) return false;
   switch(k)
     {
      case 1: rb = H1; rs = L1; txt = "prev candle H/L"; return true;
      case 2:
         if(H1 < H2 && L1 > L2) { rb = H2; rs = L2; txt = "inside bar, mother H/L"; return true; }
         return false;
      case 3:
        {
         int n = MathMax(2, InpNRPeriod); double r1 = H1 - L1;
         for(int i = 2; i <= n; i++) if(H(i) - L(i) <= r1 || H(i) <= 0) return false;
         rb = H1; rs = L1; txt = StringFormat("NR%d bar", n); return true;
        }
      case 4:
        {
         double mid = (H1 + L1) / 2.0;
         rb = mid + InpMidOffsetPoints * gPt; rs = mid - InpMidOffsetPoints * gPt; txt = "midpoint straddle"; return true;
        }
      case 5:
        {
         double rng = H1 - L1, body = MathMax(MathAbs(C1 - O1), gPt), up = H1 - MathMax(O1, C1), dn = MathMin(O1, C1) - L1;
         if(rng <= 0) return false;
         if(up >= InpWickRatio * body && (C1 - L1) <= 0.35 * rng) { rs = L1; txt = "bearish rejection wick"; return true; }
         if(dn >= InpWickRatio * body && (H1 - C1) <= 0.35 * rng) { rb = H1; txt = "bullish rejection wick"; return true; }
         return false;
        }
      case 6:
        {
         int n = MathMax(2, InpSwingLookback);
         int hi = iHighest(_Symbol, _Period, MODE_HIGH, n, 1), lo = iLowest(_Symbol, _Period, MODE_LOW, n, 1);
         if(hi < 0 || lo < 0) return false;
         rb = H(hi); rs = L(lo); txt = StringFormat("%d-bar swing", n); return true;
        }
      case 7:
        {
         MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = InpORBStartHour; d.min = InpORBStartMin; d.sec = 0;
         datetime st = StructToTime(d), en = st + InpORBDurationMins * 60;
         datetime day = (datetime)((long)st - (long)st % 86400);
         if(TimeCurrent() < en || gORBDay == day || TimeCurrent() > en + 3600) return false;
         MqlRates r[]; int n = CopyRates(_Symbol, PERIOD_M1, st, en - 1, r);
         if(n <= 0) return false;
         double hh = r[0].high, ll = r[0].low;
         for(int i = 1; i < n; i++) { hh = MathMax(hh, r[i].high); ll = MathMin(ll, r[i].low); }
         gORBDay = day; gORBHi = hh; gORBLo = ll;
         rb = hh; rs = ll; txt = StringFormat("ORB %02d:%02d +%dm", InpORBStartHour, InpORBStartMin, InpORBDurationMins); return true;
        }
      case 8:
        {
         double e = Buf(hEMA, 0, 1);
         if(e <= 0) return false;
         if(C1 > e && H1 < H2 && H2 < H(3)) { rb = H1; txt = "uptrend pullback (2 lower highs)"; return true; }
         if(C1 < e && L1 > L2 && L2 > L(3)) { rs = L1; txt = "downtrend pullback (2 higher lows)"; return true; }
         return false;
        }
      case 9:
        {
         double bu = Buf(hBB, 1, 1), bl = Buf(hBB, 2, 1), km = Buf(hKC, 0, 1), at = Buf(hATR, 0, 1);
         if(bu <= 0 || bl <= 0 || km <= 0 || at <= 0) return false;
         double ku = km + InpKCMult * at, kl = km - InpKCMult * at;
         if(bu < ku && bl > kl) { rb = bu; rs = bl; txt = "BB inside Keltner squeeze"; return true; }
         return false;
        }
      case 10:
        {
         double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), st = MathMax(0.01, InpRoundStepDollars);
         double lvl = MathRound(bid / st) * st;
         if(MathAbs(bid - lvl) > InpRoundMaxDistPts * gPt) return false;
         rb = lvl + InpExtraBufferPoints * gPt; rs = lvl - InpExtraBufferPoints * gPt;
         txt = "round level " + DoubleToString(lvl, 2); return true;
        }
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Gates                                                            |
//+------------------------------------------------------------------+
bool HoursOK()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   if(InpTradeStartHour == InpTradeEndHour) return true;
   if(InpTradeStartHour < InpTradeEndHour) return d.hour >= InpTradeStartHour && d.hour < InpTradeEndHour;
   return d.hour >= InpTradeStartHour || d.hour < InpTradeEndHour;
  }

bool EntryGate(string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   if(gHalted) { why = "daily kill switch"; return false; }
   if(!HoursOK()) { why = "outside trading hours (rollover block)"; return false; }
   if(gSpreadPts > InpMaxSpreadPoints) { why = StringFormat("spread %.0f > %d", gSpreadPts, InpMaxSpreadPoints); return false; }
   if(InpUseNews && gNewsBlock) { why = "news window"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   why = "OK"; return true;
  }

//+------------------------------------------------------------------+
//| New closed bar: evaluate strategies                               |
//+------------------------------------------------------------------+
void OnNewBar()
  {
   ExpireOrders();
   string why;
   if(!EntryGate(why)) { gBlockTxt = why; return; }
   bool single = InpExecMode == SINGLE_ACTIVE_STRATEGY;
   if(single) { int p, q; Counts(InpBaseMagic, p, q); if(p + q > 0) { gBlockTxt = "single mode: setup busy"; return; } }
   gBlockTxt = "OK";
   for(int k = 1; k <= 10; k++)
     {
      if(!SOn(k)) continue;
      if(!single) { int p, q; Counts(MagicOf(k), p, q); if(p + q > 0) continue; }
      double rb, rs; string txt = "";
      if(!Signal(k, rb, rs, txt)) continue;
      gSigCnt[k]++;
      bool buyOK  = rb > 0 && SeedTimeOK(true, TimeCurrent());
      bool sellOK = rs > 0 && SeedTimeOK(false, TimeCurrent());
      string r1 = "-", r2 = "-"; bool any = false;
      if(buyOK  && PlaceStop(k, true, rb, r1))  any = true;
      if(sellOK && PlaceStop(k, false, rs, r2)) any = true;
      gSLast[k] = StringFormat("%s %s | %s | %s", TimeToString(TimeCurrent(), TIME_MINUTES), txt, r1, r2);
      if(any) { gLastSignal = StringFormat("S%d %s: %s %s", k, gSName[k], r1, r2); Print(gLastSignal); if(single) break; }
     }
  }

//--- cancel pendings after N closed bars
void ExpireOrders()
  {
   if(InpOrderExpiryBars <= 0) return;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol || !IsMine(OrderGetInteger(ORDER_MAGIC))) continue;
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      int bars = Bars(_Symbol, _Period, setup, TimeCurrent()) - 1;
      if(bars >= InpOrderExpiryBars) DeleteOrder(t, StringFormat("expired after %d bars", bars));
     }
  }

//--- OCO: a group with an open position deletes its pendings of the same strategy
void OCO()
  {
   if(!InpUseOCO) return;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
      long mg = OrderGetInteger(ORDER_MAGIC);
      if(!IsMine(mg)) continue;
      int ks = StratOfComment(OrderGetString(ORDER_COMMENT));
      datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      bool filled = false;
      for(int j = PositionsTotal() - 1; j >= 0; j--)
        {
         ulong p = PositionGetTicket(j);
         if(p == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != mg) continue;
         if(StratOfComment(PositionGetString(POSITION_COMMENT)) == ks && (datetime)PositionGetInteger(POSITION_TIME) >= setup) { filled = true; break; }
        }
      if(filled) DeleteOrder(t, "OCO - other side triggered");
     }
  }

//--- trailing stop with stop-level + freeze-level guard
void Trail()
  {
   if(!InpUseTrailingStop || InpTrailStartPoints <= 0) return;
   double minD = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || !IsMine(PositionGetInteger(POSITION_MAGIC))) continue;
      bool buy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double px = buy ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double prof = buy ? px - op : op - px;
      if(prof < InpTrailStartPoints * gPt) continue;
      double nsl = NormalizeDouble(buy ? px - InpTrailStartPoints * gPt : px + InpTrailStartPoints * gPt, _Digits);
      bool better = buy ? (sl == 0 || nsl >= sl + InpTrailStepPoints * gPt) : (sl == 0 || nsl <= sl - InpTrailStepPoints * gPt);
      if(!better || MathAbs(px - nsl) <= minD) continue;
      if(sl > 0 && MathAbs(px - sl) <= FreezeLvl()) continue;     // old SL inside freeze zone: next tick
      trade.SetExpertMagicNumber(PositionGetInteger(POSITION_MAGIC));
      trade.PositionModify(t, nsl, tp);
     }
  }

//+------------------------------------------------------------------+
//| Daily kill switch                                                |
//+------------------------------------------------------------------+
double DayRealized()
  {
   double real = 0;
   if(HistorySelect(gDayKey, TimeCurrent() + 60))
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
        {
         ulong t = HistoryDealGetTicket(i);
         if(t == 0 || !IsMine(HistoryDealGetInteger(t, DEAL_MAGIC)) || HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;
         int k = StratOfComment(HistoryDealGetString(t, DEAL_COMMENT));
         if(HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN && k >= 1 && k <= 10) gFillCnt[k]++;
         real += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP) + HistoryDealGetDouble(t, DEAL_COMMISSION);
        }
   return real;
  }

void DailyGuard()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayKey) { gDayKey = day; gHalted = false; gHistDirty = true; for(int k = 0; k <= 10; k++) { gSigCnt[k] = 0; } }
   if(gHistDirty) { gHistDirty = false; for(int k = 0; k <= 10; k++) gFillCnt[k] = 0; gDayReal = DayRealized(); }
   gDayFloat = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && IsMine(PositionGetInteger(POSITION_MAGIC)))
         gDayFloat += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   if(!gHalted && InpMaxDailyLossUSD > 0 && gDayReal + gDayFloat <= -InpMaxDailyLossUSD)
     {
      gHalted = true;
      CloseAllMine(StringFormat("DAILY KILL SWITCH %.2f <= -%.2f", gDayReal + gDayFloat, InpMaxDailyLossUSD));
     }
   if(gHalted) DeleteAllPending("kill switch active");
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
   int nOn = 0; for(int k = 1; k <= 10; k++) if(SOn(k)) nOn++;
   int rows = 14 + nOn, w = 820;
   TRect("BG", InpDashX, InpDashY, w, rows * RowH() + 16, TH.bg, TH.border);
   TRect("HEAD", InpDashX + 1, InpDashY + 1, w - 2, RowH() + 6, TH.head, TH.head);
   string sp = TH.sep;
   TLbl(0, U("SRK 10-Stop Selector") + sp + _Symbol + " " + EnumToString((ENUM_TIMEFRAMES)_Period) + sp + "magic " + IntegerToString(InpBaseMagic) + (InpExecMode == MULTI_STRATEGY_PARALLEL ? "+1..10" : "") + sp + TH.name, TH.title);
   TLbl(1, StringFormat("%s%s%s%d strategies ON%slot %.2f%sSL %d / TP %d pts%strail %s%sOCO %s%sexpiry %d bars", U("Mode: "), InpExecMode == SINGLE_ACTIVE_STRATEGY ? "SINGLE (one setup)" : "PARALLEL", sp, nOn, sp, InpFixedLot, sp,
        InpStopLossPoints, InpTakeProfitPoints, sp, InpUseTrailingStop ? StringFormat("%d/%d", InpTrailStartPoints, InpTrailStepPoints) : "off", sp, InpUseOCO ? "on" : "off", sp, InpOrderExpiryBars), TH.text);
   int r = 2;
   for(int k = 1; k <= 10; k++)
     {
      if(!SOn(k)) continue;
      int p, q; Counts(MagicOf(k), p, q);
      if(InpExecMode == SINGLE_ACTIVE_STRATEGY) { p = 0; q = 0;
         for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpBaseMagic && StratOfComment(PositionGetString(POSITION_COMMENT)) == k) p++; }
         for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && OrderGetString(ORDER_SYMBOL) == _Symbol && OrderGetInteger(ORDER_MAGIC) == InpBaseMagic && StratOfComment(OrderGetString(ORDER_COMMENT)) == k) q++; } }
      TLbl(r++, StringFormat("S%-2d %-10s pos %d pend %d | signals %d fills %d | %.70s", k, gSName[k], p, q, gSigCnt[k], gFillCnt[k], gSLast[k]), p > 0 ? TH.good : (q > 0 ? TH.accent : TH.dim));
     }
   TLbl(r++, StringFormat("%s%.0f pts (max %d)%sstop level %.0f%sfreeze level %.0f%sbuffer %d", U("Broker: spread "), gSpreadPts, InpMaxSpreadPoints, sp, gStopLvl, sp, gFreezeLvl, sp, InpExtraBufferPoints), gSpreadPts > InpMaxSpreadPoints ? TH.warn : TH.text);
   double dp = gDayReal + gDayFloat;
   TLbl(r++, StringFormat("%srealized %.2f%sfloating %.2f%stotal %.2f%skill switch -%.2f%s", U("Day P/L: "), gDayReal, sp, gDayFloat, sp, dp, sp, InpMaxDailyLossUSD, gHalted ? " | HALTED" : ""), gHalted ? TH.bad : (dp >= 0 ? TH.good : TH.warn));
   TLbl(r++, StringFormat("%s%s%shours %02d-%02d server (GMT+3: %02d-%02d)%slast block: %s", U("Session: "), HoursOK() ? "ACTIVE" : "ROLLOVER / CLOSED BLOCK", sp, InpTradeStartHour, InpTradeEndHour,
        (InpTradeStartHour + 3) % 24, (InpTradeEndHour + 3) % 24, sp, gBlockTxt), HoursOK() ? TH.good : TH.warn);
   string nw = "news: off";
   if(InpUseNews) nw = gNewsBlock ? "NEWS BLOCK " + gNextNewsTitle : (gNextNewsT > 0 ? "next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent())) : "no news loaded (" + IntegerToString(ArraySize(gNT)) + ")");
   TLbl(r++, U("News: ") + nw, gNewsBlock ? TH.warn : TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(r++, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%sORB %s", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, gORBHi > 0 ? DoubleToString(gORBHi, 2) + " / " + DoubleToString(gORBLo, 2) : "-"), (fri || hol) ? TH.warn : TH.dim);
   TLbl(r++, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(r); ThemeButton(r); r += 2;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(r++, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 5 ? TH.warn : TH.text);
   TLbl(r++, StringFormat("%s%s%sGMT %s%slast: %.80s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, TimeToString(GMTNow(), TIME_MINUTES), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   double btp = 0, stp = 0, bop = 0, sop = 0, bsl = 0, ssl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || !IsMine(PositionGetInteger(POSITION_MAGIC))) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) { btp = PositionGetDouble(POSITION_TP); bop = PositionGetDouble(POSITION_PRICE_OPEN); bsl = PositionGetDouble(POSITION_SL); }
      else { stp = PositionGetDouble(POSITION_TP); sop = PositionGetDouble(POSITION_PRICE_OPEN); ssl = PositionGetDouble(POSITION_SL); }
     }
   HL("BTP", btp, InpBuyTPClr, 4, STYLE_SOLID, "Buy TP");   HL("STP", stp, InpSellTPClr, 4, STYLE_SOLID, "Sell TP");
   HL("BBE", bop, InpBEClr, 3, STYLE_SOLID, "Buy entry");   HL("SBE", sop, InpBEClr, 3, STYLE_SOLID, "Sell entry");
   HL("BSL", bsl, clrRed, 2, STYLE_SOLID, "Buy SL");        HL("SSL", ssl, clrRed, 2, STYLE_SOLID, "Sell SL");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   if(!gold) Print("NOTE: built for XAUUSD - points use $0.01 for gold, symbol point otherwise.");
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      Print("WARNING: netting account - parallel strategies and OCO work best on a HEDGING account.");
   gPt     = gold ? 0.01 : _Point;                 // Exness gold: 100 points = $1 on 2- or 3-digit quotes
   gMagic  = InpBaseMagic;
   PFX     = "SRK10S_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRK10S_" + _Symbol + "_" + IntegerToString(InpBaseMagic) + "_";
   trade.SetExpertMagicNumber(InpBaseMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hEMA = iMA(_Symbol, _Period, MathMax(2, InpTrendEMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   hBB  = iBands(_Symbol, _Period, MathMax(2, InpBBPeriod), 0, InpBBDev, PRICE_CLOSE);
   hKC  = iMA(_Symbol, _Period, MathMax(2, InpKCPeriod), 0, MODE_EMA, PRICE_CLOSE);
   hATR = iATR(_Symbol, _Period, MathMax(2, InpKCPeriod));
   if(hEMA == INVALID_HANDLE || hBB == INVALID_HANDLE || hKC == INVALID_HANDLE || hATR == INVALID_HANDLE) { Print("indicator handles failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   if(_Period != PERIOD_M1 && _Period != PERIOD_M5) Print("TIP: built for M1 / M5 charts.");
   gDayKey = 0;
   EventSetTimer(1);
   Print(StringFormat("SRK 10-STOP SELECTOR started | %s | spread max %d | SL %d TP %d pts | hours %02d-%02d server", InpExecMode == SINGLE_ACTIVE_STRATEGY ? "SINGLE" : "PARALLEL",
                      InpMaxSpreadPoints, InpStopLossPoints, InpTakeProfitPoints, InpTradeStartHour, InpTradeEndHour));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hEMA != INVALID_HANDLE) IndicatorRelease(hEMA);
   if(hBB  != INVALID_HANDLE) IndicatorRelease(hBB);
   if(hKC  != INVALID_HANDLE) IndicatorRelease(hKC);
   if(hATR != INVALID_HANDLE) IndicatorRelease(hATR);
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
   double ask, bid, spread, minDist;
   Market(ask, bid, spread, minDist);
   gSpreadPts = spread / gPt;
   DailyGuard();
   OCO();
   if(InpDeleteOnWideSpread && gSpreadPts > InpMaxSpreadPoints) DeleteAllPending(StringFormat("spread %.0f > %d", gSpreadPts, InpMaxSpreadPoints));
   datetime bt = iTime(_Symbol, _Period, 0);
   if(bt != gNewBar && bt > 0) { gNewBar = bt; OnNewBar(); }
   Trail();
   DrawLines();
   DrawDashboard();
  }

//+------------------------------------------------------------------+
//|                              SRK_Gold_Indicator_Brain_EA.mq5     |
//|  NEW XAUUSD AI-agent bot: INDICATOR BRAIN, 2 engines.            |
//|  5 voting agents on every closed candle (+1 buy / -1 sell):      |
//|   1 Trend     EMA20 > EMA50 > EMA200 (mirror)                    |
//|   2 SuperTrend (10, 3) direction                                 |
//|   3 MACD (12,26,9) histogram side + slope (0.5 if only side)     |
//|   4 Momentum  RSI14 > 55 / < 45                                  |
//|   5 Higher TF close vs EMA50 + EMA50 slope (5 HTF candles)       |
//|  2 gate agents: ADX (Wilder 14) strength, ATR vs 240-bar median. |
//|  Entry when the score CROSSES the threshold (fresh consensus).   |
//|  ENGINE A INTRADAY H1 (HTF H4): score >= 4/5, ATR >= 1.0x,       |
//|   SL 1.5 ATR, trailing 3 ATR from best after +1R, exit 48 H1.    |
//|   Test gold Oct25-Dec26: 87 trades, +0.56R, PF 2.03, both halves |
//|   +, +0.48R without top 2% trades.                               |
//|  ENGINE B SCALP M1 (HTF M15): score 5/5, ADX >= 25, ATR >= 1.5x, |
//|   SL 1.5 ATR, TP 2R, exit 120 M1. Test 13 gold M1 weeks 2026:    |
//|   223 trades, +0.32R, PF 1.58, 9/13 weeks +, holds at $0.50      |
//|   spread (small sample - confirm with real ticks).               |
//|  Shared account guard with SRK_Gold_Structure_Brain_EA.          |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "SRK Gold Indicator Brain: 5 voting indicator agents + strength/volatility gates. Engine A H1 intraday (trailing), Engine B M1 scalp (2R)."
#property description "Backtest: Modelling = Every tick based on real ticks (chart M1)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
input group "===== ENGINE A: INTRADAY (tested defaults) ====="
input bool   InpA_On        = true;      // Engine A on
input ENUM_TIMEFRAMES InpA_TF  = PERIOD_H1; // Engine A timeframe
input ENUM_TIMEFRAMES InpA_HTF = PERIOD_H4; // Engine A higher timeframe (agent 5)
input int    InpA_Thr       = 4;         // Votes needed (of 5)
input double InpA_ADXMin    = 0;         // ADX gate (0 = off, tested best off)
input double InpA_VolMult   = 1.0;       // ATR >= this x 240-candle median
input double InpA_SLATR     = 1.5;       // Stop loss (x ATR)
input double InpA_TPR       = 0;         // Fixed TP in R (0 = trailing exit)
input double InpA_TrailATR  = 3.0;       // Trailing distance from best price (x ATR)
input double InpA_TrailStartR = 1.0;     // Start trailing after +R
input int    InpA_MaxHold   = 48;        // Time exit after N candles
input double InpA_RiskPct   = 0.5;       // Risk % per trade
input long   InpA_Magic     = 2026122000; // Engine A magic

input group "===== ENGINE B: SCALP (tested defaults) ====="
input bool   InpB_On        = true;      // Engine B on
input ENUM_TIMEFRAMES InpB_TF  = PERIOD_M1;  // Engine B timeframe
input ENUM_TIMEFRAMES InpB_HTF = PERIOD_M15; // Engine B higher timeframe (agent 5)
input int    InpB_Thr       = 5;         // Votes needed (of 5)
input double InpB_ADXMin    = 25;        // ADX gate
input double InpB_VolMult   = 1.5;       // ATR >= this x 240-candle median
input double InpB_SLATR     = 1.5;       // Stop loss (x ATR)
input double InpB_TPR       = 2.0;       // Fixed TP in R (0 = trailing exit)
input double InpB_TrailATR  = 2.0;       // Trailing distance (only if TP = 0)
input double InpB_TrailStartR = 1.0;     // Start trailing after +R (only if TP = 0)
input int    InpB_MaxHold   = 120;       // Time exit after N candles
input double InpB_RiskPct   = 0.5;       // Risk % per trade
input long   InpB_Magic     = 2026122005; // Engine B magic
input string InpComment     = "SRKIB";   // Order comment

input group "===== Account Guard (shared by both brain EAs) ====="
input double InpMaxLot          = 10.0;  // Max lot per trade
input double InpMaxSpreadR      = 0.25;  // Skip entry if spread > this x stop distance
input double InpDailyLossPct    = 3.0;   // Account daily loss stop % (shared, 0 = off)
input double InpMaxDDPct        = 15.0;  // Account drawdown lock % from peak (shared, 0 = off)
input bool   InpResetDDLock     = false; // Set true once to reset the drawdown lock
input bool   InpBlockOpposite   = true;  // No new trade opposite to another brain's open trade (same symbol)
input int    InpMaxBrainTrades  = 2;     // Max open trades + pending orders of ALL brain EAs on this symbol
input string InpBrainMagics     = "2026122000,2026122005,2026122010"; // Magic numbers of all brain engines

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter (off = trade all day)
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs (Exness 0, VT Markets 2/3)
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap (fixed lots)
input bool          InpTradeOutside    = false;       // Allow entries outside all sessions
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

input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy entry time window
input string InpBuySeedStart    = "00:00"; // Buy start (HH:MM)
input string InpBuySeedEnd      = "23:59"; // Buy end (HH:MM)
input bool   InpUseSellSeedTime = false;   // Use sell entry time window
input string InpSellSeedStart   = "00:00"; // Sell start (HH:MM)
input string InpSellSeedEnd     = "23:59"; // Sell end (HH:MM)
input bool   InpFridayStop      = true;    // Friday: no new entries after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = true;    // No new entries on CME holidays (2026-2036)
input bool   InpUseNews         = true;    // News filter: no new entries around high-impact news
input bool   InpNewsGlobal      = false;   // Global (all currencies)
input string InpNewsCurrencies  = "USD";   // Currencies (comma list)
input int    InpNewsBeforeMin   = 30;      // Minutes before news
input int    InpNewsAfterMin    = 30;      // Minutes after news
input string InpNewsCSV         = "SRK_News_History.csv"; // Backtest file (Common\Files, from SRK_NewsExport)

input group "===== General ====="
input int    InpSlippage  = 50;          // Max slippage (points)
input bool   InpRequireRealTicks = true; // Backtest: stop if 1m OHLC / Open prices (use real ticks)
input ENUM_TIMEFRAMES InpTF = PERIOD_CURRENT; // Chart timeframe (display only)

input group "===== Dashboard & Lines ====="
input bool  InpShowDash  = true;        // Show dashboard
input int   InpDashX     = 10;          // Dashboard X
input int   InpDashY     = 25;          // Dashboard Y
input color InpDashBg    = C'18,22,30'; // Dashboard background
input color InpBuyTPClr  = clrLime;     // Buy TP line
input color InpSellTPClr = clrTomato;   // Sell TP line
input color InpBEClr     = clrGold;     // Entry / BE line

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

//+------------------------------------------------------------------+
//| Shared account guard (both brain EAs use the same account GVs)   |
//+------------------------------------------------------------------+
long     gBrainMagic[];
bool     gDayStop = false, gDDLock = false;
string   gGuardWhy = "OK";

void GuardInit()
  {
   string p[]; int n = StringSplit(InpBrainMagics, ',', p);
   ArrayResize(gBrainMagic, 0);
   for(int i = 0; i < n; i++) { StringTrimLeft(p[i]); StringTrimRight(p[i]); long m = StringToInteger(p[i]); if(m > 0) { int k = ArraySize(gBrainMagic); ArrayResize(gBrainMagic, k + 1); gBrainMagic[k] = m; } }
   if(InpResetDDLock) { GlobalVariableSet("SRKBRAIN_DDLOCK", 0); GlobalVariableSet("SRKBRAIN_PEAK", AccountInfoDouble(ACCOUNT_EQUITY)); Print("Brain drawdown lock reset"); }
  }

bool IsBrainMagic(long m) { for(int i = 0; i < ArraySize(gBrainMagic); i++) if(gBrainMagic[i] == m) return true; return false; }

void GuardUpdate()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   string dk = "SRKBRAIN_DAY_" + IntegerToString(d.year * 10000 + d.mon * 100 + d.day);
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(!GlobalVariableCheck(dk)) GlobalVariableSet(dk, AccountInfoDouble(ACCOUNT_BALANCE));
   double dayBal = GlobalVariableGet(dk);
   gDayStop = InpDailyLossPct > 0 && dayBal > 0 && eq <= dayBal * (1 - InpDailyLossPct / 100.0);
   double peak = GlobalVariableCheck("SRKBRAIN_PEAK") ? GlobalVariableGet("SRKBRAIN_PEAK") : eq;
   if(eq > peak) { peak = eq; GlobalVariableSet("SRKBRAIN_PEAK", peak); }
   if(InpMaxDDPct > 0 && peak > 0 && eq <= peak * (1 - InpMaxDDPct / 100.0) && GlobalVariableCheck("SRKBRAIN_DDLOCK") && GlobalVariableGet("SRKBRAIN_DDLOCK") < 0.5)
     { GlobalVariableSet("SRKBRAIN_DDLOCK", 1); Print("BRAIN DRAWDOWN LOCK - all brain EAs stop new trades (reset with InpResetDDLock)"); }
   if(!GlobalVariableCheck("SRKBRAIN_DDLOCK")) GlobalVariableSet("SRKBRAIN_DDLOCK", 0);
   gDDLock = GlobalVariableGet("SRKBRAIN_DDLOCK") > 0.5;
  }

// may a new trade in direction dir (+1/-1) be opened by any brain engine?
bool GuardOK(int dir, string &why)
  {
   if(gDDLock)  { why = "DRAWDOWN LOCK"; return false; }
   if(gDayStop) { why = "Daily loss stop"; return false; }
   int n = 0; bool opp = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || !IsBrainMagic(PositionGetInteger(POSITION_MAGIC))) continue;
      n++;
      int pd = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(pd == -dir) opp = true;
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol || !IsBrainMagic(OrderGetInteger(ORDER_MAGIC))) continue;
      n++;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      int od = (ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_BUY_STOP) ? 1 : -1;
      if(od == -dir) opp = true;
     }
   if(InpMaxBrainTrades > 0 && n >= InpMaxBrainTrades) { why = StringFormat("Max brain trades (%d)", n); return false; }
   if(InpBlockOpposite && opp) { why = "Opposite brain trade open"; return false; }
   if(!SeedAllowedCommon(TimeCurrent(), why)) return false;
   if(!SessionOK()) { why = "Outside sessions"; return false; }
   if(!SeedTimeOK(dir > 0, TimeCurrent())) { why = "Outside time window"; return false; }
   why = "OK";
   return true;
  }

double RiskLot(double riskPct, double slDist)
  {
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0 || ts <= 0 || slDist <= 0) return 0;
   double lot = AccountInfoDouble(ACCOUNT_BALANCE) * riskPct / 100.0 / (slDist / ts * tv);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(lot < mn) { Print("Risk lot ", DoubleToString(lot, 3), " < min lot: using min lot (risk above ", riskPct, "%)"); lot = mn; }
   return NormLotRaw(lot, InpMaxLot);
  }

ulong PosByMagic(long magic, int &dir)
  {
   dir = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != magic) continue;
      dir = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      return t;
     }
   return 0;
  }

bool CloseByTicket(ulong tk, long magic)
  {
   trade.SetExpertMagicNumber(magic);
   bool r = ClosePos(tk);
   trade.SetExpertMagicNumber(gMagic);
   return r;
  }

bool SendMarketMagic(long magic, bool isBuy, double lot, double sl, double tp, string cmt)
  {
   trade.SetExpertMagicNumber(magic);
   bool r = SendMarket(isBuy, lot, sl, tp, cmt);
   trade.SetExpertMagicNumber(gMagic);
   return r;
  }

void TightenSL(ulong tk, long magic, double ns, string why)
  {
   if(!PositionSelectByTicket(tk)) return;
   bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double cs = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   ns = NormalizeDouble(ns, _Digits);
   if(isBuy ? ns <= cs + _Point * 0.5 : (cs > 0 && ns >= cs - _Point * 0.5)) return;
   if(isBuy ? ns > bid - lvl : ns < ask + lvl) { if(CloseByTicket(tk, magic)) Print(why, ": closed (level already passed)"); return; }
   trade.SetExpertMagicNumber(magic);
   if(trade.PositionModify(tk, ns, tp)) Print(why, ": SL -> ", DoubleToString(ns, _Digits));
   trade.SetExpertMagicNumber(gMagic);
  }

void StatsFor(long magic, int &n, int &w, double &net)
  {
   n = 0; w = 0; net = 0;
   if(!HistorySelect(TimeCurrent() - 120 * 86400, TimeCurrent() + 60)) return;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != magic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      n++; net += p; if(p > 0) w++;
     }
  }

double ArrEMA(const double &c[], int n, int p, double &out[])
  {
   ArrayResize(out, n); double k = 2.0 / (p + 1); out[0] = c[0];
   for(int i = 1; i < n; i++) out[i] = c[i] * k + out[i - 1] * (1 - k);
   return out[n - 1];
  }

double MedianATR(int h, int shift, int len)
  {
   double b[]; int got = CopyBuffer(h, 0, shift, len, b);
   if(got < 60) return EMPTY_VALUE;
   ArraySort(b);
   return (got % 2 == 1) ? b[got / 2] : 0.5 * (b[got / 2 - 1] + b[got / 2]);
  }

double Buf1(int h, int b, int s) { double v[]; if(h == INVALID_HANDLE || CopyBuffer(h, b, s, 1, v) != 1) return EMPTY_VALUE; return v[0]; }

string SessText()
  {
   if(!gUseSess) return "Sessions: OFF (all day)  - click SESSIONS to turn on";
   SessionLot();
   return StringFormat("Sessions: ON | now: %s | GMT offset %+.1fh", gSessNames, gGMTOffSec / 3600.0);
  }
//+------------------------------------------------------------------+
//| INDICATOR BRAIN engines                                          |
//+------------------------------------------------------------------+
struct Engine
  {
   string name; bool on; ENUM_TIMEFRAMES tf, htf; int thr; double adxMin, volMult, slATR, tpR, trailATR, trailStart; int hold; double risk; long magic;
   int hADX, hATR; datetime lastBar;
   int v[5]; double score, prevScore, adx, atr, atrMed; bool gAdx, gVol; string state, last; int trades, wins; double net;
  };
Engine E[2];
string AgentName[5] = {"Trend", "SuperTrend", "MACD", "RSI", "HigherTF"};

void SetupEngines()
  {
   E[0].name = "A INTRADAY"; E[0].on = InpA_On; E[0].tf = InpA_TF; E[0].htf = InpA_HTF; E[0].thr = InpA_Thr; E[0].adxMin = InpA_ADXMin; E[0].volMult = InpA_VolMult;
   E[0].slATR = InpA_SLATR; E[0].tpR = InpA_TPR; E[0].trailATR = InpA_TrailATR; E[0].trailStart = InpA_TrailStartR; E[0].hold = InpA_MaxHold; E[0].risk = InpA_RiskPct; E[0].magic = InpA_Magic;
   E[1].name = "B SCALP"; E[1].on = InpB_On; E[1].tf = InpB_TF; E[1].htf = InpB_HTF; E[1].thr = InpB_Thr; E[1].adxMin = InpB_ADXMin; E[1].volMult = InpB_VolMult;
   E[1].slATR = InpB_SLATR; E[1].tpR = InpB_TPR; E[1].trailATR = InpB_TrailATR; E[1].trailStart = InpB_TrailStartR; E[1].hold = InpB_MaxHold; E[1].risk = InpB_RiskPct; E[1].magic = InpB_Magic;
   for(int e = 0; e < 2; e++) { E[e].hADX = INVALID_HANDLE; E[e].hATR = INVALID_HANDLE; E[e].lastBar = 0; E[e].state = E[e].on ? "waiting for first closed candle" : "engine OFF"; E[e].last = "-"; E[e].score = 0; E[e].prevScore = 0; ArrayInitialize(E[e].v, 0); }
  }

bool EnginesInit()
  {
   for(int e = 0; e < 2; e++)
     {
      if(!E[e].on) continue;
      E[e].hADX = iADXWilder(_Symbol, E[e].tf, 14);
      E[e].hATR = iATR(_Symbol, E[e].tf, 14);
      if(E[e].hADX == INVALID_HANDLE || E[e].hATR == INVALID_HANDLE) return false;
     }
   return true;
  }

void EnginesRelease() { for(int e = 0; e < 2; e++) { if(E[e].hADX != INVALID_HANDLE) IndicatorRelease(E[e].hADX); if(E[e].hATR != INVALID_HANDLE) IndicatorRelease(E[e].hATR); } }

// agent 5: higher timeframe trend known at time t (last HTF candle closed before t)
int HTFVote(ENUM_TIMEFRAMES htf, datetime t)
  {
   int s = iBarShift(_Symbol, htf, t, false);
   if(s < 0) return 0;
   double c[]; int n = CopyClose(_Symbol, htf, s + 1, 300, c);           // oldest first, last = closed before t
   if(n < 60) return 0;
   double e[]; ArrEMA(c, n, 50, e);
   double cl = c[n - 1], e0 = e[n - 1], e5 = e[n - 6];
   if(cl > e0 && e0 > e5) return 1;
   if(cl < e0 && e0 < e5) return -1;
   return 0;
  }

// compute the 5 votes for the last two closed candles; returns false if not enough data
bool Votes(int e, int &vNow[], int &vPrev[])
  {
   int N = 1000;
   double o[], h[], l[], c[];
   if(CopyOpen(_Symbol, E[e].tf, 1, N, o) < N || CopyHigh(_Symbol, E[e].tf, 1, N, h) < N || CopyLow(_Symbol, E[e].tf, 1, N, l) < N || CopyClose(_Symbol, E[e].tf, 1, N, c) < N) return false;
   double e20[], e50[], e200[]; ArrEMA(c, N, 20, e20); ArrEMA(c, N, 50, e50); ArrEMA(c, N, 200, e200);
   // SuperTrend 10,3 (ATR = SMA of true range)
   double tr[]; ArrayResize(tr, N); tr[0] = h[0] - l[0];
   for(int i = 1; i < N; i++) tr[i] = MathMax(h[i], c[i - 1]) - MathMin(l[i], c[i - 1]);
   double fu = 0, fd = 0; int st = 1, stPrev = 1; double a10 = 0;
   for(int i = 0; i < N; i++)
     {
      a10 += tr[i]; if(i >= 10) a10 -= tr[i - 10];
      if(i < 10) continue;
      double atr10 = a10 / 10.0, hl2 = (h[i] + l[i]) / 2, ub = hl2 + 3 * atr10, lb = hl2 - 3 * atr10;
      double nfu = (c[i - 1] > fu) ? MathMax(lb, fu) : lb, nfd = (c[i - 1] < fd) ? MathMin(ub, fd) : ub;
      int ns = (c[i] > fd) ? 1 : ((c[i] < fu) ? -1 : st);
      if(i == N - 2) stPrev = ns;
      st = ns; fu = nfu; fd = nfd;
     }
   // MACD histogram
   double e12[], e26[], macd[], sig[]; ArrEMA(c, N, 12, e12); ArrEMA(c, N, 26, e26); ArrayResize(macd, N);
   for(int i = 0; i < N; i++) macd[i] = e12[i] - e26[i];
   ArrEMA(macd, N, 9, sig);
   // RSI 14 Wilder
   double ag = 0, al = 0, rsiNow = 50, rsiPrev = 50;
   for(int i = 1; i < N; i++)
     {
      double d = c[i] - c[i - 1], g = MathMax(d, 0), lo = MathMax(-d, 0);
      if(i == 1) { ag = g; al = lo; } else { ag = (ag * 13 + g) / 14.0; al = (al * 13 + lo) / 14.0; }
      double rsi = al > 0 ? 100 - 100 / (1 + ag / al) : 100;
      if(i == N - 2) rsiPrev = rsi;
      if(i == N - 1) rsiNow = rsi;
     }
   for(int k = 0; k < 2; k++)
     {
      int i = N - 1 - k;
      int vs[5];
      vs[0] = (e20[i] > e50[i] && e50[i] > e200[i]) ? 1 : ((e20[i] < e50[i] && e50[i] < e200[i]) ? -1 : 0);
      vs[1] = (k == 0) ? st : stPrev;
      double hi = macd[i] - sig[i], hp = macd[i - 1] - sig[i - 1];
      vs[2] = (hi > 0 && hi > hp) ? 2 : ((hi < 0 && hi < hp) ? -2 : (hi > 0 ? 1 : (hi < 0 ? -1 : 0)));   // x2: 2 = full, 1 = half vote
      double r = (k == 0) ? rsiNow : rsiPrev;
      vs[3] = r > 55 ? 1 : (r < 45 ? -1 : 0);
      datetime bt = iTime(_Symbol, E[e].tf, 1 + k);
      vs[4] = HTFVote(E[e].htf, bt);
      for(int j = 0; j < 5; j++) { if(k == 0) vNow[j] = vs[j]; else vPrev[j] = vs[j]; }
     }
   return true;
  }

double ScoreOf(const int &v[]) { return v[0] + v[1] + v[2] * 0.5 + v[3] + v[4]; }

void ManageEngine(int e)
  {
   int dir; ulong tk = PosByMagic(E[e].magic, dir);
   if(tk == 0 || !PositionSelectByTicket(tk)) return;
   double op = PositionGetDouble(POSITION_PRICE_OPEN);
   int bars = iBarShift(_Symbol, E[e].tf, (datetime)PositionGetInteger(POSITION_TIME), false);
   if(E[e].hold > 0 && bars >= E[e].hold) { if(CloseByTicket(tk, E[e].magic)) Print(E[e].name, ": time exit after ", bars, " candles"); return; }
   if(E[e].tpR > 0) return;                                          // fixed TP engine
   double R = GVG("R_" + IntegerToString(E[e].magic)); if(R <= 0) return;
   double a = Buf1(E[e].hATR, 0, 1); if(a == EMPTY_VALUE) return;
   double best = op;
   for(int s = 1; s <= MathMax(1, bars); s++) best = dir > 0 ? MathMax(best, iHigh(_Symbol, E[e].tf, s)) : MathMin(best, iLow(_Symbol, E[e].tf, s));
   double prog = dir * (iClose(_Symbol, E[e].tf, 1) - op) / R;
   if(E[e].trailATR > 0 && prog >= E[e].trailStart) TightenSL(tk, E[e].magic, dir > 0 ? best - E[e].trailATR * a : best + E[e].trailATR * a, E[e].name + " trailing");
  }

void RunEngine(int e)
  {
   if(!E[e].on) return;
   datetime bt = iTime(_Symbol, E[e].tf, 0);
   if(bt == 0 || bt == E[e].lastBar) return;
   if(iBars(_Symbol, E[e].tf) < 1010) { E[e].state = "need more history (1000+ candles)"; return; }
   E[e].lastBar = bt;
   ManageEngine(e);
   int vn[5], vp[5];
   if(!Votes(e, vn, vp)) { E[e].state = "agents loading"; return; }
   for(int j = 0; j < 5; j++) E[e].v[j] = vn[j];
   E[e].score = ScoreOf(vn); E[e].prevScore = ScoreOf(vp);
   E[e].adx = Buf1(E[e].hADX, 0, 1); E[e].atr = Buf1(E[e].hATR, 0, 1); E[e].atrMed = MedianATR(E[e].hATR, 1, 240);
   if(E[e].adx == EMPTY_VALUE || E[e].atr == EMPTY_VALUE || E[e].atrMed == EMPTY_VALUE) { E[e].state = "gates loading"; return; }
   E[e].gAdx = E[e].adxMin <= 0 || E[e].adx >= E[e].adxMin;
   E[e].gVol = E[e].atr >= E[e].volMult * E[e].atrMed;
   int dir; if(PosByMagic(E[e].magic, dir) > 0) { E[e].state = "trade open"; return; }
   double thr = E[e].thr;
   int s = (E[e].score >= thr && E[e].prevScore < thr) ? 1 : ((E[e].score <= -thr && E[e].prevScore > -thr) ? -1 : 0);
   if(s == 0) { E[e].state = StringFormat("no fresh consensus (score %+.1f, need %d)", E[e].score, E[e].thr); return; }
   if(!E[e].gAdx) { E[e].state = "consensus but ADX gate closed"; return; }
   if(!E[e].gVol) { E[e].state = "consensus but volatility gate closed"; return; }
   string why;
   if(!GuardOK(s, why)) { gSeedState = why; E[e].state = "blocked: " + why; return; }
   gSeedState = "OK";
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double R = E[e].slATR * E[e].atr;
   if(InpMaxSpreadR > 0 && ask - bid > InpMaxSpreadR * R) { E[e].state = "skipped: spread too high"; return; }
   double lot = RiskLot(E[e].risk, R); if(lot <= 0) return;
   double px = s > 0 ? ask : bid, sl = px - s * R, tp = E[e].tpR > 0 ? px + s * E[e].tpR * R : 0;
   if(SendMarketMagic(E[e].magic, s > 0, lot, sl, tp, InpComment + (e == 0 ? "A " : "B ") + (s > 0 ? "BUY" : "SELL")))
     {
      GVS("R_" + IntegerToString(E[e].magic), R);
      E[e].last = StringFormat("%s %.2f @ %s SL %s %s | score %+.1f ADX %.0f ATR %.2fx", s > 0 ? "BUY" : "SELL", lot, DoubleToString(px, _Digits),
                               DoubleToString(sl, _Digits), tp > 0 ? "TP " + DoubleToString(tp, _Digits) : "trail", E[e].score, E[e].adx, E[e].atr / E[e].atrMed);
      E[e].state = "trade opened";
      Print("INDICATOR BRAIN ", E[e].name, ": ", E[e].last);
      SigArrow(s > 0, TimeCurrent(), px);
     }
  }

string VoteTxt(int e)
  {
   string t = "";
   for(int j = 0; j < 5; j++)
     {
      int v = E[e].v[j]; string sym = (j == 2) ? (v >= 2 ? "++" : (v == 1 ? "+" : (v == -1 ? "-" : (v <= -2 ? "--" : "0")))) : (v > 0 ? "+" : (v < 0 ? "-" : "0"));
      t += AgentName[j] + " " + sym + "  ";
     }
   return t;
  }

void UpdateStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < (gTester ? 3600 : 30)) return;
   last = TimeCurrent();
   for(int e = 0; e < 2; e++) StatsFor(E[e].magic, E[e].trades, E[e].wins, E[e].net);
  }

void DrawLines()
  {
   if(!gDraw) return;
   for(int e = 0; e < 2; e++)
     {
      int dir; ulong tk = PosByMagic(E[e].magic, dir); double op = 0, sl = 0, tp = 0;
      if(tk > 0 && PositionSelectByTicket(tk)) { op = PositionGetDouble(POSITION_PRICE_OPEN); sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
      string k = e == 0 ? "A" : "B";
      HL(k + "_BE", op, InpBEClr, 3, STYLE_SOLID, E[e].name + " entry");
      HL(k + "_SL", sl, clrRed, 4, STYLE_SOLID, E[e].name + " SL");
      HL(k + "_TP", tp, dir > 0 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, E[e].name + " TP");
     }
  }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   DashBG(19, 720);
   Lbl(0, StringFormat("SRK GOLD INDICATOR BRAIN  |  %s  |  5 voting agents + 2 gates  |  guard: %s", _Symbol, gDDLock ? "DD LOCK" : (gDayStop ? "DAY STOP" : "ok")), clrGold);
   for(int e = 0; e < 2; e++)
     {
      int r = 1 + e * 5;
      if(!E[e].on) { Lbl(r, "ENGINE " + E[e].name + ": OFF", clrGray); for(int x = 1; x < 5; x++) Lbl(r + x, " ", clrGray); continue; }
      Lbl(r, StringFormat("ENGINE %s  %s/%s  magic %I64d  | score %+.1f / need %d", E[e].name, EnumToString(E[e].tf), EnumToString(E[e].htf), E[e].magic, E[e].score, E[e].thr),
          MathAbs(E[e].score) >= E[e].thr ? clrAqua : clrWhite);
      Lbl(r + 1, "  Agents: " + VoteTxt(e), E[e].score > 0 ? clrLime : (E[e].score < 0 ? clrTomato : clrSilver));
      Lbl(r + 2, StringFormat("  Gates: ADX %.1f %s | ATR %.2fx normal (need %.1fx) %s", E[e].adx, E[e].gAdx ? "OK" : "--", E[e].atrMed > 0 ? E[e].atr / E[e].atrMed : 0, E[e].volMult, E[e].gVol ? "OK" : "--"),
          (E[e].gAdx && E[e].gVol) ? clrLime : clrOrange);
      int dir; ulong tk = PosByMagic(E[e].magic, dir); string ps = "none";
      if(tk > 0 && PositionSelectByTicket(tk)) ps = StringFormat("%s %.2f P/L %.2f SL %s", dir > 0 ? "BUY" : "SELL", PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PROFIT), DoubleToString(PositionGetDouble(POSITION_SL), _Digits));
      Lbl(r + 3, "  Position: " + ps + " | " + E[e].state, tk > 0 ? clrLime : clrSilver);
      Lbl(r + 4, StringFormat("  Closed 120d %d | win %.0f%% | net %.2f | last: %.60s", E[e].trades, E[e].trades > 0 ? 100.0 * E[e].wins / E[e].trades : 0, E[e].net, E[e].last), clrSilver);
     }
   Lbl(11, SessText(), gUseSess ? clrAqua : clrSilver);
   DrawSessButtons(12);
   DashCommonRows(14);
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   if(StringFind(su, "XAU") < 0 && StringFind(su, "GOLD") < 0) Print("NOTE: SRK Gold Indicator Brain was designed and tested on XAUUSD only.");
   SetupEngines();
   gMagic  = InpA_Magic;
   PFX     = "SRKIB_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKIB_" + _Symbol + "_";
   trade.SetExpertMagicNumber(gMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   if(!EnginesInit()) { Print("Indicator handle failed"); return INIT_FAILED; }
   GuardInit();
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   if(InpB_On && Period() != PERIOD_M1) Print("TIP: attach to an M1 chart (scalp engine works on M1 candles; any chart works, M1 gives the most frequent ticks).");
   EventSetTimer(1);
   Print(StringFormat("SRK GOLD INDICATOR BRAIN started | A %s %s magic %I64d | B %s %s magic %I64d", InpA_On ? "ON" : "off", EnumToString(InpA_TF), InpA_Magic,
         InpB_On ? "ON" : "off", EnumToString(InpB_TF), InpB_Magic));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   EnginesRelease();
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   if(gTester) return;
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
   if(InpUseNews) UpdateNews(now);
   GuardUpdate();
   RunEngine(0);
   RunEngine(1);
   UpdateStats();
   DrawLines();
   DrawDashboard();
  }

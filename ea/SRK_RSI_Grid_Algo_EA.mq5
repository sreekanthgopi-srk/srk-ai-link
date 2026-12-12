//+------------------------------------------------------------------+
//|                                SRK_RSI_Grid_Algo_EA.mq5          |
//|  Clone of the "RSI Grid Algo" (Meta Coins Lab video, PU Prime    |
//|  backtest). Logic kept pure:                                     |
//|   - RSI(14) on the chart TF: closed candle > 70 -> SELL seed,    |
//|     < 30 -> BUY seed (one basket per side, both sides allowed)   |
//|   - price moves against the last leg by Grid distance -> add a   |
//|     leg (after N legs: Grid after switch)                        |
//|   - lots: initial + increase per additional leg (linear)         |
//|   - basket TP = average price +/- TP points (after N legs:       |
//|     TP after switch)                                             |
//|   - equity protection: max floating loss % or $ -> close all +   |
//|     stop; daily profit cap; news filter                          |
//|  Defaults = the video's inputs screenshot (XAUUSD M5).           |
//|  POINTS: gold inputs use 2-digit points (100 = $1.00) on every   |
//|  broker (Exness 3-digit XAUUSDm handled automatically).          |
//|  WARNING: tested on gold 2026 - profitable 13/13 weeks but worst |
//|  basket -$77,000 floating per 0.01 start lot; a $100 one-way     |
//|  move = -$171,700. DEMO / STUDY ONLY. Optional safety inputs     |
//|  (max legs, hard stop) are OFF by default to keep the clone pure.|
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "RSI Grid Algo clone: RSI 70/30 seed (sell/buy), $1 grid legs, linear lots, basket TP from average, equity protection, news filter. HIGH RISK - demo first."
#property description "Backtest: Modelling = Every tick based on real ticks."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
enum ENUM_TRADEMODE { TM_BOTH = 0, TM_BUY = 1, TM_SELL = 2 };
enum ENUM_PROT { PROT_PCT = 0, PROT_USD = 1 };
enum ENUM_GLOT { GL_LINEAR = 0, GL_MARTI = 1, GL_FIB = 2, GL_LIN_MARTI = 3, GL_LIN_FIB = 4, GL_FIXED = 5 };

input group "===== RSI Settings ====="
input int    InpRSIPeriod   = 14;      // RSI period
input double InpOBLevel     = 70.0;    // OB level (sell above)
input double InpOSLevel     = 30.0;    // OS level (buy below)
input ENUM_TIMEFRAMES InpRSITF = PERIOD_CURRENT; // RSI TF (video: current = M5)

input group "===== Main ====="
input long   InpMagic       = 123456;  // Magic number
input bool   InpDailyCap    = false;   // Daily cap (stop new seeds after daily profit)
input double InpDailyProfit = 500;     // Daily profit $
input int    InpTPPoints    = 900;     // TP points (100 = $1 on gold)
input int    InpTPSwitch    = 10;      // TP switch count (legs)
input int    InpTPAfter     = 200;     // TP after switch (points)
input int    InpGridPoints  = 100;     // Grid distance (points)
input int    InpGridSwitch  = 10;      // Grid switch count (legs)
input int    InpGridAfter   = 100;     // Grid after switch (points)
input ENUM_TRADEMODE InpTradeMode = TM_BOTH; // Trade mode
input ENUM_PROT InpProtType = PROT_PCT; // Protection type
input double InpMaxLossPct  = 100.0;   // Max loss % (floating, of balance) -> close all + stop
input double InpMaxLossUSD  = 1000.0;  // Max loss $ (USD based)

input group "===== Lot Size ====="
input double InpInitLot     = 0.01;    // Initial lot size (leg 1)
input double InpLotInc      = 0.01;    // Lot size increase per additional leg
input ENUM_GLOT InpLotMode  = GL_LINEAR; // Lot mode (video: LINEAR = initial + increase x legs)
input double InpMartiMult   = 1.5;     // Martingale multiplier (MARTI modes)
input int    InpLinLegs     = 3;       // LIN+MARTI / LIN+FIB: linear legs before switching
input double InpMaxLot      = 100.0;   // Max lot per leg

input group "===== Optional safety (OFF = pure clone) ====="
input int    InpMaxLegs     = 0;       // Max legs per basket (0 = unlimited, video)
input double InpHardSLPoints= 0;       // Hard SL beyond the last leg after max legs (points, 0 = off)
input bool   InpPairClose   = false;   // Floating-loss pair close (best + worst leg) - standard add-on
input double InpPairProfit  = 1.0;     // Pair close when best + worst net >= $

input group "===== General ====="
input string InpComment     = "SRKRG";  // Order comment
input int    InpSlippage    = 50;       // Max slippage (points)
input bool   InpRequireRealTicks = true; // Backtest: stop if 1m OHLC / Open prices (use real ticks)
input ENUM_TIMEFRAMES InpTF = PERIOD_CURRENT; // Chart timeframe (display)
input double InpMaxSpreadPts= 0;        // Max spread to seed (points, 0 = off)

input group "===== Trading Sessions (Exness GMT+0, winter times) ====="
input bool          InpUseSessions     = false;       // Use session filter (seeds only)
input ENUM_GMT_MODE InpGMTMode         = GMT_AUTO;    // Server GMT offset mode
input double        InpServerGMTOffset = 0;           // Manual server offset hrs (Exness 0, VT Markets 2/3, PU Prime 2/3)
input ENUM_OVERLAP  InpOverlapRule     = OVL_HIGHEST; // Lot when sessions overlap (session lots)
input bool          InpTradeOutside    = false;       // Allow seeds outside all sessions
input bool          InpSydOn    = false;   // Sydney: enable
input string        InpSydStart = "22:00"; // Sydney start (GMT)
input string        InpSydEnd   = "07:00"; // Sydney end (GMT)
input double        InpSydLot   = 0.01;    // Sydney seed lot (0 = use Initial lot)
input bool          InpTokOn    = true;    // Tokyo: enable
input string        InpTokStart = "00:00"; // Tokyo start (GMT)
input string        InpTokEnd   = "09:00"; // Tokyo end (GMT)
input double        InpTokLot   = 0.01;    // Tokyo seed lot
input bool          InpLonOn    = true;    // London: enable
input string        InpLonStart = "08:00"; // London start (GMT)
input string        InpLonEnd   = "17:00"; // London end (GMT)
input double        InpLonLot   = 0.01;    // London seed lot
input bool          InpNYOn     = true;    // New York: enable
input string        InpNYStart  = "13:00"; // New York start (GMT)
input string        InpNYEnd    = "22:00"; // New York end (GMT)
input double        InpNYLot    = 0.01;    // New York seed lot
input bool          InpOvlOn    = false;   // London/NY overlap: own lot
input string        InpOvlStart = "13:00"; // Overlap start (GMT)
input string        InpOvlEnd   = "17:00"; // Overlap end (GMT)
input double        InpOvlLot   = 0.01;    // Overlap seed lot
input bool          InpSessionLots = false; // Use session seed lots instead of Initial lot

input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy seed time window
input string InpBuySeedStart    = "00:00"; // Buy start (HH:MM)
input string InpBuySeedEnd      = "23:59"; // Buy end (HH:MM)
input bool   InpUseSellSeedTime = false;   // Use sell seed time window
input string InpSellSeedStart   = "00:00"; // Sell start (HH:MM)
input string InpSellSeedEnd     = "23:59"; // Sell end (HH:MM)
input bool   InpFridayStop      = false;   // Friday: no new seeds after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = false;   // No new seeds on CME holidays (2026-2036)

input group "===== News Filter ====="
input bool   InpUseNews         = false;   // Enable filter (video default false)
input bool   InpNewsGlobal      = false;   // Global (all currencies)
input string InpNewsCurrencies  = "USD,USD"; // Main + secondary currency (comma list)
input int    InpNewsBeforeMin   = 60;      // Stop before news (min)
input int    InpNewsAfterMin    = 30;      // Resume after news (min)
input bool   InpShowNews        = true;    // Show next news on dashboard
input string InpNewsCSV         = "SRK_News_History.csv"; // Backtest file (Common\Files, from SRK_NewsExport)

input group "===== Dashboard & Lines ====="
input bool  InpShowDash  = true;        // Show dashboard
input int   InpDashX     = 10;          // Dashboard X
input int   InpDashY     = 25;          // Dashboard Y
input color InpDashBg    = C'18,22,30'; // Dashboard background
input color InpBuyTPClr  = clrLime;     // Buy TP line
input color InpSellTPClr = clrTomato;   // Sell TP line
input color InpBEClr     = clrGold;     // Break-even (average) line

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

string SessText()
  {
   if(!gUseSess) return "Sessions: OFF (all day)  - click SESSIONS to turn on";
   SessionLot();
   return StringFormat("Sessions: ON | now: %s | GMT offset %+.1fh", gSessNames, gGMTOffSec / 3600.0);
  }
//+------------------------------------------------------------------+
//| RSI GRID ALGO                                                    |
//+------------------------------------------------------------------+
int      hRSI = INVALID_HANDLE;
double   gPt = 0.01;                 // price value of 1 input point (gold 2-digit points)
datetime gRSIBar = 0;
double   gRSI = 0;
bool     gStopped = false;
string   gState = "-";
datetime gDayKey = 0;
double   gDayStartBal = 0;
int      gTrades = 0, gWins = 0; double gNet = 0;

struct Basket { int n; double lots, avg, lastPx, profit, tp; };

void BasketInfo(int side, Basket &b)
  {
   b.n = 0; b.lots = 0; b.avg = 0; b.lastPx = 0; b.profit = 0; b.tp = 0;
   double pv = 0; datetime lastT = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      int d = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(d != side) continue;
      double v = PositionGetDouble(POSITION_VOLUME), op = PositionGetDouble(POSITION_PRICE_OPEN);
      b.n++; b.lots += v; pv += v * op;
      b.profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
      if(ot >= lastT) { lastT = ot; b.lastPx = op; }
     }
   if(b.lots > 0)
     {
      b.avg = pv / b.lots;
      double tpd = (b.n <= InpTPSwitch ? InpTPPoints : InpTPAfter) * gPt;
      b.tp = b.avg + side * tpd;
     }
  }

double LegLot(int leg)               // leg = 1, 2, 3 ...
  {
   double base = InpInitLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) base = gSessLot; }
   double l = base;
   switch(InpLotMode)
     {
      case GL_LINEAR: l = base + InpLotInc * (leg - 1); break;
      case GL_FIXED:  l = base; break;
      case GL_MARTI:  l = base * MathPow(InpMartiMult, leg - 1); break;
      case GL_FIB:    { double a = 1, bb = 1; for(int k = 2; k < leg; k++) { double t = a + bb; a = bb; bb = t; } l = base * (leg <= 2 ? 1 : bb); break; }
      case GL_LIN_MARTI: l = (leg <= InpLinLegs) ? base + InpLotInc * (leg - 1) : (base + InpLotInc * (InpLinLegs - 1)) * MathPow(InpMartiMult, leg - InpLinLegs); break;
      case GL_LIN_FIB:
        {
         if(leg <= InpLinLegs) { l = base + InpLotInc * (leg - 1); break; }
         double a = base + InpLotInc * (InpLinLegs - 2), bb = base + InpLotInc * (InpLinLegs - 1);
         for(int k = InpLinLegs; k < leg; k++) { double t = a + bb; a = bb; bb = t; }
         l = bb; break;
        }
     }
   return NormLotRaw(l, InpMaxLot);
  }

void CloseSide(int side, string why)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      int d = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(side != 0 && d != side) continue;
      if(ClosePos(t)) n++;
     }
   if(n > 0) Print((side > 0 ? "BUY" : (side < 0 ? "SELL" : "ALL")), " basket closed (", n, " legs): ", why);
  }

void SetBasketTP(int side, double tp, double sl)
  {
   static datetime lastMod = 0;
   if(TimeCurrent() == lastMod && !gTester) return;
   tp = NormalizeDouble(tp, _Digits); sl = sl > 0 ? NormalizeDouble(sl, _Digits) : 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      int d = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(d != side) continue;
      if(MathAbs(PositionGetDouble(POSITION_TP) - tp) > _Point * 0.5 || MathAbs(PositionGetDouble(POSITION_SL) - sl) > _Point * 0.5)
        { trade.PositionModify(t, sl, tp); lastMod = TimeCurrent(); }
     }
  }

void UpdateDay()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime k = StructToTime(d);
   if(k != gDayKey) { gDayKey = k; gDayStartBal = AccountInfoDouble(ACCOUNT_BALANCE); }
  }

double DayClosedProfit()
  {
   double p = 0;
   if(!HistorySelect(gDayKey, TimeCurrent() + 60)) return 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      p += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
     }
   return p;
  }

void Protection()
  {
   if(gStopped) return;
   Basket b, s; BasketInfo(1, b); BasketInfo(-1, s);
   double fl = b.profit + s.profit;
   double lim = (InpProtType == PROT_PCT) ? AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxLossPct / 100.0 : InpMaxLossUSD;
   if(lim > 0 && fl <= -lim)
     {
      CloseSide(0, StringFormat("EQUITY PROTECTION: floating %.2f <= -%.2f", fl, lim));
      gStopped = true; gState = "STOPPED by equity protection (re-attach to restart)";
      Print(gState);
     }
  }

void PairClose(int side)
  {
   if(!InpPairClose) return;
   ulong bt = 0, wt = 0; double bp = -DBL_MAX, wp = DBL_MAX; int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      int d = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(d != side) continue;
      n++; double p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(p > bp) { bp = p; bt = t; }
      if(p < wp) { wp = p; wt = t; }
     }
   if(n >= 3 && bt != wt && bp + wp >= InpPairProfit) { ClosePos(bt); ClosePos(wt); Print("Pair close: best ", DoubleToString(bp, 2), " + worst ", DoubleToString(wp, 2)); }
  }

void ManageSide(int side)
  {
   Basket b; BasketInfo(side, b);
   if(b.n == 0) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double px = side > 0 ? ask : bid;                         // price for a new leg
   double gap = (b.n < InpGridSwitch ? InpGridPoints : InpGridAfter) * gPt;
   bool canAdd = (InpMaxLegs <= 0 || b.n < InpMaxLegs);
   if(canAdd && gap > 0 && (side > 0 ? px <= b.lastPx - gap : px >= b.lastPx + gap))
     {
      double lot = LegLot(b.n + 1);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + (side > 0 ? " B" : " S") + IntegerToString(b.n + 1)))
        { Print(side > 0 ? "BUY" : "SELL", " leg ", b.n + 1, " lot ", DoubleToString(lot, 2), " @ ", DoubleToString(px, _Digits)); BasketInfo(side, b); }
     }
   double exitPx = side > 0 ? bid : ask;
   if(side > 0 ? exitPx >= b.tp : exitPx <= b.tp) { CloseSide(side, "basket TP"); return; }
   double sl = 0;
   if(InpMaxLegs > 0 && InpHardSLPoints > 0 && b.n >= InpMaxLegs) sl = b.lastPx - side * InpHardSLPoints * gPt;
   if(sl > 0 && (side > 0 ? exitPx <= sl : exitPx >= sl)) { CloseSide(side, "hard SL after max legs"); return; }
   SetBasketTP(side, b.tp, sl);
   PairClose(side);
  }

bool SeedAllowed(int side, string &why)
  {
   if(gStopped) { why = "stopped (equity protection)"; return false; }
   if(InpTradeMode == TM_BUY && side < 0) { why = "buy-only mode"; return false; }
   if(InpTradeMode == TM_SELL && side > 0) { why = "sell-only mode"; return false; }
   if(InpDailyCap && DayClosedProfit() >= InpDailyProfit) { why = "daily profit cap reached"; return false; }
   if(!SeedAllowedCommon(TimeCurrent(), why)) return false;
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(side > 0, TimeCurrent())) { why = "outside seed time"; return false; }
   if(InpMaxSpreadPts > 0 && (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) > InpMaxSpreadPts * gPt) { why = "spread too high"; return false; }
   why = "OK"; return true;
  }

void Seeds()
  {
   datetime bt = iTime(_Symbol, InpRSITF, 0);
   if(bt == 0 || bt == gRSIBar) return;
   gRSIBar = bt;
   double r[]; if(CopyBuffer(hRSI, 0, 1, 1, r) != 1) return;
   gRSI = r[0];
   for(int side = 1; side >= -1; side -= 2)
     {
      Basket b; BasketInfo(side, b);
      if(b.n > 0) continue;
      bool sig = side > 0 ? gRSI < InpOSLevel : gRSI > InpOBLevel;
      if(!sig) continue;
      string why;
      if(!SeedAllowed(side, why)) { gSeedState = why; gState = (side > 0 ? "BUY" : "SELL") + string(" seed blocked: ") + why; continue; }
      gSeedState = "OK";
      double lot = LegLot(1);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + (side > 0 ? " B1" : " S1")))
        {
         gLastSignal = StringFormat("%s seed %.2f | RSI %.1f", side > 0 ? "BUY" : "SELL", lot, gRSI);
         gState = gLastSignal;
         Print("RSI GRID: ", gLastSignal);
         SigArrow(side > 0, TimeCurrent(), side > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID));
        }
     }
  }

void UpdateStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < (gTester ? 3600 : 30)) return;
   last = TimeCurrent();
   gTrades = 0; gWins = 0; gNet = 0;
   if(!HistorySelect(TimeCurrent() - 90 * 86400, TimeCurrent() + 60)) return;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      gTrades++; gNet += p; if(p > 0) gWins++;
     }
  }

void DrawLines()
  {
   if(!gDraw) return;
   Basket b, s; BasketInfo(1, b); BasketInfo(-1, s);
   HL("B_TP", b.n > 0 ? b.tp : 0, InpBuyTPClr, 4, STYLE_SOLID, "BUY basket TP");
   HL("S_TP", s.n > 0 ? s.tp : 0, InpSellTPClr, 4, STYLE_SOLID, "SELL basket TP");
   HL("B_BE", b.n > 1 ? b.avg : 0, InpBEClr, 3, STYLE_SOLID, "BUY average (BE)");
   HL("S_BE", s.n > 1 ? s.avg : 0, InpBEClr, 3, STYLE_SOLID, "SELL average (BE)");
  }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   DashBG(16, 700);
   Lbl(0, StringFormat("SRK RSI GRID ALGO (clone)  |  %s %s  |  magic %I64d  |  HIGH RISK - demo first", _Symbol, EnumToString((ENUM_TIMEFRAMES)Period()), InpMagic), clrGold);
   Lbl(1, StringFormat("RSI(%d) %s: %.1f  | sell > %.0f  buy < %.0f  | mode %s", InpRSIPeriod, EnumToString(InpRSITF), gRSI, InpOBLevel, InpOSLevel,
       InpTradeMode == TM_BOTH ? "BOTH" : (InpTradeMode == TM_BUY ? "BUY only" : "SELL only")), gRSI > InpOBLevel ? clrTomato : (gRSI < InpOSLevel ? clrLime : clrWhite));
   Lbl(2, StringFormat("Grid $%.2f (after %d legs $%.2f) | TP $%.2f (after %d legs $%.2f) | lots %.2f + %.2f/leg | max legs %s",
       InpGridPoints * gPt, InpGridSwitch, InpGridAfter * gPt, InpTPPoints * gPt, InpTPSwitch, InpTPAfter * gPt, InpInitLot, InpLotInc, InpMaxLegs > 0 ? IntegerToString(InpMaxLegs) : "unlimited"), clrSilver);
   Basket b, s; BasketInfo(1, b); BasketInfo(-1, s);
   Lbl(3, b.n > 0 ? StringFormat("BUY basket: %d legs | %.2f lots | avg %s | TP %s | P/L %.2f", b.n, b.lots, DoubleToString(b.avg, _Digits), DoubleToString(b.tp, _Digits), b.profit) : "BUY basket: none", b.n > 0 ? clrLime : clrSilver);
   Lbl(4, s.n > 0 ? StringFormat("SELL basket: %d legs | %.2f lots | avg %s | TP %s | P/L %.2f", s.n, s.lots, DoubleToString(s.avg, _Digits), DoubleToString(s.tp, _Digits), s.profit) : "SELL basket: none", s.n > 0 ? clrTomato : clrSilver);
   double lim = (InpProtType == PROT_PCT) ? AccountInfoDouble(ACCOUNT_BALANCE) * InpMaxLossPct / 100.0 : InpMaxLossUSD;
   Lbl(5, StringFormat("Protection %s: close all at floating -%.2f | now %.2f | %s", InpProtType == PROT_PCT ? DoubleToString(InpMaxLossPct, 0) + "%" : "$" + DoubleToString(InpMaxLossUSD, 0),
       lim, b.profit + s.profit, gStopped ? "STOPPED" : "active"), gStopped ? clrRed : ((b.profit + s.profit) < -0.5 * lim ? clrOrange : clrSilver));
   Lbl(6, StringFormat("Daily cap %s ($%.0f) | today closed %.2f | closed 90d: %d deals win %.0f%% net %.2f", InpDailyCap ? "ON" : "off", InpDailyProfit, DayClosedProfit(), gTrades,
       gTrades > 0 ? 100.0 * gWins / gTrades : 0, gNet), clrAqua);
   Lbl(7, "State: " + gState, clrYellow);
   Lbl(8, "Last: " + gLastSignal, clrSilver);
   Lbl(9, SessText(), gUseSess ? clrAqua : clrSilver);
   DrawSessButtons(10);
   DashCommonRows(12);
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   gPt     = gold ? 0.01 : _Point;                    // gold: 100 points = $1.00 on every broker (2 or 3 digits)
   gMagic  = InpMagic;
   PFX     = "SRKRG_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKRG_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hRSI = iRSI(_Symbol, InpRSITF, MathMax(2, InpRSIPeriod), PRICE_CLOSE);
   if(hRSI == INVALID_HANDLE) { Print("RSI handle failed"); return INIT_FAILED; }
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   UpdateDay();
   EventSetTimer(1);
   Print(StringFormat("SRK RSI GRID ALGO started | grid $%.2f | TP $%.2f | lots %.2f +%.2f | protection %s | WARNING: high-risk grid, demo first",
         InpGridPoints * gPt, InpTPPoints * gPt, InpInitLot, InpLotInc, InpProtType == PROT_PCT ? DoubleToString(InpMaxLossPct, 0) + "%" : "$" + DoubleToString(InpMaxLossUSD, 0)));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hRSI != INVALID_HANDLE) IndicatorRelease(hRSI);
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
   UpdateDay();
   Protection();
   if(!gStopped) { ManageSide(1); ManageSide(-1); Seeds(); }
   UpdateStats();
   DrawLines();
   DrawDashboard();
  }

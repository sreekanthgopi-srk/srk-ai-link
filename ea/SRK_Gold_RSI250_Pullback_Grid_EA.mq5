//+------------------------------------------------------------------+
//|                            SRK_Gold_RSI250_Pullback_Grid_EA.mq5  |
//|  Video strategy (Ezekiel Chu "using RSI the right way"), SRK ALGOS|
//|  - Trend: RSI 250 above 50 = uptrend (buys only), below 50 =     |
//|    downtrend (sells only).                                       |
//|  - Pullback: RSI 10 below 30 (uptrend) / above 70 (downtrend).   |
//|  - Confirmation: bullish / bearish reversal candle (default) or  |
//|    stop order beyond the previous candle high / low.             |
//|  - NO stop loss: grid legs against the trade (standard grid      |
//|    add-on), whole side closes at basket profit $ per 0.01 lot.   |
//|  SRK test on TradeOS gold history (H4, Sep 2025 - Dec 2026):     |
//|  candle entry, gap $15, 8 legs, $5/0.01: +$690, worst floating   |
//|  -$762 per 0.01 start lot. Gap $10: +$1170 / -$1427.             |
//|  NO SL = unlimited tail risk. Size the account for it.           |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "SRK Gold RSI250 Pullback Grid: RSI 250 trend + RSI 10 pullback with reversal confirmation, no SL, standard grid and basket profit per 0.01 lot. SRK standard add-ons, 10 dashboard styles."
#property description "Backtest: Every tick based on real ticks, chart H4 (signal TF input)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
enum ENUM_ENTRY  { EN_CANDLE = 0, EN_STOP_PREV = 1 };
enum ENUM_RL_LOT { RL_FIXED = 0, RL_RISK_BAL = 1 };
enum ENUM_GLOT   { GL_LINEAR = 0, GL_MARTI = 1, GL_FIB = 2, GL_LIN_MARTI = 3, GL_LIN_FIB = 4, GL_FIXED = 5 };
enum ENUM_THEME  { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };

input group "===== Strategy (video rules) ====="
input ENUM_TIMEFRAMES InpSigTF   = PERIOD_H4; // Signal timeframe (tested best: H4; video: daily)
input int    InpTrendRSI         = 250;    // Trend RSI period (video 250, or 200)
input double InpTrendLevel       = 50;     // Trend line: above = buys only, below = sells only
input int    InpEntryRSI         = 10;     // Pullback RSI period (video 10)
input double InpOversold         = 30;     // Uptrend: pullback when RSI 10 < this
input double InpOverbought       = 70;     // Downtrend: rally when RSI 10 > this
input ENUM_ENTRY InpEntryMode    = EN_CANDLE; // Confirmation: reversal candle (tested best) / stop beyond previous high-low
input int    InpArmBars          = 5;      // Setup stays valid for N candles after the RSI 10 signal
input bool   InpAllowBuys        = true;   // Allow buys (uptrend)
input bool   InpAllowSells       = true;   // Allow sells (downtrend)

input group "===== Grid (standard add-on) - NO STOP LOSS ====="
input double InpStartLot         = 0.01;   // First trade lot
input ENUM_GLOT InpGridLotMode   = GL_LINEAR; // Lot mode: Linear / Martingale / Fibonacci / Lin+Marti / Lin+Fib / Fixed
input int    InpGridGapPts       = 1500;   // Gap between legs (points, 1500 = $15; tested $10-15)
input int    InpGridMaxLegs      = 8;      // Max legs per side (incl. first)
input double InpGridLotInc       = 0.01;   // Linear increase per leg
input double InpGridMult         = 1.5;    // Martingale multiplier
input int    InpGridLinLegs      = 3;      // Linear legs before Marti/Fib switch
input double InpBasketUSDPer001  = 5.0;    // Basket profit $ per 0.01 lot (0.10 lots open -> close at $50)
input int    InpBasketTPPts      = 0;      // Optional basket TP from average price (points, 0 = off)
input int    InpGridHardSLPts    = 0;      // Hard SL beyond the last leg (points, 0 = NO SL)
input bool   InpPairClose        = false;  // Floating-loss pair close (best + worst leg)
input double InpPairProfit       = 1.0;    // Pair close when best + worst >= $
input double InpMaxLot           = 5.0;    // Max lot per leg
input int    InpMaxSpreadPts     = 60;     // Max spread for new baskets (points)
input long   InpMagic            = 2026121600; // Magic number
input int    InpSlippage         = 30;     // Max slippage (points)
input string InpComment          = "SRKR250"; // Order comment

input group "===== News ====="
input bool   InpUseNews          = true;   // High-impact news filter (new baskets only)
input bool   InpNewsGlobal       = false;  // Global (all currencies)
input string InpNewsCurrencies   = "USD";  // Currencies (comma list)
input int    InpNewsBeforeMin    = 60;     // Block N min before
input int    InpNewsAfterMin     = 60;     // Block N min after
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
input bool          InpSessionLots = false; // Use session lots as first-trade lot

input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy entry time window
input string InpBuySeedStart    = "00:00"; // Buy start (server)
input string InpBuySeedEnd      = "23:59"; // Buy end (server)
input bool   InpUseSellSeedTime = false;   // Use sell entry time window
input string InpSellSeedStart   = "00:00"; // Sell start (server)
input string InpSellSeedEnd     = "23:59"; // Sell end (server)
input bool   InpFridayStop      = true;    // Friday: no new baskets after hour below
input int    InpFridayStopHour  = 20;      // Friday stop hour (server)
input bool   InpUseCMEHolidays  = true;    // No new baskets on CME holidays (2026-2036)
input bool   InpRequireRealTicks= true;    // Backtest: stop if not real ticks

input group "===== Dashboard & Lines ====="
input bool   InpShowDash  = true;          // Show dashboard
input ENUM_THEME InpTheme = TH_ROYAL;      // Dashboard style (10 styles, STYLE button cycles)
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy basket TP line
input color  InpSellTPClr = clrTomato;     // Sell basket TP line
input color  InpBEClr     = clrGold;       // Basket average / BE line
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
//| RSI 250 pullback + grid engine (no SL)                           |
//+------------------------------------------------------------------+
double   gPt = 0.01, gContract = 100;
int      hRT = INVALID_HANDLE, hRE = INVALID_HANDLE;
int      gArm = 0, gArmSide = 0, gBaskets = 0, gSignals = 0;
double   gRT = 50, gRE = 50, gRE2 = 50, gSpreadPts = 0, gMaxFloat = 0, gClosedPL = 0;
datetime gSigBar = 0;
string   gSetupTxt = "-", gBlockTxt = "-";

bool ExtraClick(string sparam) { return false; }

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

//--- basket info per side
struct Bk { int n; double lots, avg, pl, lastPx, firstLot; ulong bestT, worstT; double bestP, worstP; };
void ReadBasket(int side, Bk &b)
  {
   b.n = 0; b.lots = 0; b.avg = 0; b.pl = 0; b.lastPx = 0; b.firstLot = 0; b.bestT = 0; b.worstT = 0; b.bestP = -DBL_MAX; b.worstP = DBL_MAX;
   double pv = 0; datetime lastT = 0, firstT = D'2100.01.01';
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      if(((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) != side) continue;
      double v = PositionGetDouble(POSITION_VOLUME), op = PositionGetDouble(POSITION_PRICE_OPEN), p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
      b.n++; b.lots += v; pv += v * op; b.pl += p;
      if(ot >= lastT) { lastT = ot; b.lastPx = op; }
      if(ot < firstT) { firstT = ot; b.firstLot = v; }
      if(p > b.bestP) { b.bestP = p; b.bestT = t; }
      if(p < b.worstP) { b.worstP = p; b.worstT = t; }
     }
   if(b.lots > 0) b.avg = pv / b.lots;
  }

double BasketTarget(const Bk &b) { return InpBasketUSDPer001 * b.lots / 0.01; }

// price where the basket reaches its $ target (for the chart line)
double TargetPrice(int side, const Bk &b)
  {
   if(b.lots <= 0 || gContract <= 0 || InpBasketUSDPer001 <= 0) return 0;
   return b.avg + side * BasketTarget(b) / (b.lots * gContract);
  }

void CloseSide(int side, string why)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t > 0 && MyPos() && ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) == side) ClosePos(t);
     }
   Print("BASKET ", side > 0 ? "BUY" : "SELL", " closed: ", why);
  }

void ManageSide(int side)
  {
   Bk b; ReadBasket(side, b);
   if(b.n == 0) return;
   gMaxFloat = MathMin(gMaxFloat, b.pl);
   // basket profit $ per 0.01 lot
   if(InpBasketUSDPer001 > 0 && b.pl >= BasketTarget(b))
     { gBaskets++; gClosedPL += b.pl; CloseSide(side, StringFormat("profit %.2f >= target %.2f (%d legs, %.2f lots)", b.pl, BasketTarget(b), b.n, b.lots)); return; }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double px = side > 0 ? ask : bid, gap = InpGridGapPts * gPt;
   // add grid leg against the trade
   if(b.n < InpGridMaxLegs && gap > 0 && (side > 0 ? px <= b.lastPx - gap : px >= b.lastPx + gap))
     {
      double lot = GridLot(b.n + 1, b.firstLot);
      if(SendMarket(side > 0, lot, 0, 0, InpComment + " G" + IntegerToString(b.n + 1))) { Print("GRID leg ", b.n + 1, " ", side > 0 ? "BUY" : "SELL", " lot ", DoubleToString(lot, 2)); return; }
     }
   // optional broker TP in points + optional hard SL
   double tp = InpBasketTPPts > 0 ? NormalizeDouble(b.avg + side * InpBasketTPPts * gPt, _Digits) : 0;
   double sl = (b.n >= InpGridMaxLegs && InpGridHardSLPts > 0) ? NormalizeDouble(b.lastPx - side * InpGridHardSLPts * gPt, _Digits) : 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos() || ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1) != side) continue;
      if(MathAbs(PositionGetDouble(POSITION_TP) - tp) > _Point * 0.5 || MathAbs(PositionGetDouble(POSITION_SL) - sl) > _Point * 0.5) trade.PositionModify(t, sl, tp);
     }
   if(InpPairClose && b.n >= 3 && b.bestT != b.worstT && b.bestP + b.worstP >= InpPairProfit)
     { ClosePos(b.bestT); ClosePos(b.worstT); Print("Pair close: ", DoubleToString(b.bestP + b.worstP, 2)); }
  }

int CountPos() { int n = 0; for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) n++; } return n; }
int CountPend() { int n = 0; for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && MyOrder()) n++; } return n; }
void DeletePend() { for(int i = OrdersTotal() - 1; i >= 0; i--) { ulong t = OrderGetTicket(i); if(t > 0 && MyOrder()) trade.OrderDelete(t); } }

bool EntryAllowed(bool isBuy, string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   if(isBuy && !InpAllowBuys) { why = "buys disabled"; return false; }
   if(!isBuy && !InpAllowSells) { why = "sells disabled"; return false; }
   if(gSpreadPts > InpMaxSpreadPts) { why = StringFormat("spread %.0f > %d", gSpreadPts, InpMaxSpreadPts); return false; }
   if(InpUseNews && gNewsBlock) { why = "news window"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(isBuy, now)) { why = isBuy ? "outside buy time" : "outside sell time"; return false; }
   why = "OK"; return true;
  }

double FirstLot()
  {
   double l = InpStartLot;
   if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) l = gSessLot; }
   return NormLotRaw(l, InpMaxLot);
  }

void OpenFirst(int side, string how)
  {
   string why;
   if(!EntryAllowed(side > 0, why)) { gBlockTxt = why; return; }
   if(SendMarket(side > 0, FirstLot(), 0, 0, InpComment + (side > 0 ? " B1" : " S1")))
     {
      gArm = 0; gBlockTxt = "OK";
      gLastSignal = StringFormat("%s basket opened (%s) RSI250 %.1f RSI10 %.1f", side > 0 ? "BUY" : "SELL", how, gRT, gRE);
      Print(gLastSignal);
     }
  }

void PlaceStopPrev(int side)
  {
   string why;
   if(!EntryAllowed(side > 0, why)) { gBlockTxt = why; return; }
   double spr = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double price = side > 0 ? iHigh(_Symbol, InpSigTF, 1) + spr : iLow(_Symbol, InpSigTF, 1);
   double lvl = MathMax((double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL), (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL)) * _Point + _Point;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if((side > 0 && ask >= price - lvl) || (side < 0 && bid <= price + lvl)) { OpenFirst(side, "price already beyond previous candle"); return; }
   price = NormalizeDouble(price, _Digits);
   bool ok = side > 0 ? trade.BuyStop(FirstLot(), price, _Symbol, 0, 0, ORDER_TIME_GTC, 0, InpComment + " B1")
                      : trade.SellStop(FirstLot(), price, _Symbol, 0, 0, ORDER_TIME_GTC, 0, InpComment + " S1");
   if(ok) gSetupTxt = StringFormat("%s stop at previous candle %s %s (valid %d more candles)", side > 0 ? "BUY" : "SELL", side > 0 ? "high" : "low", DoubleToString(price, _Digits), gArm);
  }

//--- each new signal-TF candle
void OnNewSignalBar()
  {
   double rt[], re[]; ArraySetAsSeries(rt, true); ArraySetAsSeries(re, true);
   if(CopyBuffer(hRT, 0, 1, 1, rt) < 1 || CopyBuffer(hRE, 0, 1, 2, re) < 2) return;
   gRT = rt[0]; gRE = re[0]; gRE2 = re[1];
   bool basket = CountPos() > 0;
   if(CountPend() > 0) DeletePend();                       // stop mode: replaced every candle
   if(basket) { gArm = 0; gSetupTxt = "basket open - managing grid"; return; }
   if(gArm > 0) gArm--;
   // new setup on this closed candle
   if(gRT > InpTrendLevel && gRE < InpOversold) { gArm = InpArmBars; gArmSide = 1; gSignals++; }
   else if(gRT < InpTrendLevel && gRE > InpOverbought) { gArm = InpArmBars; gArmSide = -1; gSignals++; }
   if(gArm <= 0) { gArmSide = 0; gSetupTxt = "waiting for RSI 10 pullback"; return; }
   gSetupTxt = StringFormat("%s setup armed (%d candles left) - waiting confirmation", gArmSide > 0 ? "BUY" : "SELL", gArm);
   if(InpEntryMode == EN_CANDLE)
     {
      double o = iOpen(_Symbol, InpSigTF, 1), c = iClose(_Symbol, InpSigTF, 1);
      if(gArmSide > 0 && c > o && gRE > gRE2) OpenFirst(1, "bullish reversal candle");
      else if(gArmSide < 0 && c < o && gRE < gRE2) OpenFirst(-1, "bearish reversal candle");
     }
   else PlaceStopPrev(gArmSide);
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
   TLbl(0, U("SRK Gold RSI250 Pullback Grid") + sp + _Symbol + " " + EnumToString(InpSigTF) + sp + "NO SL" + sp + "magic " + IntegerToString(InpMagic) + sp + TH.name, TH.title);
   TLbl(1, StringFormat("%sRSI %d = %.1f%s%s", U("Trend: "), InpTrendRSI, gRT, sp, gRT > InpTrendLevel ? "UPTREND - buys only" : "DOWNTREND - sells only"), gRT > InpTrendLevel ? TH.good : TH.bad);
   TLbl(2, StringFormat("%sRSI %d = %.1f (prev %.1f)%sbuy < %.0f%ssell > %.0f%sconfirm %s", U("Pullback: "), InpEntryRSI, gRE, gRE2, sp, InpOversold, sp, InpOverbought, sp, InpEntryMode == EN_CANDLE ? "reversal candle" : "stop beyond prev candle"), TH.accent);
   TLbl(3, U("Setup: ") + gSetupTxt, gArm > 0 ? TH.warn : TH.dim);
   Bk bb, sb; ReadBasket(1, bb); ReadBasket(-1, sb);
   TLbl(4, bb.n > 0 ? StringFormat("%s%d legs %.2f lots avg %s P/L %.2f target %.2f (TP %s)", U("Buy basket: "), bb.n, bb.lots, DoubleToString(bb.avg, _Digits), bb.pl, BasketTarget(bb), DoubleToString(TargetPrice(1, bb), _Digits)) : U("Buy basket: ") + "none",
        bb.n > 0 ? (bb.pl >= 0 ? TH.good : TH.bad) : TH.dim);
   TLbl(5, sb.n > 0 ? StringFormat("%s%d legs %.2f lots avg %s P/L %.2f target %.2f (TP %s)", U("Sell basket: "), sb.n, sb.lots, DoubleToString(sb.avg, _Digits), sb.pl, BasketTarget(sb), DoubleToString(TargetPrice(-1, sb), _Digits)) : U("Sell basket: ") + "none",
        sb.n > 0 ? (sb.pl >= 0 ? TH.good : TH.bad) : TH.dim);
   string lm = InpGridLotMode == GL_LINEAR ? "Linear" : (InpGridLotMode == GL_MARTI ? "Martingale" : (InpGridLotMode == GL_FIB ? "Fibonacci" : (InpGridLotMode == GL_LIN_MARTI ? "Lin+Marti" : (InpGridLotMode == GL_LIN_FIB ? "Lin+Fib" : "Fixed"))));
   TLbl(6, StringFormat("%s%s from %.2f%sgap %d pts ($%.2f)%smax %d legs%s$%.2f per 0.01 lot%sSL %s%spair close %s", U("Grid: "), lm, InpStartLot, sp, InpGridGapPts, InpGridGapPts * gPt, sp, InpGridMaxLegs, sp, InpBasketUSDPer001, sp,
        InpGridHardSLPts > 0 ? IntegerToString(InpGridHardSLPts) + " pts after max legs" : "NONE", sp, InpPairClose ? "on" : "off"), TH.text);
   TLbl(7, StringFormat("%sbaskets closed %d (+%.2f)%sworst floating %.2f%ssignals %d%sspread %.0f%slast block %s", U("Stats: "), gBaskets, gClosedPL, sp, gMaxFloat, sp, gSignals, sp, gSpreadPts, sp, gBlockTxt), gMaxFloat < -100 ? TH.warn : TH.text);
   string nw = "news: off";
   if(InpUseNews) nw = gNewsBlock ? "NEWS BLOCK " + gNextNewsTitle : (gNextNewsT > 0 ? "next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent())) : "no news loaded (" + IntegerToString(ArraySize(gNT)) + ")");
   TLbl(8, U("News: ") + nw, gNewsBlock ? TH.warn : TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(9, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%sbuys %s sells %s", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, InpAllowBuys ? "on" : "off", InpAllowSells ? "on" : "off"), (fri || hol) ? TH.warn : TH.dim);
   TLbl(10, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(11);
   ThemeButton(11);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(13, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 10 ? TH.bad : (dd > 5 ? TH.warn : TH.text));
   TLbl(14, StringFormat("%s%s%sGMT %s%slast: %.70s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, TimeToString(GMTNow(), TIME_MINUTES), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   Bk bb, sb; ReadBasket(1, bb); ReadBasket(-1, sb);
   HL("BTP", bb.n > 0 ? TargetPrice(1, bb) : 0, InpBuyTPClr, 4, STYLE_SOLID, "Buy basket target");
   HL("STP", sb.n > 0 ? TargetPrice(-1, sb) : 0, InpSellTPClr, 4, STYLE_SOLID, "Sell basket target");
   HL("BBE", bb.n > 0 ? bb.avg : 0, InpBEClr, 3, STYLE_SOLID, "Buy basket average (BE)");
   HL("SBE", sb.n > 0 ? sb.avg : 0, InpBEClr, 3, STYLE_SOLID, "Sell basket average (BE)");
   HL("BNEXT", bb.n > 0 && bb.n < InpGridMaxLegs ? bb.lastPx - InpGridGapPts * gPt : 0, clrDodgerBlue, 1, STYLE_DOT, "Next buy grid leg");
   HL("SNEXT", sb.n > 0 && sb.n < InpGridMaxLegs ? sb.lastPx + InpGridGapPts * gPt : 0, clrDodgerBlue, 1, STYLE_DOT, "Next sell grid leg");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   if(!gold) Print("NOTE: built for XAUUSD - point inputs use $0.01 for gold, symbol point otherwise.");
   gPt       = gold ? 0.01 : _Point;
   gContract = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   gMagic    = InpMagic;
   PFX       = "SRKR250_";
   gPip      = PipSize();
   gFill     = GetFilling();
   gTester   = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw     = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV       = "SRKR250_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hRT = iRSI(_Symbol, InpSigTF, MathMax(2, InpTrendRSI), PRICE_CLOSE);
   hRE = iRSI(_Symbol, InpSigTF, MathMax(2, InpEntryRSI), PRICE_CLOSE);
   if(hRT == INVALID_HANDLE || hRE == INVALID_HANDLE) { Print("RSI handles failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   if(!gTester && Period() != InpSigTF) Print("TIP: attach to a ", EnumToString(InpSigTF), " chart.");
   EventSetTimer(1);
   Print(StringFormat("SRK GOLD RSI250 PULLBACK GRID started | %s | RSI %d/%d | %s | gap %d pts, %d legs, $%.2f per 0.01 lot | SL %s", EnumToString(InpSigTF), InpTrendRSI, InpEntryRSI,
                      InpEntryMode == EN_CANDLE ? "candle confirm" : "stop confirm", InpGridGapPts, InpGridMaxLegs, InpBasketUSDPer001, InpGridHardSLPts > 0 ? "hard after max legs" : "NONE"));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hRT != INVALID_HANDLE) IndicatorRelease(hRT);
   if(hRE != INVALID_HANDLE) IndicatorRelease(hRE);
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

void OnTick()
  {
   if(!EveryTickOK()) return;
   UpdateNews(TimeCurrent());
   gSpreadPts = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / gPt;
   ManageSide(1);
   ManageSide(-1);
   datetime bt = iTime(_Symbol, InpSigTF, 0);
   if(bt != gSigBar && bt > 0) { gSigBar = bt; OnNewSignalBar(); }
   DrawLines();
   DrawDashboard();
  }

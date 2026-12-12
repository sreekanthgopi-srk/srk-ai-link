//+------------------------------------------------------------------+
//|                                       SRK_AI_Executor_EA.mq5     |
//|  Executes the trades decided by the SRK AI brain on the VPS      |
//|  (srk_ai_live.py -> Common\Files\srk_orders.csv, every minute):  |
//|  - TREND: breakout stop orders (SL 3 ATR, TP1 2.5R + runner)     |
//|  - RANGE: Bollinger reversal market orders (TP1 mid, TP2 band)   |
//|  - PAUSE: no new trades                                          |
//|  The EA keeps its own safety: risk %, daily loss stop, max-DD    |
//|  lock, spread check, news / Friday / CME filters, stale-file     |
//|  stop. Each order id is executed once. BE after TP1, runner      |
//|  trail from the brain (tightening only), range time stop.        |
//|  v2 MULTI-AGENT: brain v2 picks the style per market condition:  |
//|  TREND -> single breakout + trailing runner, RANGE -> LINEAR     |
//|  4-stage grid basket (GRID lines; this EA adds stages, sets the  |
//|  basket TP and the last-stage SL). Journal agent logs every      |
//|  closed trade to Common\Files\srk_journal_<symbol>.csv.          |
//|  Attach to each symbol (any timeframe). Live trading only.       |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "2.00"
#property description "SRK AI Executor: trades what the SRK AI brain (VPS script) decides. Risk, daily loss, DD lock and news filters stay in the EA."
#property description "Needs srk_ai_live.py + srk_brain.py running on the same VPS."

#include <Trade\Trade.mqh>

input group "===== AI Brain File ====="
input string InpOrdersFile      = "srk_orders.csv"; // Brain file in Common\Files
input int    InpMaxAgeSec       = 300;   // File older than this = brain offline -> no new trades
input bool   InpCancelOnStale   = true;  // Brain offline: delete pending stop orders
input int    InpReadSec         = 10;    // Read the file every N seconds

input group "===== Strategies ====="
input bool   InpTradeTrend      = true;  // Execute TREND orders (breakout stops)
input bool   InpTradeRange      = true;  // Execute RANGE orders (band reversals)
input bool   InpUseBuys         = true;  // Allow buys
input bool   InpUseSells        = true;  // Allow sells
input int    InpRangeHoldMin    = 240;   // Range trades: time stop (minutes, 0 = off; tested 16 x M15)
input bool   InpTrendReverse    = true;  // New trend trade closes the opposite trend trade
input bool   InpTradeGrid       = true;  // Execute GRID orders (RANGE market: LINEAR 4-stage basket)
input double InpGridWorstPct    = 2.0;   // Grid: worst-case basket loss = this % of equity (sets the lot)
input int    InpGridMaxStages   = 4;     // Grid: max stages (tested 4; more stages tested worse)
input bool   InpGridCloseOnTrend= true;  // Grid: close basket when the brain says its timeframe turned TREND (tested)

input group "===== Risk Engine ====="
input double InpRiskTrendPct    = 0.75;  // Risk % per TREND trade (both positions together)
input double InpRiskRangePct    = 0.50;  // Risk % per RANGE trade (both positions together)
input bool   InpUseBrainRisk    = true;  // Apply the brain's risk multiplier (0.5x in volatility spikes)
input double InpMaxLot          = 10.0;  // Max lot per position
input double InpMaxSpreadR      = 0.20;  // Skip if spread > this x SL distance
input double InpDailyLossPct    = 3.0;   // Daily loss stop % (0 = off)
input double InpMaxDDPct        = 15.0;  // Max drawdown lock % from equity peak (0 = off)
input bool   InpResetDDLock     = false; // Set true once to reset the drawdown lock

input group "===== Journal agent ====="
input bool   InpJournal         = true;  // Log every closed trade (for review / future ML)
input string InpJournalFile     = "srk_journal"; // File prefix in Common\Files (+ _<symbol>.csv)

input group "===== General ====="
input long   InpMagicBase = 2026121400; // Magic base (gold = base, BTC = base + 1, others = base + 2)
input string InpComment   = "SRKAI";    // Order comment
input int    InpSlippage  = 50;         // Max slippage (points)
input ENUM_TIMEFRAMES InpTF = PERIOD_M15; // Dashboard timeframe (trading timeframes come from the brain)
input group "===== Add-ons ====="
input bool   InpUseBuySeedTime  = false;   // Use buy order time window (new entries)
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
input color InpRangeClr  = clrAqua;     // Range trade lines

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
//| SRK AI Executor                                                  |
//+------------------------------------------------------------------+
string   gGV = "";
void     GVS(string k, double v) { GlobalVariableSet(gGV + k, v); }
double   GVG(string k)           { string n = gGV + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
bool     GVX(string k)           { return GlobalVariableCheck(gGV + k); }

struct BOrder
  {
   string id, strat, side, type;
   double price, sl, tp1, tp2;
   long   valid;
  };

struct GOrder
  {
   string id, side, lots;
   double tp1, gap, tpd, sld;
   int    stages;
   long   valid;
  };
GOrder   gGrid[];
bool     gCloseG = false;
string   gAgents = "-", gGridState = "-";
datetime gGridModT = 0;
bool     gIsGold = false, gIsBTC = false;
BOrder   gOrd[];
string   gMode = "-", gNote = "-", gBrainState = "waiting for brain file";
int      gBuyOK = 1, gSellOK = 1;
double   gRisk = 1.0, gTrailBuy = 0, gTrailSell = 0;
bool     gCloseR = false, gCloseTP = false, gFresh = false;
long     gUpdated = 0;
datetime gLastRead = 0, gDayStart = 0;
double   gDayBal = 0, gPeak = 0;
bool     gDayStop = false, gDDLock = false;
int      gDeals = 0, gWinsD = 0;
double   gNet = 0;
datetime gStatFrom = 0;

void DetectSymbol()
  {
   string s = _Symbol; StringToUpper(s);
   gIsGold = (StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0);
   gIsBTC  = (StringFind(s, "BTC") >= 0);
   gMagic  = InpMagicBase + (gIsGold ? 0 : (gIsBTC ? 1 : 2));
  }

//+------------------------------------------------------------------+
//| Brain file                                                       |
//+------------------------------------------------------------------+
void ReadBrain()
  {
   int h = FileOpen(InpOrdersFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE) { gFresh = false; gBrainState = "NO FILE - start srk_ai_live.py on the VPS"; return; }
   ArrayResize(gOrd, 0);
   bool mine = false;
   gCloseR = false; gCloseTP = false; gCloseG = false;
   ArrayResize(gGrid, 0);
   while(!FileIsEnding(h))
     {
      string line = FileReadString(h);
      StringTrimLeft(line); StringTrimRight(line);
      if(line == "") continue;
      string f[];
      int n = StringSplit(line, ',', f);
      if(n < 2) continue;
      if(f[0] == "UPDATED") { gUpdated = StringToInteger(f[1]); continue; }
      if(n < 3 || f[1] != _Symbol) continue;
      mine = true;
      if(f[0] == "MODE" && n >= 7)
        {
         gMode = f[2]; gBuyOK = (int)StringToInteger(f[3]); gSellOK = (int)StringToInteger(f[4]);
         gRisk = MathMax(0.0, MathMin(2.0, StringToDouble(f[5]))); gNote = f[6];
        }
      else if(f[0] == "ORDER" && n >= 11)
        {
         int k = ArraySize(gOrd); ArrayResize(gOrd, k + 1);
         gOrd[k].id = f[2]; gOrd[k].strat = f[3]; gOrd[k].side = f[4]; gOrd[k].type = f[5];
         gOrd[k].price = StringToDouble(f[6]); gOrd[k].sl = StringToDouble(f[7]);
         gOrd[k].tp1 = StringToDouble(f[8]); gOrd[k].tp2 = StringToDouble(f[9]); gOrd[k].valid = StringToInteger(f[10]);
        }
      else if(f[0] == "GRID" && n >= 11)
        {
         int k = ArraySize(gGrid); ArrayResize(gGrid, k + 1);
         gGrid[k].id = f[2]; gGrid[k].side = f[3]; gGrid[k].tp1 = StringToDouble(f[4]); gGrid[k].gap = StringToDouble(f[5]);
         gGrid[k].tpd = StringToDouble(f[6]); gGrid[k].sld = StringToDouble(f[7]); gGrid[k].stages = (int)StringToInteger(f[8]);
         gGrid[k].lots = f[9]; gGrid[k].valid = StringToInteger(f[10]);
        }
      else if(f[0] == "AGENTS" && n >= 3) gAgents = f[2];
      else if(f[0] == "TRAIL" && n >= 5)
        {
         if(f[3] == "BUY") gTrailBuy = StringToDouble(f[4]); else gTrailSell = StringToDouble(f[4]);
        }
      else if(f[0] == "CLOSE")
        {
         if(f[2] == "R") gCloseR = true;
         if(f[2] == "TP") gCloseTP = true;
         if(f[2] == "G")  gCloseG = true;
        }
     }
   FileClose(h);
   long age = (long)TimeGMT() - gUpdated;
   gFresh = mine && gUpdated > 0 && age >= -120 && age <= InpMaxAgeSec;
   if(!mine)        gBrainState = "file has no line for " + _Symbol + " (check symbol name in the script window)";
   else if(!gFresh) gBrainState = StringFormat("BRAIN OFFLINE (file %d s old) - no new trades", (int)age);
   else             gBrainState = StringFormat("LIVE (%d s ago)", (int)age);
  }

//+------------------------------------------------------------------+
//| Positions / orders helpers                                       |
//+------------------------------------------------------------------+
string Tag(string strat, string side, int posn) { return " " + strat + StringSubstr(side, 0, 1) + IntegerToString(posn); }

// find pos1 / pos2 tickets for a strategy + side
int FindPos(string strat, string side, ulong &t1, ulong &t2)
  {
   t1 = 0; t2 = 0; int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      string c = PositionGetString(POSITION_COMMENT);
      if(StringFind(c, Tag(strat, side, 1)) >= 0) { t1 = tk; n++; }
      else if(StringFind(c, Tag(strat, side, 2)) >= 0) { t2 = tk; n++; }
     }
   return n;
  }

int CountStrat(string strat)
  {
   ulong a, b; int n = 0;
   n += FindPos(strat, "BUY", a, b);
   n += FindPos(strat, "SELL", a, b);
   return n;
  }

int PendCount(string strat, string side)
  {
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !MyOrder()) continue;
      string c = OrderGetString(ORDER_COMMENT);
      if(StringFind(c, " " + strat + StringSubstr(side, 0, 1)) >= 0) n++;
     }
   return n;
  }

void DeletePend(string strat, string side, string why)
  {
   int n = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !MyOrder()) continue;
      string c = OrderGetString(ORDER_COMMENT);
      if(side != "" && StringFind(c, " " + strat + StringSubstr(side, 0, 1)) < 0) continue;
      if(side == "" && StringFind(c, " " + strat) < 0) continue;
      if(trade.OrderDelete(tk)) n++;
     }
   if(n > 0) Print(strat, " ", side, " pending deleted: ", why);
  }

void CloseStrat(string strat, string side, string why)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      string c = PositionGetString(POSITION_COMMENT);
      bool hit = (side == "") ? StringFind(c, " " + strat) >= 0 : StringFind(c, " " + strat + StringSubstr(side, 0, 1)) >= 0;
      if(hit && ClosePos(tk)) n++;
     }
   if(n > 0) Print(strat, " ", side, " trade closed: ", why);
  }

//+------------------------------------------------------------------+
//| Risk                                                             |
//+------------------------------------------------------------------+
void UpdateRisk()
  {
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   double eq = AccountInfoDouble(ACCOUNT_EQUITY), bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(day != gDayStart) { gDayStart = day; gDayBal = bal; gDayStop = false; }
   if(InpDailyLossPct > 0 && !gDayStop && gDayBal > 0 && eq <= gDayBal * (1 - InpDailyLossPct / 100.0))
     { gDayStop = true; Print("Daily loss stop hit - no new trades today"); }
   if(eq > gPeak) { gPeak = eq; GVS("PEAK", gPeak); }
   if(InpMaxDDPct > 0 && !gDDLock && gPeak > 0 && eq <= gPeak * (1 - InpMaxDDPct / 100.0))
     { gDDLock = true; GVS("DDLOCK", 1); Print("MAX DRAWDOWN LOCK - no new trades until reset (InpResetDDLock = true)"); }
  }

bool RiskOK(string &why)
  {
   if(gDDLock)  { why = "DRAWDOWN LOCK"; return false; }
   if(gDayStop) { why = "Daily loss stop"; return false; }
   if(!SeedAllowedCommon(TimeCurrent(), why)) return false;
   why = "OK";
   return true;
  }

void Lots(double riskPct, double slDist, double &l1, double &l2)
  {
   l1 = 0; l2 = 0;
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(tv <= 0 || ts <= 0 || slDist <= 0) return;
   double mult = InpUseBrainRisk ? gRisk : 1.0;
   if(mult <= 0) return;
   double total = AccountInfoDouble(ACCOUNT_BALANCE) * riskPct / 100.0 / (slDist / ts * tv) * mult;
   if(total < 2 * mn) { Print("Risk lot ", DoubleToString(total, 3), " below 2 x min lot - using min lot on both"); total = 2 * mn; }
   l1 = NormLotRaw(total / 2.0, InpMaxLot);
   l2 = NormLotRaw(total / 2.0, InpMaxLot);
  }

//+------------------------------------------------------------------+
//| Execute brain orders                                             |
//+------------------------------------------------------------------+
void Execute()
  {
   if(!gFresh)
     {
      if(InpCancelOnStale) DeletePend("T", "", "brain offline");
      return;
     }
   if(gCloseR && CountStrat("R") > 0) CloseStrat("R", "", "brain: market " + gMode + " (range trades closed)");
   if(gCloseTP) DeletePend("T", "", "brain: mode " + gMode);
   if(gCloseG && InpGridCloseOnTrend && GridCount() > 0) CloseGrid("brain: grid timeframe turned TREND");
   string why;
   bool ok = RiskOK(why);
   gSeedState = why;
   // remove trend pendings whose side has no order in the file any more
   for(int s = 0; s < 2; s++)
     {
      string side = s == 0 ? "BUY" : "SELL";
      bool listed = false;
      for(int k = 0; k < ArraySize(gOrd); k++) if(gOrd[k].strat == "T" && gOrd[k].side == side) listed = true;
      if(!listed && PendCount("T", side) > 0) DeletePend("T", side, "no longer in brain orders");
     }
   if(!ok) { DeletePend("T", "", why); return; }
   ExecuteGrid();

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   for(int k = 0; k < ArraySize(gOrd); k++)
     {
      BOrder o = gOrd[k];
      bool isBuy = (o.side == "BUY");
      if((isBuy && (!InpUseBuys || !gBuyOK)) || (!isBuy && (!InpUseSells || !gSellOK))) continue;
      if((o.strat == "T" && !InpTradeTrend) || (o.strat == "R" && !InpTradeRange)) continue;
      if(o.valid > 0 && (long)TimeCurrent() > o.valid) continue;
      if(!SeedTimeOK(isBuy, TimeCurrent())) continue;
      if(GVX("ID_" + o.id)) continue;                                   // already executed
      double sld = MathAbs(o.price - o.sl);
      if(sld <= 0) continue;
      if(InpMaxSpreadR > 0 && (ask - bid) > InpMaxSpreadR * sld) { Print("Skip ", o.id, ": spread too high"); continue; }
      ulong t1, t2;
      if(o.strat == "T")
        {
         if(FindPos("T", o.side, t1, t2) > 0) continue;                   // one trend trade per side
         if(isBuy ? o.price <= ask + lvl : o.price >= bid - lvl) continue; // price already beyond: no chase
         DeletePend("T", o.side, "new brain order " + o.id);
         double l1, l2; Lots(InpRiskTrendPct, sld, l1, l2);
         if(l1 <= 0) continue;
         bool a = SendPending(isBuy, l1, o.price, o.sl, o.tp1, InpComment + Tag("T", o.side, 1));
         bool b = SendPending(isBuy, l2, o.price, o.sl, 0, InpComment + Tag("T", o.side, 2));
         if(a || b)
           {
            GVS("ID_" + o.id, (double)o.valid); GVS("TVALID_" + o.side, (double)o.valid);
            gLastSignal = StringFormat("TREND %s stop %s SL %s TP1 %s lots %.2f+%.2f", o.side, DoubleToString(o.price, _Digits),
                                       DoubleToString(o.sl, _Digits), DoubleToString(o.tp1, _Digits), l1, l2);
            Print("AI order placed: ", gLastSignal, " | ", o.id);
           }
        }
      else if(o.strat == "R")
        {
         if(CountStrat("R") > 0) continue;                                // one range trade at a time
         double e = isBuy ? ask : bid;
         double sl = o.sl, R = MathAbs(e - sl);
         if(isBuy ? (sl >= bid - lvl || o.tp1 <= e) : (sl <= ask + lvl || o.tp1 >= e)) { GVS("ID_" + o.id, 1); continue; }
         double l1, l2; Lots(InpRiskRangePct, R, l1, l2);
         if(l1 <= 0) continue;
         bool a = SendMarket(isBuy, l1, sl, o.tp1, InpComment + Tag("R", o.side, 1));
         bool b = SendMarket(isBuy, l2, sl, o.tp2, InpComment + Tag("R", o.side, 2));
         GVS("ID_" + o.id, (double)o.valid);
         if(a || b)
           {
            gLastSignal = StringFormat("RANGE %s @ %s SL %s TP1 %s TP2 %s lots %.2f+%.2f", o.side, DoubleToString(e, _Digits),
                                       DoubleToString(sl, _Digits), DoubleToString(o.tp1, _Digits), DoubleToString(o.tp2, _Digits), l1, l2);
            Print("AI order placed: ", gLastSignal, " | ", o.id);
            SigArrow(isBuy, TimeCurrent(), e);
           }
        }
     }
  }


//+------------------------------------------------------------------+
//| GRID basket (RANGE market) - LINEAR lots, gap/TP/last SL in ATR  |
//+------------------------------------------------------------------+
// info about the open grid basket: side +1/-1, stages, last entry, average price, total lots
int GridInfo(int &side, double &lastPx, double &avg, double &lotSum)
  {
   side = 0; lastPx = 0; avg = 0; lotSum = 0;
   int n = 0, best = 0; double pv = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      string c = PositionGetString(POSITION_COMMENT);
      int p = StringFind(c, " G");
      if(p < 0) continue;
      int stg = (int)StringToInteger(StringSubstr(c, p + 3));
      double op = PositionGetDouble(POSITION_PRICE_OPEN), v = PositionGetDouble(POSITION_VOLUME);
      side = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      n++; pv += op * v; lotSum += v;
      if(stg >= best) { best = stg; lastPx = op; }
     }
   if(lotSum > 0) avg = pv / lotSum;
   return n;
  }

int GridCount() { int s; double a, b, c; return GridInfo(s, a, b, c); }

void CloseGrid(string why)
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      if(StringFind(PositionGetString(POSITION_COMMENT), " G") < 0) continue;
      if(ClosePos(tk)) n++;
     }
   if(n > 0) Print("GRID basket closed (", n, " positions): ", why);
  }

double GridLotMult(int stage) { return GVG("G_L" + IntegerToString(stage)); }

void ExecuteGrid()
  {
   if(!InpTradeGrid || ArraySize(gGrid) == 0) return;
   if(GridCount() > 0) { gGridState = "basket open - new seed ignored"; return; }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   for(int k = 0; k < ArraySize(gGrid); k++)
     {
      GOrder g = gGrid[k];
      bool isBuy = (g.side == "BUY");
      if((isBuy && !InpUseBuys) || (!isBuy && !InpUseSells)) continue;
      if(g.valid > 0 && (long)TimeCurrent() > g.valid) continue;
      if(GVX("ID_" + g.id)) continue;
      if(!SeedTimeOK(isBuy, TimeCurrent())) continue;
      if(g.gap <= 0 || g.sld <= 0 || tv <= 0 || ts <= 0) continue;
      if(InpMaxSpreadR > 0 && (ask - bid) > InpMaxSpreadR * g.gap) { gGridState = "spread too high for grid"; continue; }
      string ls[]; int nl = StringSplit(g.lots, ';', ls);
      int N = MathMin(MathMin(g.stages, InpGridMaxStages), MathMin(nl, 8));
      if(N < 1) continue;
      // worst case = all N stages filled, then last-stage SL hit
      double units = 0;
      for(int i = 1; i <= N; i++) units += StringToDouble(ls[i - 1]) * ((N - i) * g.gap + g.sld);
      double lossPerLot = units / ts * tv;
      double mult = InpUseBrainRisk ? gRisk : 1.0;
      if(lossPerLot <= 0 || mult <= 0) continue;
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      double base = eq * InpGridWorstPct / 100.0 * mult / lossPerLot;
      double baseN = NormLotRaw(MathMax(base, mn), InpMaxLot);
      double realPct = baseN * lossPerLot / eq * 100.0;
      if(realPct > 3.0 * InpGridWorstPct)
        { gGridState = StringFormat("account too small: min lot worst case %.1f%% > %.1f%%", realPct, 3.0 * InpGridWorstPct); GVS("ID_" + g.id, 1); continue; }
      double e = isBuy ? ask : bid;
      double tp1 = g.tp1;
      if(isBuy ? tp1 <= e : tp1 >= e) tp1 = e + (isBuy ? 1 : -1) * g.tpd;   // price already past the mean
      double l1 = NormLotRaw(baseN * StringToDouble(ls[0]), InpMaxLot);
      GVS("ID_" + g.id, (double)g.valid);
      if(!SendMarket(isBuy, l1, 0, tp1, InpComment + Tag("G", g.side, 1))) { gGridState = "seed order failed"; continue; }
      GVS("G_N", N); GVS("G_GAP", g.gap); GVS("G_TPD", g.tpd); GVS("G_SLD", g.sld); GVS("G_TP1", tp1); GVS("G_BASE", baseN);
      for(int i = 1; i <= N; i++) GVS("G_L" + IntegerToString(i), StringToDouble(ls[i - 1]));
      gLastSignal = StringFormat("GRID %s seed @ %s TP %s | base %.2f | worst %.1f%% | gap %s", g.side, DoubleToString(e, _Digits),
                                 DoubleToString(tp1, _Digits), baseN, realPct, DoubleToString(g.gap, _Digits));
      gGridState = "basket started";
      Print("AI grid seed: ", gLastSignal, " | ", g.id);
      SigArrow(isBuy, TimeCurrent(), e);
      return;
     }
  }

void ManageGrid()
  {
   int s; double lastPx, avg, lots;
   int n = GridInfo(s, lastPx, avg, lots);
   if(n == 0) { if(GVG("G_N") > 0) GVS("G_N", 0); return; }
   int N = (int)GVG("G_N");
   double gap = GVG("G_GAP"), tpd = GVG("G_TPD"), sld = GVG("G_SLD"), base = GVG("G_BASE");
   if(N <= 0 || gap <= 0) { gGridState = "basket open but settings lost - manage manually"; return; }
   bool isBuy = s == 1;
   string side = isBuy ? "BUY" : "SELL";
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double px = isBuy ? ask : bid;                       // price we would add at
   // add next stage when price moved one gap against the last entry
   if(n < N && (isBuy ? px <= lastPx - gap : px >= lastPx + gap))
     {
      double l = NormLotRaw(base * GridLotMult(n + 1), InpMaxLot);
      if(SendMarket(isBuy, l, 0, 0, InpComment + Tag("G", side, n + 1)))
        { Print("GRID stage ", n + 1, "/", N, " added @ ", DoubleToString(px, _Digits), " lot ", DoubleToString(l, 2)); n = GridInfo(s, lastPx, avg, lots); }
     }
   double tp = (n == 1) ? GVG("G_TP1") : avg + s * tpd;
   double sl = (n >= N) ? lastPx - s * sld : 0;
   // virtual safety (if the broker TP/SL could not be set)
   double exitPx = isBuy ? bid : ask;
   if(isBuy ? exitPx >= tp : exitPx <= tp) { CloseGrid("basket TP"); return; }
   if(sl > 0 && (isBuy ? exitPx <= sl : exitPx >= sl)) { CloseGrid("last-stage SL"); return; }
   tp = NormalizeDouble(tp, _Digits); sl = NormalizeDouble(sl, _Digits);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos() || StringFind(PositionGetString(POSITION_COMMENT), " G") < 0) continue;
      double ctp = PositionGetDouble(POSITION_TP), csl = PositionGetDouble(POSITION_SL);
      if((MathAbs(ctp - tp) > _Point * 0.5 || MathAbs(csl - sl) > _Point * 0.5) && TimeLocal() - gGridModT >= 5) trade.PositionModify(tk, sl, tp);
     }
   if(TimeLocal() - gGridModT >= 5) gGridModT = TimeLocal();
   gGridState = StringFormat("%s basket %d/%d | avg %s | TP %s | SL %s | lots %.2f", side, n, N, DoubleToString(avg, _Digits),
                             DoubleToString(tp, _Digits), sl > 0 ? DoubleToString(sl, _Digits) : "after stage " + IntegerToString(N), lots);
  }

//+------------------------------------------------------------------+
//| Journal agent - every closed deal to Common\Files                |
//+------------------------------------------------------------------+
void Journal()
  {
   if(!InpJournal) return;
   static datetime last = 0;
   if(TimeCurrent() - last < 30) return;
   last = TimeCurrent();
   if(!HistorySelect(gStatFrom, TimeCurrent() + 60)) return;
   double lastTk = GVG("JRN_LAST");
   ulong  outs[]; long pids[];
   for(int i = 0; i < HistoryDealsTotal(); i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || (double)d <= lastTk) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != gMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      int k = ArraySize(outs); ArrayResize(outs, k + 1); ArrayResize(pids, k + 1);
      outs[k] = d; pids[k] = HistoryDealGetInteger(d, DEAL_POSITION_ID);
     }
   if(ArraySize(outs) == 0) return;
   // read the closing deals first (HistorySelectByPosition replaces the selection)
   int m = ArraySize(outs);
   string lineA[]; ArrayResize(lineA, m);
   double maxTk = lastTk;
   for(int k = 0; k < m; k++)
     {
      ulong d = outs[k];
      lineA[k] = StringFormat("%s,%s,%s,%.2f,%.5f,%.2f", TimeToString((datetime)HistoryDealGetInteger(d, DEAL_TIME), TIME_DATE | TIME_MINUTES), _Symbol,
                              (ENUM_DEAL_TYPE)HistoryDealGetInteger(d, DEAL_TYPE) == DEAL_TYPE_SELL ? "BUY" : "SELL",
                              HistoryDealGetDouble(d, DEAL_VOLUME), HistoryDealGetDouble(d, DEAL_PRICE),
                              HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION));
      if((double)d > maxTk) maxTk = (double)d;
     }
   string fn = InpJournalFile + "_" + _Symbol + ".csv";
   bool isNew = !FileIsExist(fn, FILE_COMMON);
   int h = FileOpen(fn, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);
   if(isNew) FileWriteString(h, "close_time,symbol,side,volume,exit_price,profit,strategy_tag,entry_time,entry_price,mode_now,agents_now\r\n");
   for(int k = 0; k < m; k++)
     {
      string tag = "-", et = "-"; double ep = 0;
      if(HistorySelectByPosition(pids[k]))
         for(int j = 0; j < HistoryDealsTotal(); j++)
           {
            ulong d = HistoryDealGetTicket(j);
            if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
            string c = HistoryDealGetString(d, DEAL_COMMENT);
            tag = StringLen(c) > StringLen(InpComment) ? StringSubstr(c, StringLen(InpComment) + 1) : c;
            et = TimeToString((datetime)HistoryDealGetInteger(d, DEAL_TIME), TIME_DATE | TIME_MINUTES);
            ep = HistoryDealGetDouble(d, DEAL_PRICE);
            break;
           }
      string ag = gAgents; StringReplace(ag, ",", ";");
      FileWriteString(h, lineA[k] + StringFormat(",%s,%s,%.5f,%s,%s\r\n", tag, et, ep, gMode, ag));
     }
   FileClose(h);
   GVS("JRN_LAST", maxTk);
  }

//+------------------------------------------------------------------+
//| Manage open trades                                               |
//+------------------------------------------------------------------+
void ModSL(ulong tk, double ns, string why)
  {
   if(!PositionSelectByTicket(tk)) return;
   bool isBuy = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double cs = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   ns = NormalizeDouble(ns, _Digits);
   if(isBuy ? ns <= cs + _Point * 0.5 : (cs > 0 && ns >= cs - _Point * 0.5)) return;   // tighten only
   if(isBuy ? ns > bid - lvl : ns < ask + lvl) { ClosePos(tk); Print("Closed at ", why, " (level passed)"); return; }
   if(trade.PositionModify(tk, ns, tp)) Print(why, ": SL -> ", DoubleToString(ns, _Digits));
  }

void Manage()
  {
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   string st[2] = {"T", "R"};
   for(int a = 0; a < 2; a++)
      for(int s = 0; s < 2; s++)
        {
         string side = s == 0 ? "BUY" : "SELL";
         bool isBuy = (s == 0);
         ulong t1, t2;
         if(FindPos(st[a], side, t1, t2) == 0) continue;
         // break-even on pos2 once pos1 hit TP1
         if(t1 == 0 && t2 != 0 && PositionSelectByTicket(t2))
           {
            double op = PositionGetDouble(POSITION_PRICE_OPEN);
            double px = isBuy ? bid : ask;
            if(isBuy ? px > op : px < op) ModSL(t2, op, st[a] + " break-even after TP1");
            // trend runner trail (from brain, tightening only)
            if(st[a] == "T")
              {
               double tr = isBuy ? gTrailBuy : gTrailSell;
               if(tr > 0) ModSL(t2, tr, "T runner trail");
              }
           }
        }
   ManageGrid();
   // range time stop
   if(InpRangeHoldMin > 0)
      for(int i = PositionsTotal() - 1; i >= 0; i--)
        {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || !MyPos()) continue;
         if(StringFind(PositionGetString(POSITION_COMMENT), " R") < 0) continue;
         if(TimeCurrent() - (datetime)PositionGetInteger(POSITION_TIME) >= InpRangeHoldMin * 60) { ClosePos(tk); Print("Range time stop"); }
        }
   // trend reverse: both sides open -> close the older side
   if(InpTrendReverse)
     {
      ulong b1, b2, s1, s2;
      if(FindPos("T", "BUY", b1, b2) > 0 && FindPos("T", "SELL", s1, s2) > 0)
        {
         ulong bt = b1 ? b1 : b2, stt = s1 ? s1 : s2;
         datetime tb = PositionSelectByTicket(bt) ? (datetime)PositionGetInteger(POSITION_TIME) : 0;
         datetime ts = PositionSelectByTicket(stt) ? (datetime)PositionGetInteger(POSITION_TIME) : 0;
         CloseStrat("T", tb < ts ? "BUY" : "SELL", "opposite trend trade (reverse)");
        }
     }
   // expired trend pendings
   for(int s = 0; s < 2; s++)
     {
      string side = s == 0 ? "BUY" : "SELL";
      double v = GVG("TVALID_" + side);
      if(v > 0 && (long)TimeCurrent() > (long)v && PendCount("T", side) > 0) { DeletePend("T", side, "order expired"); GVS("TVALID_" + side, 0); }
     }
  }

//+------------------------------------------------------------------+
//| Stats + lines + dashboard                                        |
//+------------------------------------------------------------------+
void UpdateStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < 30) return;
   last = TimeCurrent();
   if(!HistorySelect(gStatFrom, TimeCurrent() + 60)) return;
   gDeals = 0; gWinsD = 0; gNet = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != gMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      gDeals++; gNet += p; if(p > 0) gWinsD++;
     }
  }

void DrawLines()
  {
   if(!gDraw) return;
   string st[2] = {"T", "R"};
   for(int a = 0; a < 2; a++)
      for(int s = 0; s < 2; s++)
        {
         string side = s == 0 ? "BUY" : "SELL", k = st[a] + side;
         ulong t1, t2; double tp = 0, sl = 0, op = 0;
         if(FindPos(st[a], side, t1, t2) > 0)
           {
            ulong t = t1 ? t1 : t2;
            if(PositionSelectByTicket(t)) { op = PositionGetDouble(POSITION_PRICE_OPEN); sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
            if(t2 && PositionSelectByTicket(t2) && PositionGetDouble(POSITION_TP) > 0) tp = PositionGetDouble(POSITION_TP);
           }
         color tc = st[a] == "R" ? InpRangeClr : (s == 0 ? InpBuyTPClr : InpSellTPClr);
         HL(k + "_TP", tp, tc, 4, STYLE_SOLID, k + " TP");
         HL(k + "_BE", op, InpBEClr, 3, STYLE_SOLID, k + " entry / BE");
         HL(k + "_SL", sl, clrRed, 2, STYLE_SOLID, k + " SL");
        }
   DrawGridLines();
  }

void DrawGridLines()
  {
   int s; double lastPx, avg, lots;
   int n = GridInfo(s, lastPx, avg, lots);
   double tp = 0, sl = 0, nx = 0;
   if(n > 0)
     {
      int N = (int)GVG("G_N");
      tp = (n == 1) ? GVG("G_TP1") : avg + s * GVG("G_TPD");
      if(n >= N) sl = lastPx - s * GVG("G_SLD"); else nx = lastPx - s * GVG("G_GAP");
     }
   HL("G_TP", tp, s == 1 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, "GRID basket TP");
   HL("G_AVG", n > 1 ? avg : 0, InpBEClr, 3, STYLE_SOLID, "GRID average (BE)");
   HL("G_NEXT", nx, InpRangeClr, 1, STYLE_DASH, "GRID next stage");
   HL("G_SL", sl, clrRed, 3, STYLE_SOLID, "GRID last-stage SL");
  }

void DrawDashboard()
  {
   if(!InpShowDash) return;
   static datetime last = 0;
   if(TimeLocal() == last) return;
   last = TimeLocal();
   DashBG(16, 700);
   Lbl(0, StringFormat("SRK AI EXECUTOR v2  |  %s  |  magic %I64d  |  trades what the VPS brain decides", _Symbol, gMagic), clrGold);
   Lbl(1, "Brain: " + gBrainState, gFresh ? clrAqua : clrOrange);
   color mc = StringFind(gMode, "TREND") >= 0 ? clrLime : (gMode == "RANGE" ? clrAqua : clrSilver);
   Lbl(2, StringFormat("Mode %s | buy %s sell %s | risk %.2fx", gMode, gBuyOK ? "ON" : "off", gSellOK ? "ON" : "off", gRisk), mc);
   Lbl(3, StringFormat("%.88s", gNote), clrWhite);
   string os = "";
   for(int k = 0; k < ArraySize(gOrd); k++)
      os += StringFormat("%s %s %s @%s  ", gOrd[k].strat == "T" ? "TREND" : "RANGE", gOrd[k].side, gOrd[k].type, DoubleToString(gOrd[k].price, _Digits));
   for(int k = 0; k < ArraySize(gGrid); k++)
      os += StringFormat("GRID %s seed  ", gGrid[k].side);
   Lbl(4, "Brain orders: " + (os == "" ? "none" : os), os == "" ? clrSilver : clrYellow);
   string ps = "";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !MyPos()) continue;
      string c = PositionGetString(POSITION_COMMENT);
      ps += StringFormat("%s P/L %.2f  ", StringSubstr(c, StringLen(InpComment)), PositionGetDouble(POSITION_PROFIT));
     }
   Lbl(5, "Open: " + (ps == "" ? "none" : ps), ps == "" ? clrSilver : clrLime);
   Lbl(6, StringFormat("Pending trend stops: buy %d  sell %d", PendCount("T", "BUY"), PendCount("T", "SELL")), clrSilver);
   Lbl(7, StringFormat("Closed deals %d | win %.0f%% | net %.2f", gDeals, gDeals > 0 ? 100.0 * gWinsD / gDeals : 0, gNet), clrAqua);
   Lbl(8, StringFormat("Risk: %s | trend %.2f%% range %.2f%% | daily stop %s | DD lock %s", gSeedState, InpRiskTrendPct, InpRiskRangePct,
       gDayStop ? "ACTIVE" : "ok", gDDLock ? "LOCKED" : "ok"), (gDayStop || gDDLock) ? clrOrange : clrSilver);
   Lbl(9, "Last: " + gLastSignal, clrSilver);
   Lbl(10, StringFormat("Agents: %.96s", gAgents), clrWhite);
   Lbl(11, "Grid: " + gGridState + StringFormat(" | worst %.1f%% eq | max %d stages | journal %s", InpGridWorstPct, InpGridMaxStages, InpJournal ? "ON" : "off"),
       GridCount() > 0 ? clrAqua : clrSilver);
   DashCommonRows(12);
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   DetectSymbol();
   PFX     = "SRKAI_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKAI_" + _Symbol + "_" + IntegerToString(gMagic) + "_";
   if(gTester) Print("SRK AI Executor is for LIVE / DEMO trading only (the brain file is written by the VPS script in real time).");
   trade.SetExpertMagicNumber(gMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   gPeak = MathMax(GVG("PEAK"), AccountInfoDouble(ACCOUNT_EQUITY));
   gDDLock = GVG("DDLOCK") > 0.5;
   if(InpResetDDLock) { gDDLock = false; GVS("DDLOCK", 0); gPeak = AccountInfoDouble(ACCOUNT_EQUITY); GVS("PEAK", gPeak); Print("Drawdown lock reset"); }
   gStatFrom = TimeCurrent() - 30 * 86400;
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   EventSetTimer(1);
   ReadBrain();
   Print("SRK AI Executor started | ", _Symbol, " | magic ", gMagic, " | brain file Common\\Files\\", InpOrdersFile, " | ", gBrainState);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
  }

void Cycle()
  {
   datetime now = TimeCurrent();
   if(InpUseNews && !gTester && now - gLastNewsLoad > 3600) LoadNewsLive();
   if(InpUseNews) UpdateNews(now);
   UpdateRisk();
   if(TimeLocal() - gLastRead >= MathMax(2, InpReadSec)) { gLastRead = TimeLocal(); ReadBrain(); Execute(); }
   Manage();
   UpdateStats();
   Journal();
   DrawLines();
   DrawDashboard();
  }

void OnTimer() { Cycle(); }
void OnTick()  { Cycle(); }
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//|                                   SRK_ADX_Volatility_EA.mq5      |
//|  Trend bot for XAUUSD + BTCUSD: trades ONLY when                  |
//|   - ADX (Wilder 14) >= 20 and rising (vs 3 bars ago)              |
//|   - Choppiness (14) <= 50  (market not choppy)                    |
//|   - ATR (14) >= 1.0 x its 240-bar median (volatility awake)       |
//|   - direction = +DI / -DI, confirmed by trend filter:             |
//|     BUY  close > EMA60 > EMA240,  SELL close < EMA60 < EMA240     |
//|  Entry at market on the new candle, SL 1.5 ATR, TP 2R,            |
//|  time exit after 30 candles. One trade at a time.                 |
//|  Tested H4 walk-forward Oct 2025 - Dec 2026 (Twelve Data):        |
//|   gold +0.41R/trade PF 1.87 (38), BTC +0.40R PF 1.85 (48),        |
//|   both halves profitable. M1 version tested and REJECTED.         |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.01"
#property description "SRK ADX Volatility EA: ADX + Choppiness + ATR volatility trend bot (H4 default). Standard add-ons included."

#include <Trade\Trade.mqh>

enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };

input group "===== Strategy (tested defaults) ====="
input ENUM_TIMEFRAMES InpTF  = PERIOD_H4; // Timeframe (H4 tested best; H1 also robust)
input int    InpADXPeriod    = 14;    // ADX period (Wilder)
input double InpADXMin       = 20;    // ADX minimum
input int    InpADXRiseBars  = 3;     // ADX must be higher than N candles ago (0 = off)
input int    InpChopPeriod   = 14;    // Choppiness period
input double InpChopMax      = 50;    // Choppiness maximum (higher = choppy -> no trade)
input int    InpATRPeriod    = 14;    // ATR period
input int    InpATRMedianBars= 240;   // ATR median lookback (candles)
input double InpVolMult      = 1.0;   // ATR must be >= this x median (volatility filter)
input bool   InpUseTrendFilter = true; // Trend filter EMA fast > slow (tested: needed)
input int    InpEMAFast      = 60;    // Trend filter fast EMA
input int    InpEMASlow      = 240;   // Trend filter slow EMA
input double InpSLATR        = 1.5;   // Stop loss (x ATR)
input double InpTPR          = 2.0;   // Take profit (x risk, R)
input int    InpMaxHoldBars  = 30;    // Time exit after N candles (0 = off)
input double InpBEAtR        = 0;     // Move SL to break-even at this R (0 = off, untested)
input bool   InpUseBuys      = true;  // Allow buys
input bool   InpUseSells     = true;  // Allow sells

input group "===== Risk ====="
input ENUM_LOTMODE InpLotMode = LOT_RISK; // Lot mode
input double InpRiskPct      = 0.5;   // Risk % of balance per trade (LOT_RISK)
input double InpFixedLot     = 0.01;  // Fixed lot (LOT_FIXED)
input double InpMaxLot       = 10.0;  // Max lot
input double InpMaxSpreadR   = 0.25;  // Skip if spread > this x SL distance
input double InpEquityStopPct= 0;     // Close all + stop if equity drawdown >= % (0 = off)

input group "===== General ====="
input long   InpMagicBase = 2026121700; // Magic base (gold = base, BTC = base + 1, others = base + 2)
input string InpComment   = "SRKADX";   // Order comment
input int    InpSlippage  = 50;         // Max slippage (points)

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
//| SRK ADX Volatility strategy                                      |
//+------------------------------------------------------------------+
int    hADX = INVALID_HANDLE, hATR = INVALID_HANDLE, hEF = INVALID_HANDLE, hES = INVALID_HANDLE;
bool   gIsGold = false, gIsBTC = false, gStopped = false;
double gPeakEq = 0;
// last evaluated conditions (for the dashboard)
double cADX = 0, cADXOld = 0, cPDI = 0, cMDI = 0, cChop = 0, cATR = 0, cATRMed = 0, cEF = 0, cES = 0, cClose = 0;
bool   okADX = false, okRise = false, okChop = false, okVol = false, okTrend = false;
int    cDir = 0;
string gState = "waiting for first closed candle";
int    gDeals = 0, gWins = 0; double gNet = 0;

double Buf(int h, int buffer, int shift)
  {
   double b[];
   if(CopyBuffer(h, buffer, shift, 1, b) != 1) return EMPTY_VALUE;
   return b[0];
  }

double ChopAt(int shift, int n)
  {
   double sumTR = 0, hh = -DBL_MAX, ll = DBL_MAX;
   for(int i = shift; i < shift + n; i++)
     {
      double h = H(i), l = L(i), pc = C(i + 1);
      sumTR += MathMax(h, pc) - MathMin(l, pc);
      hh = MathMax(hh, h); ll = MathMin(ll, l);
     }
   if(hh - ll <= 0 || sumTR <= 0) return 100;
   return 100.0 * MathLog10(sumTR / (hh - ll)) / MathLog10(n);
  }

double ATRMedian(int shift, int n)
  {
   double b[];
   int got = CopyBuffer(hATR, 0, shift, n, b);
   if(got < 20) return EMPTY_VALUE;
   ArraySort(b);
   return (got % 2 == 1) ? b[got / 2] : (b[got / 2 - 1] + b[got / 2]) / 2.0;
  }

// evaluate all conditions on the last CLOSED candle; returns +1 buy, -1 sell, 0 none
int Evaluate()
  {
   cADX = Buf(hADX, 0, 1); cPDI = Buf(hADX, 1, 1); cMDI = Buf(hADX, 2, 1);
   cADXOld = InpADXRiseBars > 0 ? Buf(hADX, 0, 1 + InpADXRiseBars) : 0;
   cATR = Buf(hATR, 0, 1); cATRMed = ATRMedian(1, InpATRMedianBars);
   cEF = Buf(hEF, 0, 1); cES = Buf(hES, 0, 1); cClose = C(1);
   if(cADX == EMPTY_VALUE || cATR == EMPTY_VALUE || cATRMed == EMPTY_VALUE || cEF == EMPTY_VALUE || cES == EMPTY_VALUE)
     { gState = "indicators loading (need more history)"; return 0; }
   cChop = ChopAt(1, InpChopPeriod);
   okADX  = cADX >= InpADXMin;
   okRise = InpADXRiseBars <= 0 || cADX > cADXOld;
   okChop = cChop <= InpChopMax;
   okVol  = cATR >= InpVolMult * cATRMed;
   cDir   = cPDI > cMDI ? 1 : (cMDI > cPDI ? -1 : 0);
   okTrend = !InpUseTrendFilter || (cDir == 1 && cClose > cEF && cEF > cES) || (cDir == -1 && cClose < cEF && cEF < cES);
   if(okADX && okRise && okChop && okVol && okTrend && cDir != 0) return cDir;
   return 0;
  }

int  OpenCount(int &dir, ulong &tk)
  {
   int n = 0; dir = 0; tk = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      n++; tk = t; dir = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
     }
   return n;
  }

double CalcLot(double slDist)
  {
   if(InpLotMode == LOT_FIXED) return NormLotRaw(InpFixedLot, InpMaxLot);
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0 || ts <= 0 || slDist <= 0) return 0;
   double lot = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 / (slDist / ts * tv);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(lot < mn) { Print("Risk lot ", DoubleToString(lot, 3), " below min lot - using min lot (risk is higher than ", InpRiskPct, "%)"); lot = mn; }
   return NormLotRaw(lot, InpMaxLot);
  }

void TryEntry(int sig)
  {
   if(sig == 0) return;
   bool isBuy = sig > 0;
   if((isBuy && !InpUseBuys) || (!isBuy && !InpUseSells)) { gState = "signal but side disabled"; return; }
   string why;
   if(!SeedAllowedCommon(TimeCurrent(), why)) { gSeedState = why; gState = "signal blocked: " + why; return; }
   if(!SeedTimeOK(isBuy, TimeCurrent())) { gState = "signal outside time window"; return; }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double R = InpSLATR * cATR;
   if(InpMaxSpreadR > 0 && (ask - bid) > InpMaxSpreadR * R) { gState = "signal skipped: spread too high"; return; }
   double e = isBuy ? ask : bid, sl = e - (isBuy ? 1 : -1) * R, tp = e + (isBuy ? 1 : -1) * InpTPR * R;
   double lot = CalcLot(R);
   if(lot <= 0) { gState = "lot calculation failed"; return; }
   if(SendMarket(isBuy, lot, sl, tp, InpComment))
     {
      gLastSignal = StringFormat("%s %.2f @ %s SL %s TP %s | ADX %.1f CHOP %.1f ATR %.2fx", isBuy ? "BUY" : "SELL", lot, DoubleToString(e, _Digits),
                                 DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), cADX, cChop, cATR / cATRMed);
      Print("SRK ADX entry: ", gLastSignal);
      SigArrow(isBuy, TimeCurrent(), e);
      gState = "trade opened";
     }
  }

void Manage()
  {
   if(PositionsTotal() == 0) return;                  // fast exit on most ticks
   int dir; ulong tk;
   if(OpenCount(dir, tk) == 0 || !PositionSelectByTicket(tk)) return;
   datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
   if(InpMaxHoldBars > 0)
     {
      int bars = iBarShift(_Symbol, InpTF, ot, false);
      if(bars >= InpMaxHoldBars) { if(ClosePos(tk)) Print("Time exit after ", bars, " candles"); return; }
     }
   if(InpBEAtR > 0)
     {
      double op = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double R = MathAbs(tp - op) / MathMax(InpTPR, 0.01);
      double px = dir > 0 ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      bool beDone = dir > 0 ? sl >= op : (sl > 0 && sl <= op);
      if(!beDone && R > 0 && dir * (px - op) >= InpBEAtR * R) trade.PositionModify(tk, NormalizeDouble(op, _Digits), tp);
     }
  }

void EquityGuard()
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq > gPeakEq) gPeakEq = eq;
   if(InpEquityStopPct > 0 && !gStopped && gPeakEq > 0 && eq <= gPeakEq * (1 - InpEquityStopPct / 100.0))
     {
      int dir; ulong tk;
      if(OpenCount(dir, tk) > 0) ClosePos(tk);
      gStopped = true; Print("EQUITY STOP hit - EA stopped (re-attach to restart)");
     }
  }

void UpdateStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < (gTester ? 3600 : 30)) return;
   last = TimeCurrent();
   if(!HistorySelect(TimeCurrent() - 90 * 86400, TimeCurrent() + 60)) return;
   gDeals = 0; gWins = 0; gNet = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetInteger(d, DEAL_MAGIC) != gMagic || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      ENUM_DEAL_ENTRY en = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
      if(en != DEAL_ENTRY_OUT && en != DEAL_ENTRY_OUT_BY) continue;
      double p = HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
      gDeals++; gNet += p; if(p > 0) gWins++;
     }
  }

void DrawLines()
  {
   if(!gDraw) return;
   int dir; ulong tk; double tp = 0, sl = 0, op = 0;
   if(OpenCount(dir, tk) > 0 && PositionSelectByTicket(tk))
     { op = PositionGetDouble(POSITION_PRICE_OPEN); sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
   HL("TP", tp, dir > 0 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, "TP");
   HL("BE", op, InpBEClr, 3, STYLE_SOLID, "Entry / BE");
   HL("SL", sl, clrRed, 3, STYLE_SOLID, "SL");
  }

string Tick(bool ok) { return ok ? "OK" : "--"; }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;                 // tester without visual mode: no dashboard (speed)
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1)) return;        // tester visual: redraw once per simulated minute
   last = now;
   DashBG(14, 640);
   Lbl(0, StringFormat("SRK ADX VOLATILITY EA  |  %s %s  |  magic %I64d", _Symbol, EnumToString(InpTF), gMagic), clrGold);
   Lbl(1, StringFormat("[%s] ADX %.1f >= %.0f    [%s] rising (was %.1f)    [%s] CHOP %.1f <= %.0f", Tick(okADX), cADX, InpADXMin,
       Tick(okRise), cADXOld, Tick(okChop), cChop, InpChopMax), (okADX && okRise && okChop) ? clrLime : clrSilver);
   Lbl(2, StringFormat("[%s] Volatility ATR %.2f = %.2fx median (need %.1fx)", Tick(okVol), cATR, cATRMed > 0 ? cATR / cATRMed : 0, InpVolMult), okVol ? clrLime : clrSilver);
   Lbl(3, StringFormat("[%s] Direction %s (+DI %.1f / -DI %.1f) | trend filter EMA%d %.2f / EMA%d %.2f", Tick(okTrend && cDir != 0),
       cDir > 0 ? "BUY" : (cDir < 0 ? "SELL" : "flat"), cPDI, cMDI, InpEMAFast, cEF, InpEMASlow, cES), okTrend ? clrLime : clrSilver);
   bool all = okADX && okRise && okChop && okVol && okTrend && cDir != 0;
   Lbl(4, all ? "ALL CONDITIONS MET - " + (cDir > 0 ? "BUY" : "SELL") + " on new candle" : "Market: no trade (not all conditions met)", all ? clrAqua : clrOrange);
   int dir; ulong tk; string ps = "none";
   if(OpenCount(dir, tk) > 0 && PositionSelectByTicket(tk))
      ps = StringFormat("%s %.2f lot | P/L %.2f | %d candles", dir > 0 ? "BUY" : "SELL", PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PROFIT),
                        iBarShift(_Symbol, InpTF, (datetime)PositionGetInteger(POSITION_TIME), false));
   Lbl(5, "Position: " + ps, ps == "none" ? clrSilver : clrLime);
   Lbl(6, StringFormat("Risk %s | SL %.1f ATR | TP %.1fR | time exit %d | equity stop %s", InpLotMode == LOT_RISK ? DoubleToString(InpRiskPct, 2) + "%" : "fixed " + DoubleToString(InpFixedLot, 2),
       InpSLATR, InpTPR, InpMaxHoldBars, gStopped ? "STOPPED" : (InpEquityStopPct > 0 ? DoubleToString(InpEquityStopPct, 0) + "%" : "off")), gStopped ? clrRed : clrSilver);
   Lbl(7, StringFormat("Closed 90d: %d | win %.0f%% | net %.2f", gDeals, gDeals > 0 ? 100.0 * gWins / gDeals : 0, gNet), clrAqua);
   Lbl(8, "State: " + gState, clrWhite);
   Lbl(9, "Last: " + gLastSignal, clrSilver);
   DashCommonRows(10);
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string s = _Symbol; StringToUpper(s);
   gIsGold = (StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0);
   gIsBTC  = (StringFind(s, "BTC") >= 0);
   gMagic  = InpMagicBase + (gIsGold ? 0 : (gIsBTC ? 1 : 2));
   PFX     = "SRKADX_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   trade.SetExpertMagicNumber(gMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hADX = iADXWilder(_Symbol, InpTF, InpADXPeriod);
   hATR = iATR(_Symbol, InpTF, InpATRPeriod);
   hEF  = iMA(_Symbol, InpTF, InpEMAFast, 0, MODE_EMA, PRICE_CLOSE);
   hES  = iMA(_Symbol, InpTF, InpEMASlow, 0, MODE_EMA, PRICE_CLOSE);
   if(hADX == INVALID_HANDLE || hATR == INVALID_HANDLE || hEF == INVALID_HANDLE || hES == INVALID_HANDLE)
     { Print("Indicator handle failed"); return INIT_FAILED; }
   if(!gIsGold && !gIsBTC) Print("Note: defaults were tested on XAUUSD and BTCUSD only.");
   if(InpTF < PERIOD_H1) Print("WARNING: timeframes below H1 were tested and lost money (spread too large vs ATR).");
   gPeakEq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   gLastBar = iTime(_Symbol, InpTF, 0);
   Evaluate();
   EventSetTimer(1);
   Print("SRK ADX Volatility EA started | ", _Symbol, " ", EnumToString(InpTF), " | magic ", gMagic);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   IndicatorRelease(hADX); IndicatorRelease(hATR); IndicatorRelease(hEF); IndicatorRelease(hES);
  }

void Cycle()
  {
   datetime now = TimeCurrent();
   if(InpUseNews && !gTester && now - gLastNewsLoad > 3600) LoadNewsLive();
   if(InpUseNews) UpdateNews(now);
   if(InpEquityStopPct > 0) EquityGuard();
   Manage();
   datetime bt = iTime(_Symbol, InpTF, 0);
   if(bt != gLastBar && bt > 0)
     {
      gLastBar = bt;
      int sig = Evaluate();
      int dir; ulong tk;
      if(gStopped) gState = "EA stopped by equity stop";
      else if(OpenCount(dir, tk) > 0) gState = "trade open - waiting for TP / SL / time exit";
      else if(sig != 0) TryEntry(sig);
      else gState = "no signal on last closed candle";
     }
   UpdateStats();
   DrawLines();
   DrawDashboard();
  }

void OnTick()  { Cycle(); }
void OnTimer() { if(!gTester) Cycle(); }

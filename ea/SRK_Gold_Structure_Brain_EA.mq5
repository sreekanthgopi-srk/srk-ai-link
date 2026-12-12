//+------------------------------------------------------------------+
//|                              SRK_Gold_Structure_Brain_EA.mq5     |
//|  NEW XAUUSD AI-agent bot: STRUCTURE BRAIN (pure price action).   |
//|  Agents:                                                         |
//|   1 Bias agent (H4): swing structure HH/HL vs LH/LL + break of   |
//|     structure (fractal swings, 3 candles each side)              |
//|   2 Swing agent (M15): last confirmed swing high / low           |
//|   3 Break agent: M15 candle CLOSES through the last swing level  |
//|     in the bias direction (first close only, each level once)    |
//|   4 Displacement agent: move from origin (40-candle extreme) to  |
//|     the break candle >= 3 x ATR (strong, not a drift)            |
//|   5 Entry agent: LIMIT order at the broken level (retest),       |
//|     valid 24 M15 candles                                         |
//|   6 Risk agent: SL beyond the move origin - 0.2 ATR, stop 0.3-5  |
//|     ATR only, TP 3R, time exit 192 M15 candles (2 days)          |
//|  Tested gold M15 / H4 bias Dec 2025 - Dec 2026: 187 trades,      |
//|  +0.37R/trade, PF 1.64, both halves +, +0.32R w/o top 2%.        |
//|  Tested and REJECTED: sweep + FVG model, M1/M5 structure scalp.  |
//|  Shared account guard with SRK_Gold_Indicator_Brain_EA.          |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "SRK Gold Structure Brain: H4 structure bias + M15 break of structure after displacement + limit entry on the retest, SL beyond origin, TP 3R."
#property description "Backtest: Modelling = Every tick based on real ticks (chart M15)."
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };
input group "===== STRUCTURE BRAIN (tested defaults) ====="
input ENUM_TIMEFRAMES InpS_TF   = PERIOD_M15; // Entry timeframe
input ENUM_TIMEFRAMES InpS_HTF  = PERIOD_H4;  // Bias timeframe
input int    InpS_SwingK    = 3;     // Swing strength (candles each side)
input int    InpS_BiasK     = 3;     // Bias swing strength (HTF)
input double InpS_MinImpATR = 3.0;   // Displacement: move from origin >= this x ATR
input int    InpS_OriginBars= 40;    // Origin lookback (candles)
input int    InpS_FillBars  = 24;    // Limit order valid for N candles
input double InpS_SLBufATR  = 0.2;   // SL buffer beyond origin (x ATR)
input double InpS_MinRATR   = 0.3;   // Skip if stop < this x ATR
input double InpS_MaxRATR   = 5.0;   // Skip if stop > this x ATR
input double InpS_TPR       = 3.0;   // Take profit (R)
input int    InpS_MaxHold   = 192;   // Time exit after N candles (2 days on M15)
input double InpS_RiskPct   = 0.5;   // Risk % per trade
input bool   InpS_UseBuys   = true;  // Allow buys
input bool   InpS_UseSells  = true;  // Allow sells
input long   InpS_Magic     = 2026122010; // Magic
input string InpComment     = "SRKSB";    // Order comment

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
//| STRUCTURE BRAIN                                                  |
//+------------------------------------------------------------------+
int      hSATR = INVALID_HANDLE;
datetime gSBar = 0, gHBar = 0;
int      gBias = 0;                  // +1 bullish structure, -1 bearish, 0 none
double   gBSH = 0, gBSL = 0;         // HTF last swing high / low
double   gSH = 0, gSL = 0;           // entry TF last confirmed swing high / low (as of the previous candle)
string   gSState = "waiting", gSLast = "-";
int      gSTrades = 0, gSWins = 0; double gSNet = 0;

// confirmed fractal swings over arrays (oldest first): last swing high/low known at index idx
void SwingsAt(const double &h[], const double &l[], int n, int k, int idx, double &sh, double &sl, double &psh, double &psl)
  {
   sh = 0; sl = 0; psh = 0; psl = 0;
   for(int i = 2 * k; i <= idx; i++)
     {
      int j = i - k;
      bool isH = true, isL = true;
      for(int m = j - k; m <= j + k; m++) { if(h[m] > h[j]) isH = false; if(l[m] < l[j]) isL = false; }
      if(isH) { psh = sh; sh = h[j]; }
      if(isL) { psl = sl; sl = l[j]; }
     }
  }

void UpdateBias()
  {
   datetime bt = iTime(_Symbol, InpS_HTF, 0);
   if(bt == 0 || bt == gHBar) return;
   int N = 300; double h[], l[], c[];
   if(CopyHigh(_Symbol, InpS_HTF, 1, N, h) < N || CopyLow(_Symbol, InpS_HTF, 1, N, l) < N || CopyClose(_Symbol, InpS_HTF, 1, N, c) < N) return;
   gHBar = bt;
   int k = MathMax(1, InpS_BiasK), state = 0;
   double sh = 0, sl = 0, ph = 0, pl = 0;
   for(int i = 0; i < N; i++)
     {
      int j = i - k;
      if(j >= k)
        {
         bool isH = true, isL = true;
         for(int m = j - k; m <= j + k; m++) { if(h[m] > h[j]) isH = false; if(l[m] < l[j]) isL = false; }
         if(isH) { ph = sh; sh = h[j]; }
         if(isL) { pl = sl; sl = l[j]; }
        }
      if(sh == 0 || ph == 0 || sl == 0 || pl == 0) continue;
      if(c[i] > sh) state = 1;
      else if(c[i] < sl) state = -1;
      else if(sh > ph && sl > pl) state = 1;
      else if(sh < ph && sl < pl) state = -1;
     }
   gBias = state; gBSH = sh; gBSL = sl;
  }

int OrderByMagic(ulong &tk)
  {
   tk = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong t = OrderGetTicket(i);
      if(t == 0 || OrderGetString(ORDER_SYMBOL) != _Symbol || OrderGetInteger(ORDER_MAGIC) != InpS_Magic) continue;
      tk = t;
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      return (ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_BUY_STOP) ? 1 : -1;
     }
   return 0;
  }

bool SendLimit(bool isBuy, double lot, double price, double sl, double tp, string cmt)
  {
   ENUM_ORDER_TYPE_FILLING list[4];
   list[0] = gFill; list[1] = ORDER_FILLING_RETURN; list[2] = ORDER_FILLING_FOK; list[3] = ORDER_FILLING_IOC;
   price = NormalizeDouble(price, _Digits); sl = NormalizeDouble(sl, _Digits); tp = NormalizeDouble(tp, _Digits);
   for(int i = 0; i < 4; i++)
     {
      trade.SetTypeFilling(list[i]);
      bool r = isBuy ? trade.BuyLimit(lot, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt) : trade.SellLimit(lot, price, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt);
      uint rc = trade.ResultRetcode();
      if(r && RcOK(rc)) { trade.SetTypeFilling(gFill); return true; }
      if(rc == TRADE_RETCODE_INVALID_FILL) continue;
      Print("Limit order failed rc=", rc, " ", trade.ResultRetcodeDescription());
      break;
     }
   trade.SetTypeFilling(gFill);
   return false;
  }

void ManageStructure()
  {
   // expire the limit order after InpS_FillBars candles
   ulong otk; int od = OrderByMagic(otk);
   if(od != 0 && OrderSelect(otk))
     {
      datetime placed = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
      if(iBarShift(_Symbol, InpS_TF, placed, false) >= InpS_FillBars) { if(trade.OrderDelete(otk)) { Print("STRUCTURE: retest not filled in ", InpS_FillBars, " candles - order deleted"); gSState = "limit expired"; } }
     }
   // time exit
   int dir; ulong tk = PosByMagic(InpS_Magic, dir);
   if(tk > 0 && PositionSelectByTicket(tk) && InpS_MaxHold > 0)
     {
      int bars = iBarShift(_Symbol, InpS_TF, (datetime)PositionGetInteger(POSITION_TIME), false);
      if(bars >= InpS_MaxHold && CloseByTicket(tk, InpS_Magic)) Print("STRUCTURE: time exit after ", bars, " candles");
     }
  }

void RunStructure()
  {
   UpdateBias();
   datetime bt = iTime(_Symbol, InpS_TF, 0);
   if(bt == 0 || bt == gSBar) return;
   gSBar = bt;
   ManageStructure();
   int N = 300; double h[], l[], c[];
   if(CopyHigh(_Symbol, InpS_TF, 1, N, h) < N || CopyLow(_Symbol, InpS_TF, 1, N, l) < N || CopyClose(_Symbol, InpS_TF, 1, N, c) < N) { gSState = "need more history"; return; }
   double psh, psl;
   SwingsAt(h, l, N, MathMax(1, InpS_SwingK), N - 2, gSH, gSL, psh, psl);          // swings known at the previous closed candle
   double a = Buf1(hSATR, 0, 1);
   if(a == EMPTY_VALUE || gSH == 0 || gSL == 0) { gSState = "agents loading"; return; }
   int dir; ulong otk;
   if(PosByMagic(InpS_Magic, dir) > 0) { gSState = "trade open - SL/TP/time exit manage it"; return; }
   if(OrderByMagic(otk) != 0) { gSState = "limit order waiting for the retest"; return; }
   int s = 0;
   double lastLvl = GVG("LASTLVL");
   if(c[N - 1] > gSH && c[N - 2] <= gSH && MathAbs(gSH - lastLvl) > _Point) s = 1;
   else if(c[N - 1] < gSL && c[N - 2] >= gSL && MathAbs(gSL - lastLvl) > _Point) s = -1;
   if(s == 0) { gSState = StringFormat("no break (swing H %s / L %s)", DoubleToString(gSH, _Digits), DoubleToString(gSL, _Digits)); return; }
   double lvl = s > 0 ? gSH : gSL;
   if(gBias != s) { gSState = "break against H4 bias - ignored"; return; }
   GVS("LASTLVL", lvl);                                                         // each level is used once (as tested)
   if((s > 0 && !InpS_UseBuys) || (s < 0 && !InpS_UseSells)) { gSState = "side disabled"; return; }
   double origin = s > 0 ? DBL_MAX : -DBL_MAX;
   for(int i = MathMax(0, N - 1 - InpS_OriginBars); i <= N - 1; i++) origin = s > 0 ? MathMin(origin, l[i]) : MathMax(origin, h[i]);
   double top = s > 0 ? h[N - 1] : l[N - 1];
   if(MathAbs(top - origin) < InpS_MinImpATR * a) { gSState = StringFormat("break without displacement (%.1f ATR < %.1f)", MathAbs(top - origin) / a, InpS_MinImpATR); return; }
   double sl = origin - s * InpS_SLBufATR * a, R = s * (lvl - sl);
   if(R < InpS_MinRATR * a || R > InpS_MaxRATR * a) { gSState = StringFormat("stop %.1f ATR outside %.1f-%.1f", R / a, InpS_MinRATR, InpS_MaxRATR); return; }
   string why;
   if(!GuardOK(s, why)) { gSeedState = why; gSState = "blocked: " + why; return; }
   gSeedState = "OK";
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK), bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double stl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(InpMaxSpreadR > 0 && ask - bid > InpMaxSpreadR * R) { gSState = "skipped: spread too high"; return; }
   if(s > 0 ? lvl >= ask - stl : lvl <= bid + stl) { gSState = "price already at the level - no limit possible"; return; }
   double lot = RiskLot(InpS_RiskPct, R); if(lot <= 0) return;
   double tp = lvl + s * InpS_TPR * R;
   trade.SetExpertMagicNumber(InpS_Magic);
   bool ok = SendLimit(s > 0, lot, lvl, sl, tp, InpComment + (s > 0 ? " BUY" : " SELL"));
   if(ok)
     {
      gSLast = StringFormat("%s LIMIT %.2f @ %s SL %s TP %s | move %.1f ATR | H4 bias %s", s > 0 ? "BUY" : "SELL", lot, DoubleToString(lvl, _Digits),
                            DoubleToString(sl, _Digits), DoubleToString(tp, _Digits), MathAbs(top - origin) / a, gBias > 0 ? "UP" : "DOWN");
      gSState = "limit placed at the broken level";
      Print("STRUCTURE BRAIN: ", gSLast);
      SigArrow(s > 0, TimeCurrent(), lvl);
     }
  }

void UpdateStats()
  {
   static datetime last = 0;
   if(TimeCurrent() - last < (gTester ? 3600 : 30)) return;
   last = TimeCurrent();
   StatsFor(InpS_Magic, gSTrades, gSWins, gSNet);
  }

void DrawLines()
  {
   if(!gDraw) return;
   int dir; ulong tk = PosByMagic(InpS_Magic, dir); double op = 0, sl = 0, tp = 0;
   ulong otk; int od = OrderByMagic(otk);
   if(tk > 0 && PositionSelectByTicket(tk)) { op = PositionGetDouble(POSITION_PRICE_OPEN); sl = PositionGetDouble(POSITION_SL); tp = PositionGetDouble(POSITION_TP); }
   else if(od != 0 && OrderSelect(otk)) { op = OrderGetDouble(ORDER_PRICE_OPEN); sl = OrderGetDouble(ORDER_SL); tp = OrderGetDouble(ORDER_TP); dir = od; }
   HL("S_BE", op, InpBEClr, 3, STYLE_SOLID, "STRUCTURE entry / retest level");
   HL("S_SL", sl, clrRed, 4, STYLE_SOLID, "STRUCTURE SL");
   HL("S_TP", tp, dir > 0 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, "STRUCTURE TP 3R");
   HL("S_SWH", gSH, clrDodgerBlue, 1, STYLE_DOT, "M15 swing high");
   HL("S_SWL", gSL, clrDodgerBlue, 1, STYLE_DOT, "M15 swing low");
  }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   DashBG(14, 720);
   Lbl(0, StringFormat("SRK GOLD STRUCTURE BRAIN  |  %s  |  %s entry, %s bias  |  magic %I64d  |  guard: %s", _Symbol, EnumToString(InpS_TF), EnumToString(InpS_HTF), InpS_Magic,
       gDDLock ? "DD LOCK" : (gDayStop ? "DAY STOP" : "ok")), clrGold);
   Lbl(1, StringFormat("Bias agent (%s): %s | last swing H %s / L %s", EnumToString(InpS_HTF), gBias > 0 ? "BULLISH structure" : (gBias < 0 ? "BEARISH structure" : "none"),
       DoubleToString(gBSH, _Digits), DoubleToString(gBSL, _Digits)), gBias > 0 ? clrLime : (gBias < 0 ? clrTomato : clrSilver));
   Lbl(2, StringFormat("Swing agent (%s): swing high %s | swing low %s | trading %s breaks only", EnumToString(InpS_TF), DoubleToString(gSH, _Digits), DoubleToString(gSL, _Digits),
       gBias > 0 ? "UP" : (gBias < 0 ? "DOWN" : "no")), clrWhite);
   Lbl(3, StringFormat("Rules: close through swing + move >= %.1f ATR -> limit at the level (%d candles) | SL origin-%.1f ATR | TP %.1fR | exit %d candles", InpS_MinImpATR, InpS_FillBars, InpS_SLBufATR, InpS_TPR, InpS_MaxHold), clrSilver);
   int dir; ulong tk = PosByMagic(InpS_Magic, dir); ulong otk; int od = OrderByMagic(otk); string ps = "none";
   if(tk > 0 && PositionSelectByTicket(tk)) ps = StringFormat("%s %.2f P/L %.2f", dir > 0 ? "BUY" : "SELL", PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PROFIT));
   else if(od != 0 && OrderSelect(otk)) ps = StringFormat("%s LIMIT waiting @ %s", od > 0 ? "BUY" : "SELL", DoubleToString(OrderGetDouble(ORDER_PRICE_OPEN), _Digits));
   Lbl(4, "Position: " + ps, (tk > 0 || od != 0) ? clrLime : clrSilver);
   Lbl(5, "State: " + gSState, clrYellow);
   Lbl(6, StringFormat("Closed 120d %d | win %.0f%% | net %.2f | risk %.2f%%", gSTrades, gSTrades > 0 ? 100.0 * gSWins / gSTrades : 0, gSNet, InpS_RiskPct), clrAqua);
   Lbl(7, "Last: " + gSLast, clrSilver);
   Lbl(8, SessText(), gUseSess ? clrAqua : clrSilver);
   DrawSessButtons(9);
   DashCommonRows(10);
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   if(StringFind(su, "XAU") < 0 && StringFind(su, "GOLD") < 0) Print("NOTE: SRK Gold Structure Brain was designed and tested on XAUUSD only.");
   gMagic  = InpS_Magic;
   PFX     = "SRKSB_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKSB_" + _Symbol + "_";
   trade.SetExpertMagicNumber(gMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hSATR = iATR(_Symbol, InpS_TF, 14);
   if(hSATR == INVALID_HANDLE) { Print("ATR handle failed"); return INIT_FAILED; }
   GuardInit();
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   EventSetTimer(1);
   Print(StringFormat("SRK GOLD STRUCTURE BRAIN started | %s entry, %s bias | magic %I64d | TP %.1fR", EnumToString(InpS_TF), EnumToString(InpS_HTF), InpS_Magic, InpS_TPR));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hSATR != INVALID_HANDLE) IndicatorRelease(hSATR);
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
   RunStructure();
   UpdateStats();
   DrawLines();
   DrawDashboard();
  }

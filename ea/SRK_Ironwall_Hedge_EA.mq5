//+------------------------------------------------------------------+
//|                                    SRK_Ironwall_Hedge_EA.mq5     |
//|  SRK IRONWALL - zone-recovery hedge bot for XAUUSD, SRK ALGOS.   |
//|  Inspired by the "IRONWALL HEDGE V7" TikTok clip:                |
//|  1) Flash-Shot Entry   : first trade on a momentum / breakout /  |
//|                          EMA+RSI / candle signal (M5).           |
//|  2) Adaptive Hedge     : price goes against it by the ZONE width |
//|                          -> opposite trade opens (hedge).        |
//|  3) Smart Recovery     : each hedge lot is sized so the basket   |
//|                          makes the target at the TP line         |
//|                          (or x multiplier / + linear).           |
//|  4) Coordinated Exit   : ALL trades close together when the      |
//|                          basket net profit reaches the target.   |
//|  Safety: max legs (cut or hold), max lot, equity stop %, daily   |
//|  loss, news, sessions, Friday, CME holidays, seed times.         |
//|  NEEDS A HEDGING ACCOUNT (Exness / VT Markets standard = hedge). |
//|  v1.00                                                            |
//|  v1.01: + CORE MODE 2 "PYRAMID GRID" (2nd video clip): adds trades |
//|  WITH the move every step (sells below the lowest, buys above the |
//|  highest), slow lot growth, exit = break-even price + target then |
//|  trailing (close all if profit drops by the set amount).          |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.01"
#property description "SRK IRONWALL: Flash-Shot entry + zone-recovery hedge + coordinated basket exit for XAUUSD, with SRK standard add-ons and 10 dashboard styles."
#property description "Backtest: Every tick based on real ticks, hedging account, chart = entry TF (M5)."
enum ENUM_FLASH   { FS_MOMENTUM = 0, FS_BREAKOUT = 1, FS_EMA_RSI = 2, FS_CANDLE = 3 };
enum ENUM_DIRS    { DIR_BOTH = 0, DIR_BUY_ONLY = 1, DIR_SELL_ONLY = 2 };
enum ENUM_ZLOT    { ZL_RECOVERY = 0, ZL_MULT = 1, ZL_ADD = 2 };
enum ENUM_MAXLEG  { ML_CUT = 0, ML_HOLD = 1 };
enum ENUM_RL_LOT  { RL_FIXED = 0, RL_RISK_BAL = 1 };
enum ENUM_CORE    { CM_ZONE = 0, CM_PYRAMID = 1 };
enum ENUM_THEME   { TH_MIDNIGHT = 0, TH_OCEAN = 1, TH_FOREST = 2, TH_SUNSET = 3, TH_ROYAL = 4, TH_CARBON = 5, TH_PAPER = 6, TH_MATRIX = 7, TH_GOLD = 8, TH_NEON = 9 };
#include <Trade\Trade.mqh>
enum ENUM_LOTMODE { LOT_RISK = 0, LOT_FIXED = 1 };
enum ENUM_GMT_MODE { GMT_AUTO = 0, GMT_MANUAL = 1 };
enum ENUM_OVERLAP { OVL_HIGHEST = 0, OVL_LOWEST = 1 };

input group "===== Core mode ====="
input ENUM_CORE InpCoreMode       = CM_ZONE; // Core: ZONE RECOVERY (clip 1, alternate hedges) | PYRAMID GRID (clip 2, add with the move + BE trailing)

input group "===== 1) Flash-Shot Entry ====="
input ENUM_TIMEFRAMES InpEntryTF   = PERIOD_M5;   // Entry timeframe
input ENUM_FLASH InpFlashMode      = FS_MOMENTUM; // Entry: momentum candle | N-bar breakout | EMA + RSI 50 cross | last candle direction (always in)
input ENUM_DIRS  InpDirection      = DIR_BOTH;    // Allowed first-trade direction
input int    InpBodyPts            = 150;    // MOMENTUM: candle body >= N points (150 = $1.50)
input double InpBodyPct            = 60;     // MOMENTUM: body >= % of the candle range
input int    InpBreakBars          = 10;     // BREAKOUT: close beyond the high / low of the last N bars
input int    InpEMAPeriod          = 50;     // EMA+RSI: EMA period (price side = direction)
input int    InpRSIPeriod          = 14;     // EMA+RSI: RSI period (cross of 50)
input int    InpCooldownBars       = 1;      // Bars to wait after a cycle closes

input group "===== 2) Adaptive Hedge zone ====="
input int    InpZonePts            = 300;    // Zone width: hedge opens when price moves N points against (300 = $3)
input int    InpTPPts              = 600;    // TP line distance beyond the zone (recovery lots are sized for this; 600 = $6)
input int    InpMaxLegs            = 7;      // Max legs in one cycle (incl. the first trade)
input ENUM_MAXLEG InpAtMaxLegs     = ML_CUT; // At max legs: CUT = close all when price hits the next zone line | HOLD = keep waiting
input int    InpMinSecsBetween     = 5;      // Min seconds between two legs (stops double fills on spikes)

input group "===== 3) Smart Recovery lots ====="
input ENUM_RL_LOT InpLotMode       = RL_FIXED; // First-trade lot: fixed | per balance
input double InpStartLot           = 0.01;   // First-trade lot (fixed mode)
input double InpBalPer001          = 1000;   // Per-balance mode: 0.01 lot per this much balance
input ENUM_ZLOT InpRecoveryMode    = ZL_RECOVERY; // Hedge lots: RECOVERY calc (target at TP line) | x multiplier | + linear
input double InpMultiplier         = 2.0;    // MULT mode: each hedge = previous x this (video looked like 0.02 -> 0.04)
input double InpLinearAdd          = 0.01;   // ADD mode: each hedge = previous + this
input double InpMaxLot             = 1.00;   // Max lot of one leg (cap)

input group "===== 4) Coordinated basket exit ====="
input double InpTargetPer001       = 2.0;    // Close ALL when basket net >= $ per 0.01 of the first lot (0.01 -> $2)
input bool   InpTrailBasket        = false;  // After the target, trail instead of closing at once
input double InpTrailLockPct       = 60;     // Trail: close if profit falls below this % of the peak

input group "===== PYRAMID GRID mode (core 2) ====="
input int    InpPyrStepPts         = 100;    // Add a trade every N points beyond the highest buy / lowest sell (100 = $1)
input bool   InpPyrBothWays        = true;   // Add buys above the highest leg AND sells below the lowest leg (video: both)
input int    InpPyrMaxLegs         = 20;     // Max legs (after this: hold, no new legs)
input int    InpPyrLotEvery        = 6;      // Lot grows every N legs (video: 0.01 x ~6, then 0.02)
input double InpPyrLotAdd          = 0.01;   // ... by this much (0.01 -> 0.02 -> 0.03)
input double InpPyrTargetPer001    = 1.0;    // Target: basket net >= $ per 0.01 of ALL open lots (0.20 lots -> $20)
input double InpPyrMinTargetUSD    = 2.0;    // ... but at least this many $
input double InpPyrTrailDropPer001 = 0.4;    // Trailing: close ALL if profit falls this $ per 0.01 lots from its peak
input bool   InpPyrCloseAtTarget   = false;  // Close at once at the target (no trailing)

input group "===== Protection ====="
input double InpEquityStopPct      = 25;     // Equity stop: close all if floating loss >= % of balance (0 = off)
input double InpMaxDailyLossPct    = 0;      // Daily loss limit % (0 = off)
input int    InpMaxCyclesDay       = 0;      // Max new cycles per day (0 = unlimited)
input int    InpMaxSpreadPts       = 40;     // Max spread for the FIRST trade (points; hedges always open)
input long   InpMagic              = 2026121700; // Magic number
input int    InpSlippage           = 30;     // Max slippage (points)
input string InpComment            = "SRKIRON"; // Order comment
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
input ENUM_THEME InpTheme = TH_CARBON;     // Dashboard style (10 styles, STYLE button cycles)
input int    InpDashX     = 10;            // Dashboard X
input int    InpDashY     = 25;            // Dashboard Y
input color  InpDashBg    = C'18,22,30';   // (core) default background
input color  InpBuyTPClr  = clrLime;       // Buy TP line
input color  InpSellTPClr = clrTomato;     // Sell TP line
input color  InpBEClr     = clrGold;       // Entry / BE line
#define InpTF InpEntryTF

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
//| IRONWALL engine: flash entry + zone recovery + basket exit       |
//+------------------------------------------------------------------+
double   gPt = 0.01;
int      hEMA = INVALID_HANDLE, hRSI = INVALID_HANDLE;
double   gSpreadPts = 0, gDayBal = 0, gDayPnL = 0, gDayReal = 0, gPeak = 0;
bool     gHalted = false, gHistDirty = true, gPaused = false;
datetime gEntryBar = 0, gDayKey = 0, gCycleEndBar = 0, gLastLegT = 0;
int      gCyclesToday = 0, gWinsToday = 0, gCutsToday = 0, gSignals = 0;
string   gSigTxt = "-", gBlockTxt = "-", gCycleTxt = "-", gPlanTxt = "-";
double   gVPL = 100;                    // $ per 1.00 price move per 1.00 lot

//--- one snapshot of the open cycle
struct Leg { ulong tk; int dir; double lot, open; long tmsc; };
Leg      gLegs[];
int      gN = 0;
double   gBuyLine = 0, gSellLine = 0, gNet = 0, gStartLot = 0;
double   PyrTarget();
double   gHiOpen = 0, gLoOpen = 0, gBE = 0, gTgtPx = 0, gLots = 0, gNetLots = 0;

//+------------------------------------------------------------------+
double VPL()
  {
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   return (tv > 0 && ts > 0) ? tv / ts : 100.0;
  }

double LotStep() { double s = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP); return s > 0 ? s : 0.01; }

double CeilLot(double lot)
  {
   double st = LotStep(), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   lot = MathCeil(lot / st - 1e-9) * st;
   lot = MathMax(mn, MathMin(lot, MathMin(mx, InpMaxLot)));
   return NormalizeDouble(lot, 2);
  }

//--- read the cycle from the open positions (survives restarts, no state file needed)
void ReadCycle()
  {
   ArrayResize(gLegs, 0); gN = 0; gNet = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !MyPos()) continue;
      Leg g; g.tk = t;
      g.dir  = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      g.lot  = PositionGetDouble(POSITION_VOLUME);
      g.open = PositionGetDouble(POSITION_PRICE_OPEN);
      g.tmsc = PositionGetInteger(POSITION_TIME_MSC);
      gNet  += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      ArrayResize(gLegs, gN + 1); gLegs[gN++] = g;
     }
   // oldest first
   for(int a = 0; a < gN - 1; a++)
      for(int b = a + 1; b < gN; b++)
         if(gLegs[b].tmsc < gLegs[a].tmsc || (gLegs[b].tmsc == gLegs[a].tmsc && gLegs[b].tk < gLegs[a].tk)) { Leg x = gLegs[a]; gLegs[a] = gLegs[b]; gLegs[b] = x; }
   gBuyLine = 0; gSellLine = 0; gStartLot = 0; gHiOpen = 0; gLoOpen = 0; gBE = 0; gTgtPx = 0; gLots = 0; gNetLots = 0;
   double sw = 0;
   for(int i = 0; i < gN; i++)
     {
      gLots += gLegs[i].lot; gNetLots += gLegs[i].dir * gLegs[i].lot; sw += gLegs[i].dir * gLegs[i].lot * gLegs[i].open;
      if(gHiOpen == 0 || gLegs[i].open > gHiOpen) gHiOpen = gLegs[i].open;
      if(gLoOpen == 0 || gLegs[i].open < gLoOpen) gLoOpen = gLegs[i].open;
     }
   if(MathAbs(gNetLots) > 1e-8)
     {
      gBE = sw / gNetLots;                                           // price where the basket = 0
      gTgtPx = gBE + PyrTarget() / (gNetLots * gVPL);                // price where the basket = target
     }
   if(gN > 0)
     {
      gStartLot = gLegs[0].lot;
      if(gLegs[0].dir > 0) { gBuyLine = gLegs[0].open; gSellLine = gBuyLine - InpZonePts * gPt; }
      else                 { gSellLine = gLegs[0].open; gBuyLine = gSellLine + InpZonePts * gPt; }
     }
  }

double FirstLot()
  {
   double l = InpStartLot;
   if(InpLotMode == RL_RISK_BAL && InpBalPer001 > 0) l = 0.01 * MathFloor(AccountInfoDouble(ACCOUNT_BALANCE) / InpBalPer001);
   else if(InpSessionLots && gUseSess) { SessionLot(); if(gSessLot > 0) l = gSessLot; }
   return CeilLot(MathMax(l, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN)));
  }

double PyrTarget()
  {
   double l = 0; for(int i = 0; i < gN; i++) l += gLegs[i].lot;
   return MathMax(InpPyrMinTargetUSD, InpPyrTargetPer001 * l / 0.01);
  }

double TargetUSD() { double sl = gN > 0 ? gStartLot : FirstLot(); return InpTargetPer001 * sl / 0.01; }

//--- next hedge lot (dir = side of the new leg, at its zone line)
double NextLot(int dir)
  {
   double last = gN > 0 ? gLegs[gN - 1].lot : FirstLot();
   if(InpRecoveryMode == ZL_MULT) return CeilLot(last * MathMax(1.0, InpMultiplier));
   if(InpRecoveryMode == ZL_ADD)  return CeilLot(last + InpLinearAdd);
   double entry = dir > 0 ? gBuyLine : gSellLine;
   double tp    = entry + dir * InpTPPts * gPt;
   double net   = 0;
   for(int i = 0; i < gN; i++) net += (tp - gLegs[i].open) * gLegs[i].dir * gLegs[i].lot * gVPL;
   double spreadCost = gSpreadPts * gPt * gVPL;          // allowance for the spread of the new leg
   double need = TargetUSD() - net;
   double perLot = InpTPPts * gPt * gVPL - spreadCost;
   if(perLot <= 0) perLot = InpTPPts * gPt * gVPL;
   return CeilLot(MathMax(need / perLot, last));
  }

//--- theoretical lot plan for the dashboard (start lot, all legs, cut loss at max legs)
void BuildPlan()
  {
   if(InpCoreMode == CM_PYRAMID) { BuildPlanPyr(); return; }
   double f = FirstLot(), lots[], opens[]; int dirs[];
   int mx = MathMax(1, InpMaxLegs);
   ArrayResize(lots, mx); ArrayResize(opens, mx); ArrayResize(dirs, mx);
   double bl = 0, sl = -InpZonePts * gPt, tgt = InpTargetPer001 * f / 0.01, tot = 0;
   string s = "";
   for(int i = 0; i < mx; i++)
     {
      int d = (i % 2 == 0) ? 1 : -1;
      double e = d > 0 ? bl : sl, lot = f;
      if(i > 0)
        {
         double prev = lots[i - 1];
         if(InpRecoveryMode == ZL_MULT) lot = CeilLot(prev * MathMax(1.0, InpMultiplier));
         else if(InpRecoveryMode == ZL_ADD) lot = CeilLot(prev + InpLinearAdd);
         else
           {
            double tp = e + d * InpTPPts * gPt, net = 0;
            for(int k = 0; k < i; k++) net += (tp - opens[k]) * dirs[k] * lots[k] * gVPL;
            lot = CeilLot(MathMax((tgt - net) / (InpTPPts * gPt * gVPL), prev));
           }
        }
      lots[i] = lot; opens[i] = e; dirs[i] = d; tot += lot;
      s += (i > 0 ? "," : "") + DoubleToString(lot, 2);
     }
   // cut loss: price reaches the next zone line after the last leg
   int dl = dirs[mx - 1];
   double cutPx = dl > 0 ? sl : bl, cut = 0;
   for(int k = 0; k < mx; k++) cut += (cutPx - opens[k]) * dirs[k] * lots[k] * gVPL;
   gPlanTxt = StringFormat("lots %s | total %.2f | cut at max legs ~ %.2f", s, tot, cut);
  }

int CountPos() { int n = 0; for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) n++; } return n; }

void CloseAll(string why)
  {
   for(int pass = 0; pass < 5; pass++)
     {
      bool any = false;
      for(int i = PositionsTotal() - 1; i >= 0; i--) { ulong t = PositionGetTicket(i); if(t > 0 && MyPos()) { any = true; ClosePos(t); } }
      if(!any || CountPos() == 0) break;
     }
   gLastSignal = "CLOSE ALL: " + why;
   Print("IRONWALL close all - ", why, StringFormat(" | legs %d net %.2f", gN, gNet));
   gCycleEndBar = iTime(_Symbol, InpEntryTF, 0);
   gPeak = 0; gHistDirty = true;
  }

//+------------------------------------------------------------------+
//| Daily / equity guards                                            |
//+------------------------------------------------------------------+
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

void Guards()
  {
   MqlDateTime d; TimeToStruct(TimeCurrent(), d); d.hour = 0; d.min = 0; d.sec = 0;
   datetime day = StructToTime(d);
   if(day != gDayKey) { gDayKey = day; gDayBal = AccountInfoDouble(ACCOUNT_BALANCE); gCyclesToday = 0; gWinsToday = 0; gCutsToday = 0; gSignals = 0; gHalted = false; gHistDirty = true; }
   if(gHistDirty) { gHistDirty = false; gDayReal = DayRealized(); }
   gDayPnL = gDayReal + gNet;
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(gN > 0 && InpEquityStopPct > 0 && bal > 0 && gNet <= -bal * InpEquityStopPct / 100.0)
     {
      CloseAll(StringFormat("EQUITY STOP %.2f <= -%.0f%% of balance", gNet, InpEquityStopPct));
      gCutsToday++; gHalted = true; ReadCycle();
      Print("Equity stop hit - no new cycles until the next server day");
     }
   if(!gHalted && InpMaxDailyLossPct > 0 && gDayBal > 0 && gDayPnL <= -gDayBal * InpMaxDailyLossPct / 100.0)
     {
      if(gN > 0) CloseAll("daily loss limit");
      gHalted = true; ReadCycle();
      Print("DAILY LOSS LIMIT hit - halted until next server day");
     }
  }

bool FirstAllowed(bool isBuy, string &why)
  {
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   if(gPaused) { why = "PAUSED (button)"; return false; }
   if(gHalted) { why = "halted (equity stop / daily loss)"; return false; }
   if(InpDirection == DIR_BUY_ONLY && !isBuy) { why = "buy only"; return false; }
   if(InpDirection == DIR_SELL_ONLY && isBuy) { why = "sell only"; return false; }
   if(InpMaxCyclesDay > 0 && gCyclesToday >= InpMaxCyclesDay) { why = "max cycles today"; return false; }
   if(gSpreadPts > InpMaxSpreadPts) { why = StringFormat("spread %.0f > %d", gSpreadPts, InpMaxSpreadPts); return false; }
   if(InpUseNews && gNewsBlock) { why = "news window"; return false; }
   if(InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour) { why = "Friday stop"; return false; }
   if(InpUseCMEHolidays && IsCMEHoliday(now)) { why = "CME holiday"; return false; }
   if(!SessionOK()) { why = "outside sessions"; return false; }
   if(!SeedTimeOK(isBuy, now)) { why = isBuy ? "outside buy time" : "outside sell time"; return false; }
   why = "OK"; return true;
  }

//+------------------------------------------------------------------+
//| 1) Flash-Shot entry (new bar, bar 1 = just closed)               |
//+------------------------------------------------------------------+
int FlashSignal(string &txt)
  {
   double o1 = iOpen(_Symbol, InpEntryTF, 1), c1 = iClose(_Symbol, InpEntryTF, 1);
   double h1 = iHigh(_Symbol, InpEntryTF, 1), l1 = iLow(_Symbol, InpEntryTF, 1);
   if(o1 <= 0 || c1 <= 0) return 0;
   double body = MathAbs(c1 - o1), rng = h1 - l1;
   if(InpFlashMode == FS_MOMENTUM)
     {
      if(body >= InpBodyPts * gPt && rng > 0 && body / rng * 100.0 >= InpBodyPct)
        { txt = StringFormat("momentum candle body %.0f pts (%.0f%%)", body / gPt, body / rng * 100); return c1 > o1 ? 1 : -1; }
      return 0;
     }
   if(InpFlashMode == FS_BREAKOUT)
     {
      int n = MathMax(2, InpBreakBars);
      int hi = iHighest(_Symbol, InpEntryTF, MODE_HIGH, n, 2), lo = iLowest(_Symbol, InpEntryTF, MODE_LOW, n, 2);
      if(hi < 0 || lo < 0) return 0;
      double H2 = iHigh(_Symbol, InpEntryTF, hi), L2 = iLow(_Symbol, InpEntryTF, lo);
      if(c1 > H2) { txt = StringFormat("close above %d-bar high %s", n, DoubleToString(H2, _Digits)); return 1; }
      if(c1 < L2) { txt = StringFormat("close below %d-bar low %s", n, DoubleToString(L2, _Digits)); return -1; }
      return 0;
     }
   if(InpFlashMode == FS_EMA_RSI)
     {
      double e[], r[]; ArraySetAsSeries(e, true); ArraySetAsSeries(r, true);
      if(CopyBuffer(hEMA, 0, 1, 1, e) < 1 || CopyBuffer(hRSI, 0, 1, 2, r) < 2) return 0;
      if(c1 > e[0] && r[1] <= 50 && r[0] > 50) { txt = StringFormat("above EMA%d, RSI up through 50 (%.1f)", InpEMAPeriod, r[0]); return 1; }
      if(c1 < e[0] && r[1] >= 50 && r[0] < 50) { txt = StringFormat("below EMA%d, RSI down through 50 (%.1f)", InpEMAPeriod, r[0]); return -1; }
      return 0;
     }
   // FS_CANDLE: direction of the last closed candle
   if(c1 > o1) { txt = "last candle bullish"; return 1; }
   if(c1 < o1) { txt = "last candle bearish"; return -1; }
   return 0;
  }

void OnNewBar()
  {
   if(gN > 0) return;
   if(gCycleEndBar > 0 && Bars(_Symbol, InpEntryTF, gCycleEndBar, TimeCurrent()) - 1 < InpCooldownBars) { gBlockTxt = "cooldown"; return; }
   string txt = "";
   int s = FlashSignal(txt);
   if(s == 0) return;
   gSignals++;
   string why;
   if(!FirstAllowed(s > 0, why)) { gBlockTxt = why; gSigTxt = (s > 0 ? "BUY " : "SELL ") + txt + " - blocked: " + why; return; }
   gBlockTxt = "OK";
   double lot = FirstLot();
   if(SendMarket(s > 0, lot, 0, 0, InpComment + "_L1"))
     {
      gCyclesToday++; gLastLegT = TimeCurrent(); gPeak = 0;
      gSigTxt = StringFormat("%s %.2f - %s", s > 0 ? "BUY" : "SELL", lot, txt);
      gLastSignal = "Flash-Shot " + gSigTxt;
      Print("IRONWALL flash entry: ", gSigTxt);
     }
  }

//+------------------------------------------------------------------+
//| 2+3) Hedge legs at the zone lines, 4) coordinated exit           |
//+------------------------------------------------------------------+
void ManageCycle()
  {
   if(InpCoreMode == CM_PYRAMID) { ManagePyramid(); return; }
   if(gN == 0) { gCycleTxt = "no cycle - waiting for Flash-Shot entry"; return; }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double tgt = TargetUSD();

   // 4) coordinated basket exit
   if(gNet >= tgt)
     {
      if(!InpTrailBasket) { CloseAll(StringFormat("basket target %.2f >= %.2f", gNet, tgt)); gWinsToday++; ReadCycle(); return; }
      gPeak = MathMax(gPeak, gNet);
     }
   if(InpTrailBasket && gPeak > 0)
     {
      gPeak = MathMax(gPeak, gNet);
      if(gNet <= gPeak * InpTrailLockPct / 100.0 || gNet < tgt * 0.5) { CloseAll(StringFormat("basket trail: %.2f from peak %.2f", gNet, gPeak)); gWinsToday++; ReadCycle(); return; }
     }

   // 2) next hedge leg = opposite of the last leg, at its zone line
   int last = gLegs[gN - 1].dir, nd = -last;
   double line = nd > 0 ? gBuyLine : gSellLine;
   bool hit = nd > 0 ? (ask >= line) : (bid <= line);
   string nextTxt;
   if(gN >= InpMaxLegs)
     {
      nextTxt = InpAtMaxLegs == ML_CUT ? StringFormat("MAX LEGS - cut all if price reaches %s", DoubleToString(line, _Digits)) : "MAX LEGS - holding for target";
      if(hit && InpAtMaxLegs == ML_CUT) { CloseAll(StringFormat("max legs %d cut at %s, net %.2f", gN, DoubleToString(line, _Digits), gNet)); gCutsToday++; ReadCycle(); return; }
     }
   else
     {
      double lot = NextLot(nd);
      nextTxt = StringFormat("next %s %.2f at %s", nd > 0 ? "BUY" : "SELL", lot, DoubleToString(line, _Digits));
      if(hit && TimeCurrent() - gLastLegT >= InpMinSecsBetween)
        {
         if(SendMarket(nd > 0, lot, 0, 0, InpComment + "_L" + IntegerToString(gN + 1)))
           {
            gLastLegT = TimeCurrent();
            gLastSignal = StringFormat("HEDGE leg %d %s %.2f at %s", gN + 1, nd > 0 ? "BUY" : "SELL", lot, DoubleToString(nd > 0 ? ask : bid, _Digits));
            Print("IRONWALL ", gLastSignal);
            ReadCycle();
           }
        }
     }
   double nb = 0, ns = 0;
   for(int i = 0; i < gN; i++) { if(gLegs[i].dir > 0) nb += gLegs[i].lot; else ns += gLegs[i].lot; }
   gCycleTxt = StringFormat("legs %d/%d | buy %.2f sell %.2f (net %+.2f) | P/L %.2f / target %.2f%s | %s", gN, InpMaxLegs, nb, ns, nb - ns, gNet, tgt,
                            gPeak > 0 ? StringFormat(" | TRAIL peak %.2f", gPeak) : "", nextTxt);
  }


//+------------------------------------------------------------------+
//| CORE 2: PYRAMID GRID - add with the move, BE + trailing exit     |
//+------------------------------------------------------------------+
double PyrLot(int legIndex)       // legIndex 0 = first trade
  {
   int every = MathMax(1, InpPyrLotEvery);
   return CeilLot((gN > 0 ? gStartLot : FirstLot()) + InpPyrLotAdd * (legIndex / every));
  }

void ManagePyramid()
  {
   if(gN == 0) { gCycleTxt = "no cycle - waiting for Flash-Shot entry"; return; }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double tgt = PyrTarget(), drop = InpPyrTrailDropPer001 * gLots / 0.01;

   // exit: target reached -> trail from the peak (or close at once)
   if(gNet >= tgt)
     {
      if(InpPyrCloseAtTarget) { CloseAll(StringFormat("pyramid target %.2f >= %.2f", gNet, tgt)); gWinsToday++; ReadCycle(); return; }
      gPeak = MathMax(gPeak, gNet);
     }
   if(gPeak > 0)
     {
      gPeak = MathMax(gPeak, gNet);
      if(gNet <= gPeak - drop) { CloseAll(StringFormat("pyramid trail: %.2f (peak %.2f - drop %.2f)", gNet, gPeak, drop)); gWinsToday++; ReadCycle(); return; }
     }

   // add legs WITH the move
   string nextTxt = "";
   if(gN >= InpPyrMaxLegs) nextTxt = "MAX LEGS - holding (equity stop protects)";
   else
     {
      double lot = PyrLot(gN);
      double upPx = gHiOpen + InpPyrStepPts * gPt, dnPx = gLoOpen - InpPyrStepPts * gPt;
      bool first = gLegs[0].dir > 0;
      bool upOK = InpPyrBothWays || first, dnOK = InpPyrBothWays || !first;
      nextTxt = StringFormat("next %.2f: %s%s", lot, upOK ? "BUY >= " + DoubleToString(upPx, _Digits) : "", dnOK ? (upOK ? " / " : "") + "SELL <= " + DoubleToString(dnPx, _Digits) : "");
      if(TimeCurrent() - gLastLegT >= InpMinSecsBetween)
        {
         int d = 0;
         if(upOK && ask >= upPx) d = 1; else if(dnOK && bid <= dnPx) d = -1;
         if(d != 0 && SendMarket(d > 0, lot, 0, 0, InpComment + "_P" + IntegerToString(gN + 1)))
           {
            gLastLegT = TimeCurrent();
            gLastSignal = StringFormat("PYRAMID leg %d %s %.2f at %s", gN + 1, d > 0 ? "BUY" : "SELL", lot, DoubleToString(d > 0 ? ask : bid, _Digits));
            Print("IRONWALL ", gLastSignal);
            ReadCycle();
           }
        }
     }
   double nb = 0, ns = 0;
   for(int i = 0; i < gN; i++) { if(gLegs[i].dir > 0) nb += gLegs[i].lot; else ns += gLegs[i].lot; }
   gCycleTxt = StringFormat("legs %d/%d | buy %.2f sell %.2f (net %+.2f) | P/L %.2f / target %.2f%s | %s", gN, InpPyrMaxLegs, nb, ns, nb - ns, gNet, tgt,
                            gPeak > 0 ? StringFormat(" | TRAIL peak %.2f, close at %.2f", gPeak, gPeak - drop) : "", nextTxt);
  }

void BuildPlanPyr()
  {
   double f = FirstLot(), tot = 0; string s = "";
   int mx = MathMax(1, InpPyrMaxLegs);
   for(int i = 0; i < mx; i++) { double l = CeilLot(f + InpPyrLotAdd * (i / MathMax(1, InpPyrLotEvery))); tot += l; if(i % MathMax(1, InpPyrLotEvery) == 0) s += (i > 0 ? ", " : "") + StringFormat("legs %d+ %.2f", i + 1, l); }
   gPlanTxt = StringFormat("step %d pts | %s | total at max %.2f lots | target $%.2f per 0.01 lots, trail drop $%.2f per 0.01", InpPyrStepPts, s, tot, InpPyrTargetPer001, InpPyrTrailDropPer001);
  }

//+------------------------------------------------------------------+
//| Buttons: CLOSE ALL / PAUSE                                       |
//+------------------------------------------------------------------+
void XButton(string id, string txt, int x, int y, int w, color bg)
  {
   string n = PFX + "X_" + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_ZORDER, 10);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x); ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);     ObjectSetInteger(0, n, OBJPROP_YSIZE, 20);
   ObjectSetString(0, n, OBJPROP_FONT, "Consolas"); ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg); ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, TH.border); ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

bool ExtraClick(string sparam)
  {
   if(sparam == PFX + "X_CLOSE") { ReadCycle(); if(gN > 0) { CloseAll("CLOSE ALL button"); ReadCycle(); } return true; }
   if(sparam == PFX + "X_PAUSE") { gPaused = !gPaused; GVS("PAUSE", gPaused ? 1 : 0); Print("New cycles ", gPaused ? "PAUSED" : "RESUMED", " (open cycle keeps recovering)"); return true; }
   return false;
  }

//+------------------------------------------------------------------+
//| Dashboard + lines                                                |
//+------------------------------------------------------------------+
string FlashName()
  {
   if(InpFlashMode == FS_MOMENTUM) return StringFormat("momentum body >= %d pts / %.0f%%", InpBodyPts, InpBodyPct);
   if(InpFlashMode == FS_BREAKOUT) return StringFormat("%d-bar breakout", InpBreakBars);
   if(InpFlashMode == FS_EMA_RSI)  return StringFormat("EMA%d + RSI%d x 50", InpEMAPeriod, InpRSIPeriod);
   return "last candle direction";
  }

void DrawDashboard()
  {
   if(!InpShowDash || !gDraw) return;
   static datetime last = 0;
   datetime now = gTester ? TimeCurrent() : TimeLocal();
   if(now - last < (gTester ? 60 : 1) && !gDashForce) return;
   last = now; gDashForce = false;
   int rows = 16, w = 800;
   TRect("BG", InpDashX, InpDashY, w, rows * RowH() + 16, TH.bg, TH.border);
   TRect("HEAD", InpDashX + 1, InpDashY + 1, w - 2, RowH() + 6, TH.head, TH.head);
   string sp = TH.sep;
   TLbl(0, U("SRK IRONWALL Hedge") + sp + _Symbol + " " + EnumToString(InpEntryTF) + sp + "magic " + IntegerToString(InpMagic) + sp + TH.name, TH.title);
   TLbl(1, U("1 Flash-Shot: ") + FlashName() + sp + (InpDirection == DIR_BOTH ? "both ways" : (InpDirection == DIR_BUY_ONLY ? "BUY only" : "SELL only")) + sp + "last: " + gSigTxt, TH.accent);
   string rm = InpRecoveryMode == ZL_RECOVERY ? "RECOVERY calc" : (InpRecoveryMode == ZL_MULT ? "x" + DoubleToString(InpMultiplier, 2) : "+" + DoubleToString(InpLinearAdd, 2));
   if(InpCoreMode == CM_PYRAMID)
      TLbl(2, StringFormat("%sadd every %d pts WITH the move (%s)%slots +%.2f every %d legs%smax legs %d", U("CORE PYRAMID GRID: "), InpPyrStepPts, InpPyrBothWays ? "both ways" : "trade side only", sp, InpPyrLotAdd, InpPyrLotEvery, sp, InpPyrMaxLegs), TH.text);
   else
   TLbl(2, StringFormat("%szone %d pts%sTP line %d pts%slots %s%smax legs %d (%s)", U("2 Hedge / 3 Recovery: "), InpZonePts, sp, InpTPPts, sp, rm, sp, InpMaxLegs, InpAtMaxLegs == ML_CUT ? "cut" : "hold"), TH.text);
   TLbl(3, U("Plan: ") + gPlanTxt, TH.dim);
   TLbl(4, U("Cycle: ") + gCycleTxt, gN > 0 ? (gNet >= 0 ? TH.good : TH.bad) : TH.dim);
   if(InpCoreMode == CM_PYRAMID)
      TLbl(5, gN > 0 ? StringFormat("%sBE price %s%starget price %s%shighest leg %s%slowest leg %s", U("Break even: "), gBE > 0 ? DoubleToString(gBE, _Digits) : "hedged (net 0)", sp,
           gTgtPx > 0 ? DoubleToString(gTgtPx, _Digits) : "-", sp, DoubleToString(gHiOpen, _Digits), sp, DoubleToString(gLoOpen, _Digits)) : U("Break even: ") + "-", TH.text);
   else
   TLbl(5, gN > 0 ? StringFormat("%sBUY line %s%sSELL line %s%sbuy TP %s%ssell TP %s", U("Zone: "), DoubleToString(gBuyLine, _Digits), sp, DoubleToString(gSellLine, _Digits), sp,
        DoubleToString(gBuyLine + InpTPPts * gPt, _Digits), sp, DoubleToString(gSellLine - InpTPPts * gPt, _Digits)) : U("Zone: ") + "-", TH.text);
   if(InpCoreMode == CM_PYRAMID)
      TLbl(6, StringFormat("%starget $%.2f per 0.01 open lots (min $%.2f)%s%s%sequity stop %s", U("4 Basket exit: "), InpPyrTargetPer001, InpPyrMinTargetUSD, sp,
           InpPyrCloseAtTarget ? "close at once" : StringFormat("then TRAIL, close if profit drops $%.2f per 0.01", InpPyrTrailDropPer001), sp, InpEquityStopPct > 0 ? DoubleToString(InpEquityStopPct, 0) + "%" : "off"), TH.text);
   else
   TLbl(6, StringFormat("%s%.2f per 0.01 first lot%s%s%sequity stop %s", U("4 Basket exit: "), InpTargetPer001, sp, InpTrailBasket ? StringFormat("trail lock %.0f%%", InpTrailLockPct) : "close all at once", sp,
        InpEquityStopPct > 0 ? DoubleToString(InpEquityStopPct, 0) + "%" : "off"), TH.text);
   TLbl(7, StringFormat("%scycles %d%swon %d%scut %d%sday P/L %.2f%sspread %.0f%s%s", U("Today: "), gCyclesToday, sp, gWinsToday, sp, gCutsToday, sp, gDayPnL, sp, gSpreadPts,
        gHalted ? " | HALTED" : "", gPaused ? " | PAUSED" : ""), gDayPnL >= 0 ? TH.good : TH.warn);
   TLbl(8, U("Last block: ") + gBlockTxt, gBlockTxt == "OK" || gBlockTxt == "-" ? TH.dim : TH.warn);
   string nw = "news: off";
   if(InpUseNews) nw = gNewsBlock ? "NEWS BLOCK " + gNextNewsTitle : (gNextNewsT > 0 ? "next " + gNextNewsTitle + " in " + Countdown((int)(gNextNewsT - TimeCurrent())) : "no news loaded (" + IntegerToString(ArraySize(gNT)) + ")");
   TLbl(9, U("News: ") + nw + " (blocks new cycles only)", gNewsBlock ? TH.warn : TH.dim);
   MqlDateTime d; TimeToStruct(TimeCurrent(), d);
   bool fri = InpFridayStop && d.day_of_week == 5 && d.hour >= InpFridayStopHour, hol = InpUseCMEHolidays && IsCMEHoliday(TimeCurrent());
   TLbl(10, StringFormat("%sFriday %s%sCME %s%sbuy time %s%ssell time %s%sfirst lot %.2f", U("Add-ons: "), fri ? "STOP" : "ok", sp, hol ? "HOLIDAY" : "ok", sp, InpUseBuySeedTime ? InpBuySeedStart + "-" + InpBuySeedEnd : "off", sp,
        InpUseSellSeedTime ? InpSellSeedStart + "-" + InpSellSeedEnd : "off", sp, FirstLot()), (fri || hol) ? TH.warn : TH.dim);
   TLbl(11, SessText(), gUseSess ? TH.accent : TH.dim);
   DrawSessButtons(12);
   ThemeButton(12);
   int by = InpDashY + 8 + 13 * RowH();
   XButton("CLOSE", "CLOSE ALL", InpDashX + 8, by, 110, C'170,40,40');
   XButton("PAUSE", gPaused ? "RESUME NEW CYCLES" : "PAUSE NEW CYCLES", InpDashX + 124, by, 150, gPaused ? C'40,120,40' : C'90,90,40');
   double bal = AccountInfoDouble(ACCOUNT_BALANCE), eq = AccountInfoDouble(ACCOUNT_EQUITY), dd = bal > 0 ? (bal - eq) / bal * 100 : 0;
   TLbl(14, StringFormat("%s%.2f%sequity %.2f%sDD %.2f%%", U("Balance: "), bal, sp, eq, sp, dd), dd > 10 ? TH.warn : TH.text);
   TLbl(15, StringFormat("%s%s%sGMT %s%slast: %.80s", U("Server: "), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), sp, TimeToString(GMTNow(), TIME_MINUTES), sp, gLastSignal), TH.dim);
  }

void DrawLines()
  {
   if(!gDraw) return;
   if(InpCoreMode == CM_PYRAMID)
     {
      bool p = gN > 0;
      HL("BE",   p ? gBE : 0, InpBEClr, 3, STYLE_SOLID, "IRONWALL break-even price (all positions)");
      HL("TGT",  p ? gTgtPx : 0, gNetLots > 0 ? InpBuyTPClr : InpSellTPClr, 4, STYLE_SOLID, "IRONWALL basket target price");
      HL("PUP",  p && (InpPyrBothWays || gLegs[0].dir > 0) && gN < InpPyrMaxLegs ? gHiOpen + InpPyrStepPts * gPt : 0, clrDodgerBlue, 1, STYLE_DOT, "next pyramid BUY");
      HL("PDN",  p && (InpPyrBothWays || gLegs[0].dir < 0) && gN < InpPyrMaxLegs ? gLoOpen - InpPyrStepPts * gPt : 0, clrOrangeRed, 1, STYLE_DOT, "next pyramid SELL");
      return;
     }
   static double lb = -1, ls = -1;
   if(gBuyLine == lb && gSellLine == ls) return;
   lb = gBuyLine; ls = gSellLine;
   bool on = gN > 0;
   HL("ZBUY",  on ? gBuyLine : 0,  clrDodgerBlue, 3, STYLE_SOLID, "IRONWALL buy line (hedge buys open here)");
   HL("ZSELL", on ? gSellLine : 0, clrOrangeRed,  3, STYLE_SOLID, "IRONWALL sell line (hedge sells open here)");
   HL("BTP",   on ? gBuyLine + InpTPPts * gPt : 0,  InpBuyTPClr,  4, STYLE_SOLID, "Buy TP line");
   HL("STP",   on ? gSellLine - InpTPPts * gPt : 0, InpSellTPClr, 4, STYLE_SOLID, "Sell TP line");
  }
//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   string su = _Symbol; StringToUpper(su);
   bool gold = StringFind(su, "XAU") >= 0 || StringFind(su, "GOLD") >= 0;
   if(!gold) Print("NOTE: built for XAUUSD - point inputs use $0.01 for gold, symbol point otherwise.");
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     { Alert("SRK IRONWALL needs a HEDGING account (buy and sell open together). This account is netting."); return INIT_FAILED; }
   gPt     = gold ? 0.01 : _Point;
   gMagic  = InpMagic;
   PFX     = "SRKIW_";
   gPip    = PipSize();
   gFill   = GetFilling();
   gTester = (bool)MQLInfoInteger(MQL_TESTER);
   gDraw   = !gTester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   gGV     = "SRKIW_" + _Symbol + "_" + IntegerToString(InpMagic) + "_";
   gVPL    = VPL();
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpSlippage);
   trade.SetTypeFilling(gFill);
   hEMA = iMA(_Symbol, InpEntryTF, MathMax(2, InpEMAPeriod), 0, MODE_EMA, PRICE_CLOSE);
   hRSI = iRSI(_Symbol, InpEntryTF, MathMax(2, InpRSIPeriod), PRICE_CLOSE);
   if(hEMA == INVALID_HANDLE || hRSI == INVALID_HANDLE) { Print("indicator handles failed"); return INIT_FAILED; }
   SetTheme(GlobalVariableCheck(gGV + "THEME") && !gTester && UninitializeReason() != REASON_PARAMETERS ? (int)GlobalVariableGet(gGV + "THEME") : (int)InpTheme);
   gPaused = !gTester && GVG("PAUSE") > 0;
   UpdateGMTOffset();
   LoadSess();
   if(InpUseNews) { if(gTester) LoadNewsCSV(); else LoadNewsLive(); }
   if(!gTester && Period() != InpEntryTF) Print("TIP: attach to a ", EnumToString(InpEntryTF), " chart.");
   gDayKey = 0;
   ReadCycle();
   BuildPlan();
   EventSetTimer(1);
   Print("SRK IRONWALL v1.01 started | core ", InpCoreMode == CM_PYRAMID ? "PYRAMID GRID" : "ZONE RECOVERY", " | ", FlashName(), " | plan: ", gPlanTxt);
   if(gN > 0) Print("Resumed open cycle: ", gN, " legs");
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hEMA != INVALID_HANDLE) IndicatorRelease(hEMA);
   if(hRSI != INVALID_HANDLE) IndicatorRelease(hRSI);
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   if(gTester) return;
   static datetime lastOff = 0;
   if(TimeCurrent() - lastOff > 3600) { UpdateGMTOffset(); lastOff = TimeCurrent(); BuildPlan(); }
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
   gSpreadPts = (SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID)) / gPt;
   ReadCycle();
   Guards();
   datetime bt = iTime(_Symbol, InpEntryTF, 0);
   if(bt != gEntryBar && bt > 0) { gEntryBar = bt; OnNewBar(); ReadCycle(); }
   ManageCycle();
   DrawLines();
   DrawDashboard();
  }

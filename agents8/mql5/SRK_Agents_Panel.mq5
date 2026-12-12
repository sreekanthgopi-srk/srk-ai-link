//+------------------------------------------------------------------+
//|                                          SRK_Agents_Panel.mq5    |
//|  Chart panel for the SRK Gold 8-Agent Python system.             |
//|  - Reads srk_agents_panel.txt (Common\Files) written by Python   |
//|    every second: dashboard rows + bold Buy TP / Sell TP / BE /   |
//|    SL / pending lines.                                           |
//|  - Clickable buttons: SESSIONS master, Sydney, Tokyo, London,    |
//|    New York, Overlap, PAUSE, FLATTEN (2 clicks) -> written to    |
//|    srk_agents_control.txt for Python.                            |
//|  - Exports high-impact MT5 calendar events every 30 min to       |
//|    SRK_News_Live.csv (Python has no calendar API).               |
//|  This EA places NO trades. Attach it to the XAUUSD chart.        |
//+------------------------------------------------------------------+
#property copyright "SRK ALGOS"
#property version   "1.00"
#property description "SRK Agents Panel: dashboard, bold TP/BE lines, session/pause/flatten buttons and calendar export for the SRK Gold 8-Agent Python system. Places no trades."

input string InpPanelFile    = "srk_agents_panel.txt";   // Panel file from Python (Common\Files)
input string InpControlFile  = "srk_agents_control.txt"; // Control file for Python (Common\Files)
input bool   InpExportNews   = true;                     // Export MT5 calendar for Python
input string InpNewsFile     = "SRK_News_Live.csv";      // Calendar export file (Common\Files)
input int    InpDashX        = 10;                       // Dashboard X
input int    InpDashY        = 25;                       // Dashboard Y
input int    InpFontSize     = 9;                        // Dashboard font size
input string InpFont         = "Consolas";               // Dashboard font
input color  InpBg           = C'16,20,28';              // Dashboard background
input color  InpBorder       = C'70,80,100';             // Dashboard border
input color  InpBuyTPClr     = clrLime;                  // Buy TP line (bold)
input color  InpSellTPClr    = clrTomato;                // Sell TP line (bold)
input color  InpBEClr        = clrGold;                  // Break-even / average entry line (bold)
input color  InpSLClr        = clrRed;                   // SL lines
input color  InpPendClr      = clrDodgerBlue;            // Pending order lines
input int    InpTPWidth      = 4;                        // TP / BE line width

string PFX = "SRKAP_";
string gBtn[8]  = {"SESSIONS", "SYDNEY", "TOKYO", "LONDON", "NEWYORK", "OVERLAP", "PAUSE", "FLATTEN"};
string gCap[8]  = {"SESSIONS", "SYDNEY", "TOKYO", "LONDON", "NEW YORK", "OVERLAP", "PAUSE", "FLATTEN"};
bool   gState[8];
bool   gStateLoaded = false;
datetime gFlattenArm = 0;
long   gFlattenStamp = 0;
datetime gLastNews = 0;
datetime gLastRead = 0;
int    gRows = 0;

//--- line helper
void HL(string name, double price, color clr, int width, ENUM_LINE_STYLE st, string tip)
  {
   string n = PFX + "L_" + name;
   if(price <= 0) { ObjectDelete(0, n); return; }
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, false);
     }
   ObjectSetDouble(0, n, OBJPROP_PRICE, price);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, n, OBJPROP_STYLE, st);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip + " " + DoubleToString(price, _Digits));
  }

color RowColor(string c)
  {
   if(c == "G") return clrLime;
   if(c == "R") return clrTomato;
   if(c == "Y") return clrGold;
   if(c == "C") return clrAqua;
   if(c == "S") return clrSilver;
   return clrWhite;
  }

int RowH() { return InpFontSize + 8; }

void Label(int row, string txt, color clr)
  {
   string n = PFX + "R" + IntegerToString(row);
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX + 10);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, InpDashY + 8 + row * RowH());
   ObjectSetString(0, n, OBJPROP_FONT, row == 0 ? InpFont + " Bold" : InpFont);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, InpFontSize);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
  }

void Background(int rows)
  {
   string n = PFX + "BG";
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, InpDashY);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, 1000);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, (rows + 2) * RowH() + 18);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, InpBg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, InpBorder);
  }

void DrawButtons()
  {
   int y = InpDashY + 10 + MathMax(gRows, 1) * RowH();
   for(int i = 0; i < 8; i++)
     {
      string n = PFX + "B_" + gBtn[i];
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
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, InpDashX + 10 + i * 112);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, n, OBJPROP_XSIZE, 106);
      ObjectSetInteger(0, n, OBJPROP_YSIZE, 20);
      string cap = gCap[i];
      color bg = gState[i] ? C'0,120,60' : C'90,30,30';
      if(i == 6) { cap = gState[i] ? "PAUSED" : "PAUSE"; bg = gState[i] ? C'150,100,0' : C'40,60,90'; }
      if(i == 7) { bool armed = gFlattenArm > 0 && TimeLocal() - gFlattenArm <= 5; cap = armed ? "CONFIRM?" : "FLATTEN"; bg = armed ? C'200,0,0' : C'110,20,20'; }
      if(i >= 1 && i <= 5) cap = gCap[i] + (gState[i] ? " ON" : " OFF");
      if(i == 0) cap = "SESSIONS " + (gState[0] ? "ON" : "OFF");
      ObjectSetString(0, n, OBJPROP_TEXT, cap);
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
      ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(0, n, OBJPROP_STATE, false);
     }
  }

void WriteControl()
  {
   int h = FileOpen(InpControlFile, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
   if(h == INVALID_HANDLE) { Print("Control file write failed: ", GetLastError()); return; }
   for(int i = 0; i < 7; i++) FileWriteString(h, gBtn[i] + "=" + (gState[i] ? "1" : "0") + "\r\n");
   FileWriteString(h, "FLATTEN=" + IntegerToString(gFlattenStamp) + "\r\n");
   FileClose(h);
  }

//--- read Python's panel file
void ReadPanel()
  {
   int h = FileOpen(InpPanelFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      Label(0, "SRK Agents Panel: waiting for Python (" + InpPanelFile + " in Common\\Files) - start main.py", clrGold);
      gRows = 1; Background(1); DrawButtons();
      return;
     }
   double bTP = 0, sTP = 0, bBE = 0, sBE = 0, bSL = 0, sSL = 0, bP = 0, sP = 0;
   int rows = 0;
   string sessKeys[6] = {"SESSIONS", "SYDNEY", "TOKYO", "LONDON", "NEWYORK", "OVERLAP"};
   bool fileSess[6]; bool haveSess = false;
   ArrayInitialize(fileSess, false);
   while(!FileIsEnding(h))
     {
      string line = FileReadString(h);
      int eq = StringFind(line, "=");
      if(eq <= 0) continue;
      string k = StringSubstr(line, 0, eq), v = StringSubstr(line, eq + 1);
      if(k == "BUY_TP") bTP = StringToDouble(v);
      else if(k == "SELL_TP") sTP = StringToDouble(v);
      else if(k == "BUY_BE") bBE = StringToDouble(v);
      else if(k == "SELL_BE") sBE = StringToDouble(v);
      else if(k == "BUY_SL") bSL = StringToDouble(v);
      else if(k == "SELL_SL") sSL = StringToDouble(v);
      else if(k == "BUY_PEND") bP = StringToDouble(v);
      else if(k == "SELL_PEND") sP = StringToDouble(v);
      else if(k == "ROWS") rows = (int)StringToInteger(v);
      else if(StringSubstr(k, 0, 3) == "ROW")
        {
         int r = (int)StringToInteger(StringSubstr(k, 3));
         int bar = StringFind(v, "|");
         string c = bar > 0 ? StringSubstr(v, 0, bar) : "W";
         string t = bar > 0 ? StringSubstr(v, bar + 1) : v;
         Label(r, t, RowColor(c));
        }
      else
         for(int i = 0; i < 6; i++) if(k == sessKeys[i]) { fileSess[i] = (v == "1"); haveSess = true; }
     }
   FileClose(h);
   if(!gStateLoaded && haveSess)
     {
      for(int i = 0; i < 6; i++) gState[i] = fileSess[i];
      gStateLoaded = true;
     }
   for(int r = rows; r < 30; r++) ObjectDelete(0, PFX + "R" + IntegerToString(r));
   gRows = rows;
   Background(rows);
   HL("BUY_TP", bTP, InpBuyTPClr, InpTPWidth, STYLE_SOLID, "Buy TP");
   HL("SELL_TP", sTP, InpSellTPClr, InpTPWidth, STYLE_SOLID, "Sell TP");
   HL("BUY_BE", bBE, InpBEClr, InpTPWidth, STYLE_SOLID, "Buy BE / avg entry");
   HL("SELL_BE", sBE, InpBEClr, InpTPWidth, STYLE_SOLID, "Sell BE / avg entry");
   HL("BUY_SL", bSL, InpSLClr, 2, STYLE_DASH, "Buy SL");
   HL("SELL_SL", sSL, InpSLClr, 2, STYLE_DASH, "Sell SL");
   HL("BUY_PEND", bP, InpPendClr, 2, STYLE_DOT, "Buy pending");
   HL("SELL_PEND", sP, InpPendClr, 2, STYLE_DOT, "Sell pending");
   DrawButtons();
  }

//--- export high-impact calendar (server time) for Python
void ExportNews()
  {
   MqlCalendarValue vals[];
   int n = CalendarValueHistory(vals, TimeTradeServer() - 86400, TimeTradeServer() + 7 * 86400, NULL, NULL);
   if(n <= 0) { Print("Calendar: no events returned (", GetLastError(), ")"); return; }
   int h = FileOpen(InpNewsFile, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ);
   if(h == INVALID_HANDLE) { Print("Calendar file write failed: ", GetLastError()); return; }
   int w = 0;
   for(int i = 0; i < n; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev)) continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
      MqlCalendarCountry c;
      if(!CalendarCountryById(ev.country_id, c)) continue;
      string title = ev.name;
      StringReplace(title, ",", " ");
      StringReplace(title, ";", " ");
      FileWriteString(h, TimeToString(vals[i].time, TIME_DATE | TIME_MINUTES) + "," + c.currency + ",HIGH," + title + "\r\n");
      w++;
     }
   FileClose(h);
   Print("SRK Agents Panel: exported ", w, " high-impact events to Common\\Files\\", InpNewsFile);
  }

int OnInit()
  {
   ArrayInitialize(gState, false);
   gState[2] = true; gState[3] = true; gState[4] = true;     // Tokyo, London, New York on (sessions master off)
   EventSetTimer(1);
   if(InpExportNews) { ExportNews(); gLastNews = TimeLocal(); }
   ReadPanel();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
  }

void OnTimer()
  {
   ReadPanel();
   if(InpExportNews && TimeLocal() - gLastNews >= 1800) { ExportNews(); gLastNews = TimeLocal(); }
  }

void OnTick() { }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   for(int i = 0; i < 8; i++)
     {
      if(sparam != PFX + "B_" + gBtn[i]) continue;
      gStateLoaded = true;
      if(i == 7)
        {
         if(gFlattenArm > 0 && TimeLocal() - gFlattenArm <= 5)
           {
            gFlattenStamp = (long)TimeLocal();
            gFlattenArm = 0;
            Print("SRK Agents Panel: FLATTEN sent to Python");
           }
         else gFlattenArm = TimeLocal();
        }
      else gState[i] = !gState[i];
      WriteControl();
      DrawButtons();
      ChartRedraw();
      return;
     }
  }

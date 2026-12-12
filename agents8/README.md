# SRK Gold 8-Agent System (Python + MT5)

XAUUSD on M1/M5, Exness hedging account, 0.01 lot, with session logic in GMT+3 (Bahrain).
There are 8 agents in a strict pipeline, and they pass Pydantic messages to each other.
Agents 1–6 analyse the market every 5 seconds and on every new M1 bar. The execution agent runs every 200 ms and never calls an LLM.

| Step | Agent | File | Output |
|---|---|---|---|
| 1 | ChartReaderAgent | agents/chart_reader.py | ChartSnapshot |
| 2 | RegimeClassifierAgent (rules or LLM) | agents/regime_classifier.py | RegimeReport |
| 3 | NewsSpreadSentinelAgent + add-ons | agents/news_sentinel.py | EnvironmentStatus |
| 4 | StrategyRouterAgent (rules or LLM) | agents/strategy_router.py | StrategyDirective |
| 5 | ParameterTunerAgent | agents/parameter_tuner.py | TradeBlueprint |
| 6 | RiskManagerAgent (absolute veto) | agents/risk_manager.py | RiskVerdict |
| 7 | ExecutionEngineAgent (200 ms) | agents/execution_engine.py | orders, OCO, BE, trailing |
| 8 | PerformanceAuditorAgent | agents/auditor.py | SQLite + CSV journal, cooldowns |

## Setup (Windows VPS)
1. Install **Python 3.11 or 3.12 (64-bit)** and tick "Add to PATH".
2. Double-click `install.bat`.
3. In MT5, log in to your Exness **hedging** account, open an XAUUSDm chart and turn on **Algo Trading**.
4. Copy `mql5/SRK_Agents_Panel.mq5` to `MQL5/Experts`, compile it with F7 and attach it to the XAUUSDm chart.
   The panel draws the dashboard, the bold Buy TP / Sell TP / BE lines and these buttons: Sessions, Sydney, Tokyo, London, New York, Overlap, Pause and Flatten (Flatten needs two clicks).
   It also exports the MT5 news calendar for Python. **The panel places no trades.**
5. Double-click `run_system.bat`. It starts with `DRY_RUN = True`, which is paper trading on live prices.
6. To trade for real, set `DRY_RUN = False` in `config.py`, but only after testing.

## Backtest (replay)
- In MT5, open View → Symbols → Bars, choose XAUUSDm M1 and export it to `data/XAUUSD_M1.csv`.
- Run `run_backtest.bat`, or `python main.py --replay data\XAUUSD_M1.csv`.
- For news in a backtest, put `SRK_News_History.csv` (from your SRK_NewsExport script) in `data/`.
- A sample with 10 days of gold M1 data is included: `python main.py --replay data\XAUUSD_M1_sample.csv`.
- Limitation: the replay builds only 4 ticks from each M1 bar, so stop fills and slippage are rough.
  Treat it as a logic check, not as an MT5 "real ticks" test.

## Standard add-ons (all in config.py)
- Friday stop
- Buy and sell entry time windows, each with an on/off switch
- CME holidays 2026–2036, calculated automatically
- High-impact news filter, with a Global toggle and a currency list. Sources: MT5 calendar (through the panel), ForexFactory, manual times, and SRK_News_History.csv in backtests
- Countdown to the next news event on the dashboard
- Trading sessions (Sydney / Tokyo / London / New York / Overlap), each with GMT times and its own lot, plus clickable buttons
- Grid lot modes: Fixed / Linear / Martingale / Fibonacci / Linear+Marti / Linear+Fib
- Pair close (best + worst trade), default off
- Automatic gold symbol and digits detection (Exness XAUUSDm 3 digits, VT Markets)
- FOK → IOC → RETURN order filling fallback
- Stale-tick guard
- Full dashboard with bold lines

## LLM mode (optional)
Set `REGIME_MODE = "LLM"` and/or `ROUTER_MODE = "LLM"`. Put the API key **only** in a Windows environment variable:
`setx ANTHROPIC_API_KEY "..."` (or `OPENAI_API_KEY`). **Never write the key in a file or paste it in chat.**
If the API is slower than 1.5 s or returns bad JSON, the agents fall back to the rules automatically.
The hard rules still apply after the LLM: freeze, choppy, news window, and every risk check.

## How unclear parts of the spec are handled
- **News spread:** the two thresholds overlap. Inside the news window, a spread above $0.50 gives HARD_FREEZE. Otherwise it gives NEWS_WIDE_BRACKET, with a spread ceiling of $0.80.
  The wide bracket is ±450 points, SL 500 points, TP 1000 points, and it expires after 5 min.
- **UNDEFINED regime:** if none of the 4 regime rules is fully met, the system stands by.
- **Trend pullback entry:** the price must come back within 0.5×ATR of the BB middle. The entry is then a Buy Stop above the high of the last 3 M1 bars (mirrored for sells).
  The SL is 1.5×ATR. Break-even is set at +5 points once profit reaches 1×ATR, then the SL trails 1.5×ATR behind the peak.
- **Bounded grid:** up to 3 limit orders per side, spaced 1.2×ATR apart, with TP at the range midpoint.
  Each order also has a hard SL 1.5×ATR beyond the last level, and the basket SL is $12.
- **Transitions:** going from a quiet range into a breakout closes the grid and fade trades first. The same cleanup happens at 09:45 GMT+3 before London opens.
- **Cooldown:** 3 stop-outs in a row in VOLATILE_BREAKOUT pause the breakout strategy for 15 min.

## Output files (`runtime/`)
- `srk_agents_journal.sqlite`, with tables `trades` and `decisions`
- `srk_agents_trades.csv`: regime, strategy, spread at entry, slippage, MAE and net P/L for each trade
- `srk_agents_decisions.csv`
- A summary by regime and strategy is printed every hour and when you stop the program (Ctrl+C).

# SRK Live AI Link

Hourly AI market analysis -> `signals.json` -> read live by SRK Trend Core / SRK Range Core EAs on MT5.

## Modes
| mode  | Trend Core | Range Core |
|-------|-----------|-----------|
| TREND | trades (sides from H4 direction) | no new trades, closes open range trades |
| RANGE | no new trades | trades |
| PAUSE | no new trades | no new trades |

`risk` multiplies the EA lot (0.5 = half size). If the file is older than 180 min, the EAs ignore it and use their own regime.

## Hourly run (scheduled task)
1. Twelve Data `get_time_series` XAU/USD and BTC/USD, interval 1h, outputsize 5000.
2. `python3 gen_signals.py --xau <xau file> --btc <btc file> --out signals.json`
3. Commit + push `signals.json`.

## MT5 setup
Tools > Options > Expert Advisors > Allow WebRequest for `https://raw.githubusercontent.com`.
EA input `InpAILinkURL` = raw link of signals.json.

## v2 - Multi-agent brain (Dec 12, 2026)
The brain picks the trading style that tested best for each market condition:

| Market (agent) | Style | Settings |
|---|---|---|
| H4 TREND | Single breakout trade + trailing runner | SL 3 ATR, TP1 2.5R, runner trails 10-bar H4 low/high |
| Grid-TF RANGE (gold M15 / BTC H1) | LINEAR 4-stage grid basket | lots 1-2-3-4, gap 1.5 ATR, basket TP avg+0.5 ATR (gold) / 0.8 ATR (BTC), last-stage SL 1.5 ATR, closes if its TF turns TREND |
| Neither | PAUSE | no new trades |

Agents: Regime, Bias, Volatility, Style selector, Timing (breakout / grid seed), SL/TP planner, Grid planner, Coordinator (brain) -> Risk veto + Execution + Journal (Executor EA v2).
Files: `srk_orders.csv` (new `GRID` and `AGENTS` lines), `srk_decisions.csv` (brain journal), `srk_journal_<symbol>.csv` (closed trades, from the EA).
Do NOT run SRK_Gold_Range_Grid_EA / SRK_BTC_Range_Grid_v2_EA on the same symbol as Executor v2 (double grid exposure).

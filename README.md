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

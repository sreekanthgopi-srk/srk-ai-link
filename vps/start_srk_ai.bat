@echo off
REM SRK Live AI brain - double-click to start (keep this window open). Restarts itself if it stops.
REM Symbols set for Exness: XAUUSDm and BTCUSDm. Change the names below if yours are different.
cd /d %~dp0
:loop
python srk_ai_live.py --gold XAUUSDm --btc BTCUSDm
echo SRK Live AI stopped - restarting in 30 seconds...
timeout /t 30
goto loop

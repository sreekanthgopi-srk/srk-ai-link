@echo off
REM SRK Live AI - double-click to start (keep this window open). Restarts itself if it stops.
cd /d %~dp0
:loop
python srk_ai_live.py
echo SRK Live AI stopped - restarting in 30 seconds...
timeout /t 30
goto loop

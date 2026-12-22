@echo off
rem Double-click to start the RentEase server.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1" %*
pause
s
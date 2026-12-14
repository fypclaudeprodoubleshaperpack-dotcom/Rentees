@echo off
rem Double-click to run the whole project. Options are passed on, e.g.:  run.bat -App android
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1" %*
if errorlevel 1 pause

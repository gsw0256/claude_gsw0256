@echo off
title AIRFULL server PC - check (read only)
echo.
echo  [Read only] Checking this PC. Nothing will be changed. No restart.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\check.ps1"
echo.
pause

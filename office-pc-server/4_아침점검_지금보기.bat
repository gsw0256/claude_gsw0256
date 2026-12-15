@echo off
title AIRFULL server PC - morning check (view only)
echo.
echo  Checking apps and writing the status file. Apps are NOT started.
echo.
if exist "C:\AirfullServer\scripts\morning_check.ps1" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\AirfullServer\scripts\morning_check.ps1" -NoStart
) else (
  echo  Not installed yet. Run 2 first.
)
echo.
pause

@echo off
title AIRFULL server PC - dry run (does NOT shut down)
echo.
echo  [Dry run] Shows what would happen tonight. The PC will NOT be shut down.
echo  Checking running work for about 10 seconds ...
echo.
if exist "C:\AirfullServer\scripts\night_guard.ps1" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\AirfullServer\scripts\night_guard.ps1" -DryRun
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\night_guard.ps1" -DryRun
)
echo.
pause

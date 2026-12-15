@echo off
title AIRFULL server PC - undo
setlocal
set "DEST=C:\AirfullServer\kit"
if not exist "%DEST%\scripts\uninstall.ps1" (
  if not exist "C:\AirfullServer" mkdir "C:\AirfullServer"
  robocopy "%~dp0." "%DEST%" /E /XD logs state /NFL /NDL /NJH /NJS /NP >nul
)
echo  Opening the undo tool as administrator. Please press "Yes" on the Windows prompt.
powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File C:\AirfullServer\kit\scripts\uninstall.ps1'"
endlocal

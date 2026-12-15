@echo off
title AIRFULL server PC - install
setlocal
set "DEST=C:\AirfullServer\kit"
echo.
echo  Copying kit to %DEST% ...
if not exist "C:\AirfullServer" mkdir "C:\AirfullServer"
robocopy "%~dp0." "%DEST%" /E /XD logs state /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (
  echo  Copy failed. Please check the folder and try again.
  pause
  exit /b 1
)
echo  Opening the installer as administrator. Please press "Yes" on the Windows prompt.
powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File C:\AirfullServer\kit\scripts\install.ps1'"
endlocal

@echo off
title AIRFULL - fix old drive paths in C:\AIRFULL automation
echo.
echo  Shows old I: paths first. Changes only after you press Y. Originals are backed up.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\fix_paths.ps1"

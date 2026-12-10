@echo off
title SOLAR PLANNER PRO - Stop & Remove Background Server Auto-Start
set "STARTUP_LNK=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\SolarPlannerProServer.lnk"
if exist "%STARTUP_LNK%" del /f /q "%STARTUP_LNK%"
powershell -NoProfile -Command "Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }"
echo Stopped background server and removed Windows startup entry.
pause

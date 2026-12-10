@echo off
title SOLAR PLANNER PRO - Install Automatic Background Server
cd /d "%~dp0"

if not exist ".env" (
  copy ".env.example" ".env" >nul
)
if not exist "..\SolarPlantProData\media-cache" mkdir "..\SolarPlantProData\media-cache"
if not exist "..\SolarPlantProBackups\media-cache" mkdir "..\SolarPlantProBackups\media-cache"

if not exist "node_modules\exceljs" (
  echo Installing SOLAR PLANNER PRO server dependencies...
  call npm install
)

echo Configuring silent auto-start on Windows login (no terminal window)...
set "STARTUP_DIR=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "VBS_TARGET=%~dp0start-server-hidden.vbs"
powershell -NoProfile -Command "$ws = New-Object -ComObject WScript.Shell; $s = $ws.CreateShortcut('%STARTUP_DIR%\SolarPlannerProServer.lnk'); $s.TargetPath = 'wscript.exe'; $s.Arguments = '"%VBS_TARGET%"'; $s.WorkingDirectory = '%~dp0'; $s.Save()"

echo Stopping any older server on port 3001...
powershell -NoProfile -Command "Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }"

echo Starting SOLAR PLANNER PRO Server silently in the background...
wscript.exe "%VBS_TARGET%"

echo.
echo DONE! The server is now running silently in the background on Port 3001
echo and will start automatically every time Windows boots (no command window).
echo Logs: %~dp0server-background.log
pause

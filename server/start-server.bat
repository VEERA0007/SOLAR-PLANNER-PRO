@echo off
title SOLAR PLANNER PRO - Standalone Organization Server (Port 3001)
cd /d "%~dp0"
if not exist ".env" (
  copy ".env.example" ".env" >nul
) else (
  powershell -NoProfile -Command "$c = Get-Content '.env' -Raw; if ($c -match 'SOLAR PLANT ONE|SolarPlantOne') { $c = $c -replace 'SOLAR PLANT ONE', 'SOLAR PLANT PRO' -replace 'SolarPlantOne', 'SolarPlantPro'; Set-Content '.env' $c -Encoding UTF8; Write-Host 'Updated .env paths from SOLAR PLANT ONE to SOLAR PLANT PRO.' }"
)
if not exist "..\SolarPlantProData\media-cache" mkdir "..\SolarPlantProData\media-cache"
if not exist "..\SolarPlantProBackups\media-cache" mkdir "..\SolarPlantProBackups\media-cache"
if not exist "node_modules\exceljs" (
  echo Installing / updating SOLAR PLANNER PRO server dependencies...
  call npm install
)
echo Starting SOLAR PLANNER PRO API + Org Sync + Media Cache Server on Port 3001...
call npm start
pause

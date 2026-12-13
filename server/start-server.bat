@echo off
title SOLAR PLANNER PRO - Standalone Organization Server (Port 3001)
cd /d "%~dp0"

if not exist ".env" (
  copy ".env.example" ".env" >nul
) else (
  powershell -NoProfile -Command "$parent=(Resolve-Path '..').Path; $c=Get-Content '.env' -Raw; if($c -match 'D:\SOLAR PLANT PRO|D:\SOLAR PLANT ONE|SolarPlantOne'){ $c=$c -replace 'D:\SOLAR PLANT PRO', $parent -replace 'D:\SOLAR PLANT ONE', $parent -replace 'SolarPlantOne', 'SolarPlantPro'; Set-Content '.env' $c -Encoding UTF8; Write-Host '[INFO] Updated old .env paths to' $parent }"
)

if not exist "..\SolarPlantProData\media-cache" mkdir "..\SolarPlantProData\media-cache"
if not exist "..\SolarPlantProBackups\media-cache" mkdir "..\SolarPlantProBackups\media-cache"

if not exist "node_modules\exceljs" (
  echo Installing / updating SOLAR PLANNER PRO server dependencies...
  call npm install --legacy-peer-deps
)

echo Starting SOLAR PLANNER PRO API + Org Sync + Media Cache Server on Port 3001...
echo Folder: %CD%
set PORT=3001
call npm start
pause

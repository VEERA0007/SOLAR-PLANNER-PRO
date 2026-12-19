@echo off
setlocal enabledelayedexpansion
title Unified Solar Laptop Server (Port 3001)

echo ============================================================================
echo   UNIFIED SOLAR PLANNER LAPTOP SERVER (Port 3001)
echo   Single Authoritative Backend + SQLite Database for:
echo     - Solar Planner      (appId: planner)
echo     - Solar Planner Pro  (appId: planner-pro)
echo ============================================================================
echo.

where node >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Node.js 22+ is required. Download from https://nodejs.org
  pause
  exit /b 1
)

:: ---- Auto-detect primary Unified Laptop Server folder ----
set "UNIFIED_DIR="

if exist "%~dp0..\server.ts" if exist "%~dp0..\src\server\centralAuthDb.ts" (
  for %%I in ("%~dp0..") do set "UNIFIED_DIR=%%~fI"
)
if not defined UNIFIED_DIR if exist "%~dp0server.ts" if exist "%~dp0src\server\centralAuthDb.ts" (
  for %%I in ("%~dp0.") do set "UNIFIED_DIR=%%~fI"
)
if not defined UNIFIED_DIR if exist "%~dp0..\..\SOLAR-PLANNER\server.ts" (
  for %%I in ("%~dp0..\..\SOLAR-PLANNER") do set "UNIFIED_DIR=%%~fI"
)
if not defined UNIFIED_DIR if exist "%~dp0..\server\server.ts" (
  for %%I in ("%~dp0..\server") do set "UNIFIED_DIR=%%~fI"
)
if not defined UNIFIED_DIR (
  for %%D in (
    "D:\SOLAR PLANNER\SOLAR-PLANNER"
    "D:\SOLAR-PLANNER"
    "D:\SOLAR PLANNER PRO\SOLAR-PLANNER-PRO\server"
    "D:\SOLAR-PLANNER-PRO\server"
  ) do (
    if not defined UNIFIED_DIR if exist "%%~D\server.ts" (
      set "UNIFIED_DIR=%%~D"
    )
  )
)

if not defined UNIFIED_DIR (
  echo [ERROR] Could not locate unified server.ts folder.
  pause
  exit /b 1
)

:: ---- Stop any existing listeners on ports 3000 & 3001 ----
echo [INFO] Ensuring only ONE unified backend runs cleanly on port 3001...
powershell -NoProfile -Command "foreach($p in 3000,3001){ Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue } }"

pushd "%UNIFIED_DIR%"
if not exist ".env" if exist ".env.example" copy ".env.example" ".env" >nul
if not exist "node_modules\exceljs" (
  echo [3001] Installing server dependencies...
  call npm install --include=dev --legacy-peer-deps
)
if exist "vite.config.ts" if not exist "dist\index.html" (
  echo [3001] Building Solar Planner web bundle...
  call npm run build
)
popd

echo [3001] Launching SINGLE Unified Laptop Server on http://localhost:3001 ...
start "Unified Solar Laptop Server (Port 3001)" /D "%UNIFIED_DIR%" cmd /k "set PORT=3001&& set NODE_ENV=production&& call npm start"

echo.
echo [INFO] Waiting for unified server to initialize...
timeout /t 4 /nobreak >nul
powershell -NoProfile -Command "$ip=(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch 'Loopback|vEthernet' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1 -ExpandProperty IPAddress); try { $r=Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 'http://127.0.0.1:3001/api/health'; Write-Host \"[OK] Unified Server LIVE -> http://localhost:3001 (LAN: http://${ip}:3001)\" -Fore Green } catch { Write-Host '[STARTING] Server still booting -> check its window' -Fore Yellow }"
echo.
echo Unified laptop backend started on port 3001 (serving both Solar Planner and Solar Planner Pro).
pause

@echo off
setlocal
title Solar Planner Unified Laptop Server (Port 3001)

echo ============================================================================
echo   UNIFIED SOLAR PLANNER LAPTOP SERVER (Port 3001)
echo   Authoritative Server and SQLite DB for:
echo     - Solar Planner      [appId: planner]
echo     - Solar Planner Pro  [appId: planner-pro]
echo ============================================================================
echo.

cd /d "%~dp0"

where node >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Node.js 22+ is required for built-in node:sqlite.
  pause
  exit /b 1
)

if not exist ".env" (
  if exist ".env.example" (
    copy ".env.example" ".env" >nul
    echo [INFO] Created .env from .env.example. Configure CLOUD_OTP_URL, CLOUD_OTP_PUBLIC_KEY, CLOUD_OTP_SYNC_SECRET.
  )
)

if not exist "node_modules\exceljs" (
  echo [INFO] Installing dependencies...
  call npm install --include=dev --legacy-peer-deps
  if errorlevel 1 (
    echo [ERROR] Dependency install failed.
    pause
    exit /b 1
  )
)

echo [INFO] Clearing any old process bound to port 3001...
powershell -NoProfile -Command "Get-NetTCPConnection -LocalPort 3001 -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue }"

set PORT=3001
set NODE_ENV=production
echo [INFO] Starting Unified Laptop Backend on http://0.0.0.0:3001 ...
call npm start
pause

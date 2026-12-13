@echo off
setlocal enabledelayedexpansion
title Solar Planner Dual Server Launcher (Ports 3000 & 3001)

echo ============================================================================
echo   SOLAR PLANNER ^& SOLAR PLANNER PRO - Single-Click Dual Server Launcher
echo   Port 3000 : Solar Planner (Web / Mobile / Desktop Server)
echo   Port 3001 : Solar Planner Pro (API / Excel / Media Server)
echo ============================================================================
echo.

where node >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Node.js 20.19+ or 22 LTS is required. Download from https://nodejs.org
  pause
  exit /b 1
)

:: ---- Auto-detect Port 3000 (SOLAR PLANNER) folder ----
set "APP_3000_DIR="

:: 1. Check relative to this script first (works no matter what you rename the folder to)
if exist "%~dp0..\server.ts" if exist "%~dp0..\vite.config.ts" (
  for %%I in ("%~dp0..") do set "APP_3000_DIR=%%~fI"
)
if not defined APP_3000_DIR if exist "%~dp0server.ts" if exist "%~dp0vite.config.ts" (
  for %%I in ("%~dp0.") do set "APP_3000_DIR=%%~fI"
)
if not defined APP_3000_DIR if exist "%~dp0..\..\SOLAR-PLANNER\server.ts" (
  for %%I in ("%~dp0..\..\SOLAR-PLANNER") do set "APP_3000_DIR=%%~fI"
)
if not defined APP_3000_DIR if exist "%~dp0..\..\..\SOLAR PLANNER\SOLAR-PLANNER\server.ts" (
  for %%I in ("%~dp0..\..\..\SOLAR PLANNER\SOLAR-PLANNER") do set "APP_3000_DIR=%%~fI"
)
if not defined APP_3000_DIR if exist "%~dp0..\..\..\SOLAR PLANNER\server.ts" (
  for %%I in ("%~dp0..\..\..\SOLAR PLANNER") do set "APP_3000_DIR=%%~fI"
)

:: 2. Check common D:\SOLAR PLANNER & legacy D:\SOLAR PLANT paths
if not defined APP_3000_DIR (
  for %%D in (
    "D:\SOLAR PLANNER\SOLAR-PLANNER"
    "D:\SOLAR PLANNER\solar-planner"
    "D:\SOLAR PLANNER"
    "D:\SOLAR-PLANNER"
    "D:\SOLAR PLANT\SOLAR-PLANNER"
    "D:\SOLAR PLANT\solar-plant"
  ) do (
    if not defined APP_3000_DIR if exist "%%~D\server.ts" if exist "%%~D\vite.config.ts" (
      set "APP_3000_DIR=%%~D"
    )
  )
)

:: ---- Auto-detect Port 3001 (SOLAR PLANNER PRO SERVER) folder ----
set "APP_3001_DIR="

:: 1. Check relative to this script first
if exist "%~dp0server.ts" if not exist "%~dp0vite.config.ts" (
  for %%I in ("%~dp0.") do set "APP_3001_DIR=%%~fI"
)
if not defined APP_3001_DIR if exist "%~dp0..\server\server.ts" (
  for %%I in ("%~dp0..\server") do set "APP_3001_DIR=%%~fI"
)
if not defined APP_3001_DIR if exist "%~dp0..\..\SOLAR-PLANNER-PRO\server\server.ts" (
  for %%I in ("%~dp0..\..\SOLAR-PLANNER-PRO\server") do set "APP_3001_DIR=%%~fI"
)
if not defined APP_3001_DIR if exist "%~dp0..\..\..\SOLAR PLANNER PRO\SOLAR-PLANNER-PRO\server\server.ts" (
  for %%I in ("%~dp0..\..\..\SOLAR PLANNER PRO\SOLAR-PLANNER-PRO\server") do set "APP_3001_DIR=%%~fI"
)
if not defined APP_3001_DIR if exist "%~dp0..\..\..\SOLAR PLANNER PRO\server\server.ts" (
  for %%I in ("%~dp0..\..\..\SOLAR PLANNER PRO\server") do set "APP_3001_DIR=%%~fI"
)

:: 2. Check common D:\SOLAR PLANNER PRO & legacy D:\SOLAR PLANT PRO paths
if not defined APP_3001_DIR (
  for %%D in (
    "D:\SOLAR PLANNER PRO\SOLAR-PLANNER-PRO\server"
    "D:\SOLAR PLANNER PRO\server"
    "D:\SOLAR PLANNER\SOLAR-PLANNER-PRO\server"
    "D:\SOLAR-PLANNER-PRO\server"
    "D:\SOLAR PLANT PRO\SOLAR-PLANNER-PRO\server"
  ) do (
    if not defined APP_3001_DIR if exist "%%~D\server.ts" if not exist "%%~D\vite.config.ts" (
      set "APP_3001_DIR=%%~D"
    )
  )
)

:: ---- Stop any existing listeners on ports 3000 & 3001 to prevent conflicts ----
echo [INFO] Checking for existing processes on ports 3000 and 3001...
powershell -NoProfile -Command "foreach($p in 3000,3001){ Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique | ForEach-Object { Stop-Process -Id $_ -Force -ErrorAction SilentlyContinue } }"

:: ---- 1. Prepare & Launch Port 3000 (Solar Planner) ----
if defined APP_3000_DIR if exist "%APP_3000_DIR%\server.ts" (
  echo.
  echo [3000] Preparing Solar Planner in "%APP_3000_DIR%"...
  pushd "%APP_3000_DIR%"
  findstr /C:"solar-planner-desktop" package.json >nul 2>nul
  if not errorlevel 1 (
    echo [ERROR] "%APP_3000_DIR%\package.json" is the desktop Electron package.json!
    echo [FIX]   Copy the ROOT package.json from solar-planner.zip ^(name: "solar-planner"^), NOT desktop\package.json.
    popd
    goto :after_3000
  )
  if not exist ".env" if exist ".env.example" copy ".env.example" ".env" >nul
  if not exist "node_modules\exceljs" (
    echo [3000] Installing / updating dependencies ^(including express ^& exceljs^)...
    call npm install --legacy-peer-deps
  )
  if not exist "dist\index.html" (
    echo [3000] Building production web bundle...
    call npm run build
  )
  popd
  echo [3000] Launching Solar Planner Server on http://localhost:3000 ...
  start "Solar Planner Server (Port 3000)" /D "%APP_3000_DIR%" cmd /k "set PORT=3000&& set NODE_ENV=production&& node server.ts"
) else (
  echo [WARN] Port 3000 folder not found. Place Solar Planner in D:\SOLAR PLANNER\SOLAR-PLANNER or D:\SOLAR PLANNER.
)
:after_3000

:: ---- 2. Prepare & Launch Port 3001 (Solar Planner Pro Server) ----
if defined APP_3001_DIR if exist "%APP_3001_DIR%\server.ts" (
  echo.
  echo [3001] Preparing Solar Planner Pro Server in "%APP_3001_DIR%"...
  pushd "%APP_3001_DIR%"
  if not exist ".env" if exist ".env.example" copy ".env.example" ".env" >nul
  if exist ".env" (
    powershell -NoProfile -Command "$parent=(Resolve-Path '..').Path; $c=Get-Content '.env' -Raw; if($c -match 'D:\\SOLAR PLANT PRO|D:\\SOLAR PLANT ONE'){ $c=$c -replace 'D:\\SOLAR PLANT PRO', $parent -replace 'D:\\SOLAR PLANT ONE', $parent; Set-Content '.env' $c -Encoding UTF8; Write-Host '[3001] Auto-updated stale .env folder path to' $parent }"
  )
  if not exist "..\SolarPlantProData\media-cache" mkdir "..\SolarPlantProData\media-cache"
  if not exist "..\SolarPlantProBackups\media-cache" mkdir "..\SolarPlantProBackups\media-cache"
  if not exist "node_modules\exceljs" (
    echo [3001] Installing server dependencies...
    call npm install --legacy-peer-deps
  )
  popd
  echo [3001] Launching Solar Planner Pro Server on http://localhost:3001 ...
  start "Solar Planner Pro Server (Port 3001)" /D "%APP_3001_DIR%" cmd /k "set PORT=3001&& npm start"
) else (
  echo [WARN] Port 3001 folder not found. Place Solar Planner Pro in D:\SOLAR PLANNER PRO\SOLAR-PLANNER-PRO or D:\SOLAR PLANNER\SOLAR-PLANNER-PRO.
)

echo.
echo [INFO] Waiting for both servers to initialize...
timeout /t 4 /nobreak >nul
powershell -NoProfile -Command "$ip=(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch 'Loopback|vEthernet' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1 -ExpandProperty IPAddress); foreach($p in 3000,3001){ try { $r=Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 \"http://127.0.0.1:$p/api/health\"; Write-Host \"[OK] Port $p LIVE -> http://localhost:$p (LAN: http://${ip}:$p)\" -Fore Green } catch { Write-Host \"[STARTING] Port $p still booting -> check its window\" -Fore Yellow } }"
echo.
echo Both servers started. Close this window anytime; keep the two server windows open.
pause

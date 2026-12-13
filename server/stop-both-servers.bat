@echo off
title Stop Solar Planner Servers (Ports 3000 & 3001)
echo Stopping Solar Planner (Port 3000) and Solar Planner Pro Server (Port 3001)...
powershell -NoProfile -Command "foreach($p in 3000,3001){ $pids = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -ExpandProperty OwningProcess -Unique; if($pids){ foreach($id in $pids){ Stop-Process -Id $id -Force -ErrorAction SilentlyContinue; Write-Host \"Stopped Port $p (PID $id)\" -Fore Green } } else { Write-Host \"Port $p was not running.\" -Fore Yellow } }"
pause

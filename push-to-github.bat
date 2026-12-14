@echo off
cd /d "%~dp0"
if not exist ".git" git init
git branch -M main
git remote remove origin 2>nul
git remote add origin https://github.com/VEERA0007/SOLAR-PLANNER-PRO.git
git add .
git commit -m "Update Solar Planner Pro"
git push -u origin main --force
pause

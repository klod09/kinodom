@echo off
chcp 65001 >nul
cd /d "%~dp0"
where node >nul 2>nul
if errorlevel 1 (
  echo Для запуска установите Node.js LTS с https://nodejs.org/
  pause
  exit /b 1
)
echo Откройте http://localhost:4173 в браузере.
node server.mjs
pause

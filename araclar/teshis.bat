@echo off
chcp 65001 >nul
title Android Teshis Araci
cd /d "%~dp0"
if not exist "%~dp0teshis.ps1" (
  echo teshis.ps1 bulunamadi. teshis.bat ile ayni klasore koyun.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0teshis.ps1"
echo.
pause

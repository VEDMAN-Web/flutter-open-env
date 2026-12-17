@echo off
title Live phone
cd /d "%~dp0"
where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter is not installed on this computer, or Windows cannot find it.
  echo Ask Claude: "help me install Flutter for the live phone".
  pause
  exit /b 1
)
echo Keep this window open while you work. Close it to stop.
echo.
start "" cmd /c "timeout /t 6 /nobreak >nul & start "" http://localhost:4321"
if "%~1"=="" (
  call dart live\phone.dart
) else (
  call dart live\phone.dart "%~1"
)
pause

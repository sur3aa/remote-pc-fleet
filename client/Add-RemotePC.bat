@echo off
:: Double-click on a new PC. Asks for admin rights, then runs Add-RemotePC.ps1.
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Add-RemotePC.ps1"
pause

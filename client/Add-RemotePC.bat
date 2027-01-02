@echo off
:: Double-click on a new PC. Asks for admin rights, then runs Add-RemotePC.ps1.
:: fltmc only works for an admin. "net session" also fails when file sharing is off, which would ask for ever.
fltmc >nul 2>&1
if %errorlevel% neq 0 (
    set "SELF=%~f0"
    powershell -NoProfile -Command "Start-Process -FilePath $env:SELF -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Add-RemotePC.ps1"
pause

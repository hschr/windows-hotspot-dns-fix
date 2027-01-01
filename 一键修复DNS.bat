@echo off
setlocal
if not exist "%~dp0fix-hotspot-dns.ps1" (
    echo [ERROR] fix-hotspot-dns.ps1 not found!
    echo Please EXTRACT/UNZIP the entire ZIP archive FIRST, then double-click this file.
    pause
    exit /b 1
)
set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PSEXE%" set "PSEXE=powershell.exe"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix-hotspot-dns.ps1"
if errorlevel 1 pause

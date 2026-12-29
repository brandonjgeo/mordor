@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Mordor - Launcher

set "HERE=%~dp0"
if not exist "%HERE%scripts\launch-mordor.ps1" (
    echo.
    echo   [!] Please extract the entire Mordor folder first before running Start Mordor.bat.
    echo.
    pause
    exit /b 1
)

set "SYS_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%SYS_PS%" set "SYS_PS=powershell.exe"

"%SYS_PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%HERE%scripts\launch-mordor.ps1" %*
exit /b %ERRORLEVEL%

@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Mordor - Installer
echo.
echo   Mordor - Palantir Foundry API Wrapper (Installer / Updater)
echo   -----------------------------------------------------------
echo.

rem Guard against double-clicking directly inside an unextracted .zip archive
set "HERE=%~dp0"
if not exist "%HERE%scripts\install.ps1" (
    echo   [!] This folder has not been extracted yet.
    echo.
    echo       Windows opened the .zip as a preview and only extracted this .bat file.
    echo       Close this window, right-click the .zip file, choose "Extract All...",
    echo       then open the extracted Mordor folder and double-click "Install Mordor.bat".
    echo.
    pause
    exit /b 1
)

set "SYS_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%SYS_PS%" set "SYS_PS=powershell.exe"

"%SYS_PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%HERE%scripts\install.ps1" %*
set "RC=%ERRORLEVEL%"

echo.
if not "%RC%"=="0" (
    echo   [!] Installation exited with code %RC%. Review the messages above.
    echo.
    pause
    exit /b %RC%
)

echo   [OK] Mordor is installed and ready. Use your Desktop or Start Menu "Mordor" shortcut anytime.
exit /b 0

@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Mordor - Uninstaller

rem Stage to %TEMP% first so deleting %LOCALAPPDATA%\Mordor never deletes the active batch file
if /i not "%MORDOR_UNINSTALL_STAGED%"=="1" (
    set "STAGE=%TEMP%\mordor-uninstall-%RANDOM%%RANDOM%"
    mkdir "%STAGE%\scripts" >nul 2>&1
    copy /y "%~f0" "%STAGE%\Uninstall Mordor.bat" >nul 2>&1
    if exist "%~dp0scripts\uninstall.ps1" (
        copy /y "%~dp0scripts\uninstall.ps1" "%STAGE%\scripts\uninstall.ps1" >nul 2>&1
        copy /y "%~dp0scripts\mordor-common.ps1" "%STAGE%\scripts\mordor-common.ps1" >nul 2>&1
    )
    set "MORDOR_UNINSTALL_STAGED=1"
    if exist "%STAGE%\Uninstall Mordor.bat" (
        "%ComSpec%" /c ""%STAGE%\Uninstall Mordor.bat" %*"
        exit /b %ERRORLEVEL%
    )
)

echo.
echo   Mordor - Uninstaller
echo   --------------------
echo.
echo   [1] Remove Mordor program files ^& shortcuts, KEEP saved Palantir profiles/tokens (default)
echo   [2] Remove EVERYTHING including saved DPAPI profiles and chat history
echo   [Q] Cancel
echo.
set /p "CHOICE=  Choose [1/2/Q] (Enter = 1): "

if /i "%CHOICE%"=="Q" (
    echo.
    echo   Cancelled.
    exit /b 0
)

set "SYS_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%SYS_PS%" set "SYS_PS=powershell.exe"

set "EXTRA_ARG="
if "%CHOICE%"=="2" set "EXTRA_ARG=-WipeSettings"

"%SYS_PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\uninstall.ps1" %EXTRA_ARG%
echo.
pause
exit /b 0

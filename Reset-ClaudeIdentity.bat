@echo off
setlocal
chcp 65001 >nul 2>&1
cd /d "%~dp0"
title Aegis Claude v2.0

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Reset-ClaudeIdentity.ps1" %*
set "EC=%ERRORLEVEL%"

rem The script prompts for Enter itself on a clean exit (0) or partial wipe (2).
rem Any other code means PowerShell could not run it, so hold the window here.
if "%EC%"=="0" goto end
if "%EC%"=="2" goto end
echo.
echo Не удалось запустить сценарий PowerShell (код %EC%). Окно оставлено открытым, чтобы вы могли прочитать сообщение выше.
echo PowerShell could not run the script (code %EC%). The window is kept open so you can read the message above.
pause

:end
endlocal
exit /b %EC%

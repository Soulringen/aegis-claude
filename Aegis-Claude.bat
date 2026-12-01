@echo off
setlocal
chcp 65001 >nul 2>&1
cd /d "%~dp0"
title Aegis Claude v2.0

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Aegis-Claude.ps1" %*
set "EC=%ERRORLEVEL%"

if "%EC%"=="0" goto end
if "%EC%"=="2" goto end
echo.
echo PowerShell завершился с кодом %EC%. Окно оставлено открытым, чтобы вы могли прочитать сообщение выше.
echo PowerShell exited with code %EC%. The window is kept open so you can read the message above.
pause

:end
endlocal
exit /b %EC%

@echo off
title Input Relay
setlocal DisableDelayedExpansion
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Cambio.ps1" -Modo Desinstalar
set "resultado=%errorlevel%"
echo.
pause
exit /b %resultado%

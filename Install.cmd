@echo off
title CD Game Launcher
if not exist "%~dp0app\install.ps1" goto notextracted
rem Full path, so a fake powershell.exe in this folder is never run.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\install.ps1"
if errorlevel 1 goto failed
exit /b 0

:notextracted
echo Some files are missing. This usually means Install was opened from inside the zip.
echo.
echo   1. Close this window.
echo   2. Right-click the zip you downloaded and choose Extract All.
echo   3. Open the extracted folder and double-click Install there.

:failed
echo.
pause
exit /b 1

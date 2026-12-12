@echo off
rem Runs all project SQL scripts against the local SQL Server (Windows login).
rem Output: results\  and  plans\   Takes about 15-30 minutes. Leave the PC alone meanwhile.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\run_benchmark.ps1"
echo.
echo Finished. Output is in the results folder. You can close this window.
pause

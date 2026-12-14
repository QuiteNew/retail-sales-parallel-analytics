@echo off
rem Full, verified backup of RetailSalesDW, zipped for submission: backups\RetailSalesDW_backup.zip
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\backup_database.ps1"
echo.
pause

@echo off
chcp 65001 >nul
echo ====================================================================
echo   KHOI TAO FLIGHT_DW & DEPLOY SSAS FLIGHTCUBE TU DONG (1-CLICK)
echo ====================================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup-All.ps1"
echo.
if %ERRORLEVEL% NEQ 0 (
    echo [LOI] Qua trinh cai dat gap loi. Hay xem dong thong bao mau do o tren.
) else (
    echo [THANH CONG] Bay gio ban co the mo SSIS.slnx (tab Browser) va Excel PivotTable!
)
echo.
pause

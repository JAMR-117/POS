@echo off
chcp 65001 >nul
title POS Cerrajería - Detener Sistema

echo ============================================================
echo         DETENIENDO SISTEMA POS COMPLETO (BACKEND Y CLIENTE)
echo ============================================================

echo Deteniendo backend Go...
taskkill /F /IM pos_backend.exe /T >nul 2>&1

echo Deteniendo procesos Flutter / Dart...
taskkill /F /IM dart.exe /T >nul 2>&1

echo Liberando puerto 3000...
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":3000" ^| findstr "LISTENING"') do (
    taskkill /F /PID %%a >nul 2>&1
)

echo ============================================================
echo [OK] Todas las instancias del sistema POS han sido detenidas.
echo ============================================================
timeout /t 2 /nobreak >nul
exit /b 0

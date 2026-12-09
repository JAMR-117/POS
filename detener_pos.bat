@echo off
title POS Cerrajeria - Detener Sistema

echo ============================================================
echo         DETENIENDO SISTEMA POS COMPLETO (BACKEND Y CLIENTE)
echo ============================================================

echo Deteniendo backend Go y servidor web local...
taskkill /F /IM pos_backend.exe /T >nul 2>&1
taskkill /F /IM pos_web_server.exe /T >nul 2>&1

echo Deteniendo procesos Flutter / Dart...
taskkill /F /IM dart.exe /T >nul 2>&1
taskkill /F /IM dartvm.exe /T >nul 2>&1

echo Liberando puertos 3000 y 8080...
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":3000 " ^| findstr "LISTENING"') do (
    taskkill /F /PID %%a >nul 2>&1
)
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":8080 " ^| findstr "LISTENING"') do (
    taskkill /F /PID %%a >nul 2>&1
)

echo ============================================================
echo [OK] Todas las instancias del sistema POS han sido detenidas.
echo ============================================================
timeout /t 2 /nobreak >nul
exit /b 0

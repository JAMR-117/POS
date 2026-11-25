@echo off
chcp 65001 >nul
title POS Cerrajería - Sistema Completo

echo ============================================================
echo      INICIANDO SISTEMA POS CERRAJERÍA OFFLINE-FIRST
echo ============================================================

echo [1/5] Cerrando instancias previas y liberando puertos...
taskkill /F /IM pos_backend.exe /T >nul 2>&1
taskkill /F /IM dart.exe /T >nul 2>&1

:: Liberar puerto 3000 si quedo tomado por algun proceso zombie
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":3000" ^| findstr "LISTENING"') do (
    taskkill /F /PID %%a >nul 2>&1
)

echo [2/5] Verificando contenedor Docker de PostgreSQL...
docker start pos-postgres >nul 2>&1

echo [3/5] Arrancando Servidor Backend Go...
cd /d "C:\POS\backend"
start "POS Backend Server" /min "C:\POS\backend\pos_backend.exe"

echo [4/5] Esperando inicializacion del Backend...
timeout /t 2 /nobreak >nul

echo [5/5] Levantando Cliente Flutter Web en puerto fijo 3000...
echo (Instancia unica en navegador, base de datos IndexedDB persistente)
cd /d "C:\POS\client"
flutter run -d chrome --web-port 3000 --web-browser-flag "--disable-session-crashed-bubble" --web-browser-flag "--no-first-run"

pause

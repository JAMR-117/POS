@echo off
chcp 65001 >nul
title POS Cerrajería - Sistema Completo

echo ============================================================
echo      INICIANDO SISTEMA POS CERRAJERÍA OFFLINE-FIRST
echo ============================================================

echo [1/5] Cerrando instancias previas y liberando puertos...
taskkill /F /IM pos_backend.exe /T >nul 2>&1
taskkill /F /IM dart.exe /T >nul 2>&1

:: Liberar puertos 3000 (web) y 8080 (backend) si quedaron tomados por procesos previos
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":3000 " ^| findstr "LISTENING"') do (
    taskkill /F /PID %%a >nul 2>&1
)
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":8080 " ^| findstr "LISTENING"') do (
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
echo (Servidor web local en puerto fijo 3000 + exactamente 1 pestaña con IndexedDB persistente)
cd /d "C:\POS\client"

:: Esperar en segundo plano a que el puerto 3000 responda y abrir UNA SOLA pestaña en el navegador predeterminado
start "" /b powershell -NoProfile -WindowStyle Hidden -Command "$ok=$false; for($i=0;$i -lt 120;$i++){ try { $c = New-Object System.Net.Sockets.TcpClient('127.0.0.1', 3000); $c.Close(); $ok=$true; break } catch { Start-Sleep -Milliseconds 500 } }; if($ok){ Start-Sleep -Milliseconds 800; Start-Process 'http://localhost:3000' }"

flutter run -d web-server --web-port=3000 --web-hostname=127.0.0.1

pause

@echo off
setlocal
title POS Cerrajeria - Sistema Completo

set "SKIP_BROWSER=0"
if /i "%~1"=="--no-browser" set "SKIP_BROWSER=1"

echo ============================================================
echo      INICIANDO SISTEMA POS CERRAJERIA OFFLINE-FIRST
echo ============================================================

echo [1/6] Cerrando instancias previas y liberando puertos 3000 y 8080...
taskkill /F /IM pos_backend.exe /T >nul 2>&1
taskkill /F /IM pos_web_server.exe /T >nul 2>&1
taskkill /F /IM dart.exe /T >nul 2>&1
taskkill /F /IM dartvm.exe /T >nul 2>&1

for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":3000 " ^| findstr "LISTENING"') do taskkill /F /PID %%a >nul 2>&1
for /f "tokens=5" %%a in ('netstat -aon ^| findstr ":8080 " ^| findstr "LISTENING"') do taskkill /F /PID %%a >nul 2>&1

echo [2/6] Verificando contenedor Docker de PostgreSQL...
docker start pos-postgres >nul 2>&1

echo [3/6] Verificando binarios Go - Backend API y Servidor Web Local...
cd /d "C:\POS\backend"
if errorlevel 1 goto :err_step3_dir

powershell -NoProfile -Command "$need=$false; $b='C:\POS\backend\pos_backend.exe'; $w='C:\POS\backend\pos_web_server.exe'; if(!(Test-Path $b) -or !(Test-Path $w)){$need=$true} else { $t=[Math]::Min((Get-Item $b).LastWriteTimeUtc.Ticks,(Get-Item $w).LastWriteTimeUtc.Ticks); $latest=(Get-ChildItem 'C:\POS\backend' -Recurse -Filter *.go | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1); if($latest -and $latest.LastWriteTimeUtc.Ticks -gt $t){$need=$true} }; if($need){ exit 1 } else { exit 0 }"
if errorlevel 1 goto :build_go
echo     Binarios Go actualizados.
goto :step4

:build_go
echo     Compilando pos_backend.exe y pos_web_server.exe...
go build -o pos_backend.exe ./cmd/api
if errorlevel 1 goto :err_step3_api
go build -o pos_web_server.exe ./cmd/webserver
if errorlevel 1 goto :err_step3_web
echo     Binarios Go compilados correctamente.

:step4
echo [4/6] Verificando compilacion actualizada de Flutter Web...
cd /d "C:\POS\client"
if errorlevel 1 goto :err_step4_dir

powershell -NoProfile -Command "$out='C:\POS\client\build\web\main.dart.js'; $need=$false; if(!(Test-Path $out)){$need=$true} else { $t=(Get-Item $out).LastWriteTimeUtc; $dirs=@('C:\POS\client\lib','C:\POS\client\web','C:\POS\client\assets'); $files=@(); foreach($d in $dirs){ if(Test-Path $d){ $files += Get-ChildItem $d -Recurse -File } }; if(Test-Path 'C:\POS\client\pubspec.yaml'){ $files += Get-Item 'C:\POS\client\pubspec.yaml' }; $latest=$files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1; if($latest -and $latest.LastWriteTimeUtc -gt $t){$need=$true} }; if($need){ exit 1 } else { exit 0 }"
if errorlevel 1 goto :build_flutter
echo     Compilacion Flutter Web actualizada.
goto :step5

:build_flutter
echo     Compilando cliente Flutter Web Release - solo cuando hay cambios...
call flutter build web --release --no-wasm-dry-run
if errorlevel 1 goto :err_step4_build
echo     Compilacion Flutter Web finalizada correctamente.

:step5
echo [5/6] Arrancando Backend Go en puerto 8080 y Servidor Web POS en puerto 3000...
cd /d "C:\POS\backend"
if errorlevel 1 goto :err_step5_dir
if not exist "C:\POS\backend\pos_backend.exe" goto :err_step5_bin
if not exist "C:\POS\backend\pos_web_server.exe" goto :err_step5_bin
if not exist "C:\POS\client\build\web\index.html" goto :err_step5_web

start "POS Backend Server" /min "C:\POS\backend\pos_backend.exe"
start "POS Web Server" /min "C:\POS\backend\pos_web_server.exe" -dir "C:\POS\client\build\web" -port 3000

echo [6/6] Esperando HTTP 200 en Backend y Frontend...
powershell -NoProfile -Command "$okApi=$false; $okWeb=$false; for($i=0;$i -lt 40;$i++){ if(-not $okApi){ try { $r=Invoke-WebRequest -Uri 'http://127.0.0.1:8080/health' -UseBasicParsing -TimeoutSec 2; if($r.StatusCode -eq 200){ $okApi=$true } } catch {} }; if(-not $okWeb){ try { $r1=Invoke-WebRequest -Uri 'http://localhost:3000/index.html' -UseBasicParsing -TimeoutSec 2; $r2=Invoke-WebRequest -Uri 'http://localhost:3000/main.dart.js' -UseBasicParsing -TimeoutSec 2; if($r1.StatusCode -eq 200 -and $r2.StatusCode -eq 200){ $okWeb=$true } } catch {} }; if($okApi -and $okWeb){ break }; Start-Sleep -Milliseconds 500 }; if(-not $okApi){ Write-Output '[AVISO] El Backend Go en :8080 no respondio HTTP 200 a tiempo.' }; if($okWeb){ Write-Output '[OK] Servicios listos en http://localhost:3000 y http://127.0.0.1:8080/health'; exit 0 } else { Write-Output '[ERROR] El servidor web en http://localhost:3000 no respondio HTTP 200 a tiempo.'; exit 1 }"
if errorlevel 1 goto :err_step6_http

if "%SKIP_BROWSER%"=="0" (
    echo     Abriendo navegador en http://localhost:3000 - 1 sola pestana...
    start "" "http://localhost:3000"
) else (
    echo     Modo --no-browser activo: se omitio abrir ventana del navegador.
)

echo ============================================================
echo   POS WEB ACTIVO:  http://localhost:3000
echo   BACKEND GO API:  http://127.0.0.1:8080/health
echo   Para detener todo, ejecute detener_pos.bat
echo ============================================================
if "%SKIP_BROWSER%"=="0" timeout /t 3 /nobreak >nul
exit /b 0

:err_step3_dir
echo [ERROR - Paso 3/6] No se encontro el directorio C:\POS\backend
pause
exit /b 1

:err_step3_api
echo [ERROR - Paso 3/6] Fallo la compilacion de pos_backend.exe con go build.
pause
exit /b 1

:err_step3_web
echo [ERROR - Paso 3/6] Fallo la compilacion de pos_web_server.exe con go build.
pause
exit /b 1

:err_step4_dir
echo [ERROR - Paso 4/6] No se encontro el directorio C:\POS\client
pause
exit /b 1

:err_step4_build
echo [ERROR - Paso 4/6] Fallo la compilacion de Flutter Web Release.
pause
exit /b 1

:err_step5_dir
echo [ERROR - Paso 5/6] No se pudo acceder a C:\POS\backend para iniciar los servicios.
pause
exit /b 1

:err_step5_bin
echo [ERROR - Paso 5/6] No se encontraron los binarios pos_backend.exe o pos_web_server.exe.
pause
exit /b 1

:err_step5_web
echo [ERROR - Paso 5/6] No se encontro C:\POS\client\build\web\index.html.
pause
exit /b 1

:err_step6_http
echo [ERROR - Paso 6/6] Los servicios locales no respondieron HTTP 200 en el puerto 3000.
pause
exit /b 1

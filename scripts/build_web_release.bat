@echo off
setlocal enabledelayedexpansion
title Compilacion de Flutter Web Release - POS

echo ==============================================================================
echo        COMPILACION DE PRODUCCION FLUTTER WEB PWA - POS CARprog
echo ==============================================================================
echo.

where flutter >nul 2>&1
if %errorlevel% neq 0 (
    echo [ERROR] Flutter no se encuentra en el PATH del sistema.
    echo Asegurese de tener instalado Flutter SDK y configurado en sus variables de entorno.
    pause
    exit /b 1
)

set SCRIPT_DIR=%~dp0
set POS_ROOT=%SCRIPT_DIR%..
set CLIENT_DIR=%POS_ROOT%\client
set BUILD_DIR=%CLIENT_DIR%\build\web

echo Seleccione el modo de configuracion de URL de Backend para la Web:
echo.
echo   [1] 1 Solo Subdominio (RECOMENDADO para Caddy / VPS / Raspberry Pi)
echo       Flutter Web y Go conviven en el mismo origen (ej: https://pos.tudominio.com).
echo       No requiere CORS y detecta automaticamente la URL del servidor.
echo.
echo   [2] URL de Backend Separada (Hosting externo o Cloud especifico)
echo       Define una URL fija para el API REST (ej: https://api.tudominio.com).
echo.
set /p MODO_CHOICE="Ingrese opcion [1 o 2] (por defecto 1): "

if "%MODO_CHOICE%"=="2" (
    echo.
    set /p API_URL="Ingrese la URL publica completa del Backend (ej: https://api.tudominio.com): "
    if "!API_URL!"=="" (
        echo [WARN] URL vacia. Se utilizara modo 1 solo subdominio por defecto.
        set DART_DEFINE=
    ) else (
        echo [INFO] Inyectando variable API_BASE_URL=!API_URL!
        set DART_DEFINE=--dart-define=API_BASE_URL=!API_URL!
    )
) else (
    echo [INFO] Modo seleccionado: 1 Solo Subdominio (Autodeteccion en tiempo de ejecucion).
    set DART_DEFINE=
)

echo.
echo [1/3] Limpiando compilaciones previas...
cd /d "%CLIENT_DIR%"
call flutter clean
if %errorlevel% neq 0 (
    echo [ERROR] Fallo al limpiar el proyecto Flutter.
    pause
    exit /b 1
)

echo.
echo [2/3] Descargando paquetes y resolviendo dependencias...
call flutter pub get
if %errorlevel% neq 0 (
    echo [ERROR] Fallo al obtener dependencias de Flutter.
    pause
    exit /b 1
)

echo.
echo [3/3] Compilando Web en modo Release optimizado...
echo Comando: flutter build web --release %DART_DEFINE%
call flutter build web --release %DART_DEFINE%
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Fallo la compilacion de Flutter Web.
    pause
    exit /b 1
)

echo.
echo ==============================================================================
echo              VERIFICACION DE ASSETS CRITICOS PWA Y SQLITE WEB
echo ==============================================================================

if not exist "%BUILD_DIR%\sqflite_sw.js" (
    echo [WARN] sqflite_sw.js no detectado en build/web. Copiando desde client/web...
    copy /y "%CLIENT_DIR%\web\sqflite_sw.js" "%BUILD_DIR%\sqflite_sw.js" >nul
)
if exist "%BUILD_DIR%\sqflite_sw.js" (
    echo  [OK] sqflite_sw.js presente y verificado.
) else (
    echo  [ERROR] sqflite_sw.js no encontrado.
)

if not exist "%BUILD_DIR%\sqlite3.wasm" (
    echo [WARN] sqlite3.wasm no detectado en build/web. Copiando desde client/web...
    copy /y "%CLIENT_DIR%\web\sqlite3.wasm" "%BUILD_DIR%\sqlite3.wasm" >nul
)
if exist "%BUILD_DIR%\sqlite3.wasm" (
    echo  [OK] sqlite3.wasm presente y verificado.
) else (
    echo  [ERROR] sqlite3.wasm no encontrado.
)

if exist "%BUILD_DIR%\manifest.json" (
    echo  [OK] manifest.json (PWA) presente y verificado.
)

echo.
echo ==============================================================================
echo                        COMPILACION WEB EXITOSA
echo ==============================================================================
echo Los archivos de produccion se encuentran en:
echo %BUILD_DIR%
echo.
echo COMANDOS PARA SUBIR A TU SERVIDOR VIA SCP / RSYNC:
echo.
echo   Para VPS Linux (amd64):
echo   scp -r "%BUILD_DIR%\*" usuario@tu-vps-ip:/var/www/pos/client/build/web/
echo.
echo   Para Raspberry Pi (arm64):
echo   scp -r "%BUILD_DIR%\*" pi@raspberrypi.local:/home/pi/pos/client/build/web/
echo.
echo O sube la carpeta completa del proyecto antes de ejecutar 'docker compose up -d'.
echo ==============================================================================
echo.
pause

@echo off
setlocal enabledelayedexpansion

if exist "C:\POS\tools\jdk-17" (
    set "JAVA_HOME=C:\POS\tools\jdk-17"
    set "PATH=C:\POS\tools\jdk-17\bin;!PATH!"
)

echo ========================================================
echo   COMPILACION DE APK DE PRODUCCION - POS CARprog
echo ========================================================
echo.

cd /d "%~dp0..\client"
if %errorlevel% neq 0 (
    echo [ERROR] No se encontro el directorio client.
    pause
    exit /b 1
)

echo [1/3] Eliminando APKs anteriores y resolviendo dependencias...
if exist "build\app\outputs\flutter-apk\*.apk" del /q /f "build\app\outputs\flutter-apk\*.apk"
if exist "build\app\outputs\apk\release\*.apk" del /q /f "build\app\outputs\apk\release\*.apk"
call flutter pub get
if %errorlevel% neq 0 (
    echo [ERROR] Fallo al resolver dependencias de Flutter.
    pause
    exit /b 1
)

echo.
echo [2/3] Compilando APKs optimizados por arquitectura (split-per-abi)...
echo       - arm64-v8a (Celulares y tablets modernos de 64 bits - RECOMENDADO)
echo       - armeabi-v7a (Celulares antiguos de 32 bits)
echo       - x86_64 (Emuladores y dispositivos x86_64)
echo.

call flutter build apk --release --split-per-abi
if %errorlevel% neq 0 (
    echo [ERROR] Fallo la compilacion del APK de Android.
    pause
    exit /b 1
)

echo.
echo ========================================================
echo   COMPILACION EXITOSA
echo ========================================================
echo Archivos generados en:
echo %cd%\build\app\outputs\flutter-apk\
echo.
dir "%cd%\build\app\outputs\flutter-apk\*.apk" /b /o:s
echo.
echo [RECOMENDACION]:
echo Copia e instala "app-arm64-v8a-release.apk" en celulares Android modernos.
echo.
pause

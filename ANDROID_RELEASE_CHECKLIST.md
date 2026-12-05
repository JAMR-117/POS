# CHECKLIST DE LANZAMIENTO ANDROID (PRODUCCIÓN OFFLINE-FIRST)

**Proyecto:** POS CARprog  
**Plataforma Objetivo:** Android Nativo (Smartphones y Tablets)  
**Fecha:** 26 de Noviembre de 2026  
**Estado General:** LISTO PARA DISTRIBUCIÓN / PRODUCCIÓN (0 Errores)

---

## 1. FASE 1: OPTIMIZACIÓN OFFLINE-FIRST (VELOCIDAD Y BATERÍA)

| Elemento | Archivo / Componente | Estado | Detalle |
| :--- | :--- | :---: | :--- |
| **Modo Solo Local (Sin Servidor)** | `client/lib/core/config/api_config_service.dart` | APROBADO | Booleano persistente `offlineOnlyMode` en `SharedPreferences` (`pos_offline_only_mode`). |
| **Ahorro de Batería en Sync** | `client/lib/data/sync/sync_worker.dart` | APROBADO | `SyncWorker` cancela `Timer.periodic`, omite peticiones HTTP/DNS en segundo plano y reacciona en tiempo real a los cambios. |
| **Control en UI (Ajustes y Modal)** | `settings_screen.dart` y `server_connection_dialog.dart` | APROBADO | Switches interactivos para activar/desactivar el modo autónomo en 1 clic. |
| **SQLite Nativo de Alto Rendimiento** | `client/lib/data/local/database_helper.dart` | APROBADO | SQLite nativo en Android con `PRAGMA foreign_keys = ON;`, `PRAGMA journal_mode = WAL;` y `PRAGMA synchronous = NORMAL;`. |
| **Rendimiento de Listas en UI** | Pantallas de POS, Inventario e Historial | APROBADO | Renderizado perezoso (`ListView.separated` / `ListView.builder`), 0 bloqueos en hilo de UI y 0 llamadas a `dart:io`. |

---

## 2. FASE 2: CONFIGURACIÓN DE PRODUCCIÓN ANDROID (`android/`)

| Elemento | Archivo | Estado | Detalle |
| :--- | :--- | :---: | :--- |
| **Manifiesto Android** | `android/app/src/main/AndroidManifest.xml` | APROBADO | Etiqueta `android:label="POS CARprog"`, `android:usesCleartextTraffic="true"` y permisos de red (`INTERNET`, `ACCESS_NETWORK_STATE`) y bluetooth térmico (`BLUETOOTH`, `BLUETOOTH_ADMIN`, `BLUETOOTH_CONNECT`, `BLUETOOTH_SCAN`). |
| **Versión de SDK** | `android/app/build.gradle.kts` | APROBADO | `minSdk = 23` (Android 6.0+), `compileSdk = 36`, `targetSdk = 36`. |
| **Minificación y Shrinking R8** | `android/app/build.gradle.kts` | APROBADO | `isMinifyEnabled = true`, `isShrinkResources = true`, `keepDebugSymbols` para optimización de binarios nativos. |
| **Reglas de ProGuard** | `android/app/proguard-rules.pro` | APROBADO | Reglas oficiales para Flutter Engine, Sqflite y supresión de advertencias de Play Core deferred components. |

---

## 3. FASE 3: ENTORNO, PRUEBAS Y COMPILACIÓN APK

| Prueba / Tarea | Herramienta | Resultado | Detalle |
| :--- | :--- | :---: | :--- |
| **Java JDK 17** | `C:\POS\tools\jdk-17` | APROBADO | Microsoft OpenJDK 17.0.12 LTS descargado, configurado en Flutter (`flutter config --jdk-dir`). |
| **Android SDK Toolchain** | Android SDK Manager | APROBADO | `platforms;android-36`, `platforms;android-34` y `build-tools;34.0.0` instalados. `flutter doctor` en VERDE. |
| **Análisis Estático** | `flutter analyze` | APROBADO | **0 errores, 0 advertencias**. Código 100% limpio. |
| **Pruebas Responsivas Móvil** | `flutter test test/responsive_web_test.dart` | APROBADO | **24/24 pruebas pasadas (100%)** incluyendo celular `390x844`, teclado desplegado y modales. |
| **Compilación Split-per-ABI** | `flutter build apk --release --split-per-abi` | APROBADO | Compilación exitosa de 3 APKs optimizados. |
| **Script One-Click** | `C:\POS\scripts\build_android_apk.bat` | APROBADO | Script interactivo con detección automática de JDK 17 y compilación en un clic. |

---

## 4. ARTEFACTOS APK GENERADOS

Directorio: `C:\POS\client\build\app\outputs\flutter-apk\`

| Archivo APK | Tamaño | Arquitectura Destino | Uso Recomendado |
| :--- | :---: | :---: | :--- |
| **`app-arm64-v8a-release.apk`** | **171.60 MB** | **ARM 64-bit (arm64-v8a)** | **RECOMENDADO para instalar en el 98% de smartphones y tablets Android modernos.** |
| `app-armeabi-v7a-release.apk` | 159.29 MB | ARM 32-bit (armeabi-v7a) | Dispositivos Android antiguos o terminales POS heredados de 32 bits. |
| `app-x86_64-release.apk` | 172.68 MB | x86 64-bit | Emuladores Android o terminales basadas en procesadores Intel/AMD x86_64. |

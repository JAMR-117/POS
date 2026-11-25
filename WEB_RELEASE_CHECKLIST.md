# CHECKLIST DE LANZAMIENTO WEB + SERVIDOR VPS LINUX / RASPBERRY PI

**Proyecto:** POS (Punto de Venta Web + Servidor Linux/Raspberry Pi)  
**Alcance:** Exclusivo Web (PWA Celular, Tablet, Escritorio) y Backend Go + PostgreSQL (VPS amd64 / Raspberry Pi arm64).

---

## Estado General

| Sprint | Descripción | Estado |
|---|---|---|
| **Sprint 1** | Diseño Adaptativo Web (Celular + Tablet + Escritorio) y Blindaje Web | 🟢 Completado (100%) |
| **Sprint 2** | Empaquetado Web + Servidor Todo-en-Uno (VPS Linux y Raspberry Pi) + Guía Completa | 🟢 Completado (100%) |

---

## SPRINT 1: Diseño Adaptativo Web y Blindaje Web

- [x] **1. Sistema de Breakpoints (`client/lib/core/utils/responsive_layout.dart`)**
  - [x] Helpers reutilizables: `isMobile (< 600px)`, `isTablet (600px - 1023px)`, `isDesktop (>= 1024px)`.
  - [x] Enums y métodos de extensión (`context.isMobile`, etc.) / `TouchTargetWrapper` y `ResponsiveDialogBody`.
- [x] **2. Adaptación Responsiva de Pantallas**
  - [x] **`pos_screen.dart`:**
    - [x] Sustitución de 2 columnas por 1 columna en móvil (`< 600px`).
    - [x] Barra inferior fija *"Ver Ticket / Cobrar ($Total)"* con `DraggableScrollableSheet` / modal resumen.
    - [x] `AppBar` con `Drawer` lateral para navegación en móvil sin saturar pantalla.
    - [x] Tarjetas compactas de productos para vista móvil.
  - [x] **`inventory_screen.dart`:**
    - [x] Pestañas desplazables (`isScrollable: true`).
    - [x] Transformación de tablas en lista de `Card` responsivas en móvil.
    - [x] Objetivos táctiles mínimos de 48x48px (`TouchTargetWrapper`).
  - [x] **`sales_history_screen.dart`:**
    - [x] Vistas de tarjetas adaptativas para tickets / ventas en móvil.
    - [x] Filtros y botones adaptados a pantalla pequeña con `LayoutBuilder`.
  - [x] **`clients_screen.dart`:**
    - [x] Lista de clientes en tarjetas táctiles en móvil con acciones directas $\ge 48\times 48\text{px}$.
  - [x] **`settings_screen.dart`:**
    - [x] Pestañas desplazables y diseño verticalizado en móvil sin desbordamiento.
  - [x] **Blindaje contra Overflows con Teclado Móvil en Diálogos:**
    - [x] Diálogos envueltos en `ConstrainedBox` + `SingleChildScrollView` respetando `MediaQuery.viewInsetsOf(context).bottom` (`ResponsiveDialogBody`).
- [x] **3. Blindaje Web y Verificación:**
  - [x] Revisión de importaciones y código que usen `dart:io` garantizando protección o stubs web con `kIsWeb`.
  - [x] Creación de suite `client/test/responsive_web_test.dart` probando:
    - [x] Celular (390 x 844) -> 0 overflows (24/24 tests pasaron).
    - [x] Tablet (768 x 1024) -> 0 overflows.
    - [x] Escritorio (1440 x 900) -> 0 overflows.
  - [x] Verificación de `flutter analyze` con 0 errores (0 issues found).
  - [x] Ejecución de tests exitosa (100% verde).

---

## SPRINT 2: Empaquetado Web + Servidor VPS/Raspberry Pi

- [x] **1. URL de Backend Inteligente (`api_config_service.dart`)**
  - [x] Override SharedPreferences (`SettingsScreen` + botón discreto en `LoginScreen` con prueba `/health`).
  - [x] Variable de compilación `API_BASE_URL`.
  - [x] Detección automática de mismo origen en Web (`Uri.base.origin`) para 1 solo subdominio.
  - [x] Conexión reactiva de clientes API (`SyncApiClient`, `InventoryApiClient`, `PrinterService` y `SyncWorker`).
- [x] **2. Backend Go + Infraestructura Multi-Arquitectura (VPS Linux amd64 + Raspberry Pi arm64)**
  - [x] CORS configurable con `ALLOWED_ORIGINS` y auto-migración + seed de sucursal matriz (`SUC-001`) en Go al arrancar.
  - [x] `backend/Dockerfile` multi-stage compatible con `linux/amd64` y `linux/arm64` (binario estático CGO_ENABLED=0).
  - [x] `deploy/Caddyfile` para servir Flutter Web SPA (`/srv/web`) + reverse proxy `/api/*` y `/health` + MIME `.wasm`.
  - [x] `docker-compose.prod.yml` (VPS con HTTPS automático Let's Encrypt + Go + PostgreSQL 16 persistente).
  - [x] `docker-compose.raspberry.yml` (Raspberry Pi optimizado en RAM < 350MB + perfil opcional `cloudflared` para túnel sin abrir puertos).
  - [x] `.env.example` documentado con todas las variables requeridas.
- [x] **3. Compilación Web y Documentación**
  - [x] Verificación PWA (`manifest.json` y `index.html` actualizados, `sqflite_sw.js` y `sqlite3.wasm` verificados).
  - [x] Script automatizado `scripts/build_web_release.bat` con selector de modo y verificación de assets.
  - [x] Guía paso a paso exhaustiva `docs/DEPLOY_VPS_RASPBERRY.md` (DNS, VPS, Raspberry Pi, Cloudflare Tunnel y respaldos diarios).
  - [x] Pruebas reales de compilación exitosas:
    - [x] `flutter build web --release` ejecutado con éxito (código de salida 0).
    - [x] `go build ./cmd/api` ejecutado con éxito (código de salida 0).

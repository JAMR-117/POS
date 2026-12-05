# Checklist: Historial Reactivo, Filtros Fijos 50/50 y Cierre Automático Diario

## 🔴 TANDA 1: Auto-Refresco del Historial + Barra Fija 50%/50% de Filtros

- [x] **1. Auto-refresco garantizado del Historial (`sales_history_screen.dart` y navegación/controladores):**
  - [x] Diagnosticar montaje de `SalesHistoryScreen` en la navegación principal (`IndexedStack`, `Navigator`, etc.).
  - [x] Implementar recarga automática al entrar/activar la vista de Historial y al registrarse ventas, cancelaciones o movimientos de caja.
  - [x] Garantizar que se respeten los filtros activos (Periodo y Estatus) y se actualicen los KPIs (Ventas Totales, Entradas, Salidas y Balance).
- [x] **2. Rediseño de filtros del Historial (Fila Fija 50% / 50% con Menús Verticales):**
  - [x] Reemplazar el menú deslizable horizontal de periodo + estatus por una fila fija `Expanded` 50% / `Expanded` 50% debajo del buscador.
  - [x] Botón izquierdo (`Periodo`): ícono de calendario + etiqueta adaptable (`Periodo: ...`) con menú vertical de periodos.
  - [x] Botón derecho (`Estatus`): menú vertical con `Todos`, `Completados`, `Cancelados` y color semántico persistente (`#1F4E79` Azul, `#2E7D32` Verde, `#D32F2F` Rojo).
  - [x] Recarga inmediata de lista y KPIs al cambiar cualquiera de los dos filtros.
- [x] **3. Verificación Tanda 1:**
  - [x] `flutter analyze` con 0 errores (`No issues found!`).
  - [x] Prueba de widget verificando: (a) aparición inmediata de nueva venta al abrir/activar `SalesHistoryScreen` sin tocar filtros; (b) menús verticales 50/50 y cambio de color semántico (Azul/Verde/Rojo) sin overflows en `390x844` y `1440x900`.
  - [x] `flutter test` pasando en verde (9/9 pruebas de historial y filtros).

---

## 🟠 TANDA 2: Cierre Automático de Corte por Cambio de Día (Offline-First)

- [x] **1. Configuración persistente (`SettingsScreen` + `SharedPreferences`):**
  - [x] Interruptor "Cierre automático de turno al finalizar el día" (`autoCloseShiftEnabled`).
  - [x] Selector de hora de corte diario (`00:00`, `01:00`, `02:00`, `03:00`, `04:00`, `05:00`, por defecto `00:00`).
- [x] **2. Motor Offline-First de Cierre Automático (`ShiftRepository` y `ShiftController`):**
  - [x] Implementar `checkAndRunAutoCloseIfNeeded()` comparando día operativo local con la hora de corte configurada.
  - [x] Cierre atómico en SQLite (`estado = 'cerrado'`, `tipo_corte = 'Z'`, `efectivo_declarado = totalEfectivoEsperado`, `discrepancia = 0.0`, `cierre_automatico = 1`) sin romper migraciones.
  - [x] Encolar `CORTE_CAJA_REGISTRADO` en `sync_queue` con `"cierre_automatico": true` (y campo tolerado en `backend/internal/sync/models.go`).
- [x] **3. Disparadores en Ciclo de Vida (`PosScreen` / `AppLifecycleListener`) y UI:**
  - [x] Ejecutar al iniciar/entrar a `PosScreen`, al resumir (`AppLifecycleState.resumed`), cada 60s (`Timer.periodic`) y antes de `_triggerCheckout`.
  - [x] No cerrar al minimizar/cerrar en el mismo día operativo.
  - [x] Aviso al usuario si hubo cierre automático + diálogo normal de apertura de turno.
  - [x] Etiqueta discreta "Automático" en el historial de cortes (`ShiftCutDialog`).
- [x] **4. Verificación Tanda 2:**
  - [x] Pruebas unitarias y de widget en `client/test/auto_close_shift_test.dart` (5/5 pasando: turno de ayer offline con `discrepancia == 0.0` y `CORTE_CAJA_REGISTRADO`, turno del mismo día sin cierre prematuro, hora de corte de madrugada `02:00`, deshabilitado, y badge "Automático" sin overflow en `390x844`).
  - [x] `flutter analyze` (0 errores), `flutter test` (14/14 en suites Tanda 1 y 2) y `go build ./...` (0 errores).

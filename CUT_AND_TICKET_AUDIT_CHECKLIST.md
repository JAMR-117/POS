# Checklist: Corrección de Cortes Duplicados y Auditoría Integral de Tickets/Acentos

## 🔴 TANDA 1: Resolver Duplicado en "Historial de Cortes" y Limpiar Datos del Encabezado

- [x] **1. Diagnóstico forense del duplicado en Historial de Cortes:**
  - [x] Inspeccionar `shift_repository.dart`, `shift_controller.dart`, `shift_cut_dialog.dart`, `pos_screen.dart`, `database_seeder.dart` y `backend/internal/sync/`.
  - [x] Causas raíz identificadas: cortes semilla técnicos (`CORTE-FDB-CAJA-1` / `CORTE-FDB-ABONO`) expuestos en `getRecentClosedShifts()`, ausencia de mutex mutuo en cierre Z/auto-cierre, y falta de propagación del usuario autenticado a `OpenShiftDialog`/`ShiftCutDialog`.
- [x] **2. Corrección definitiva + Blindaje + Limpieza visual:**
  - [x] Candado/mutex `_isOpeningShift` / `_isClosingShift` / `_isCheckingAutoClose` en `ShiftRepository` y `ShiftController`, más bloqueo contra doble clic en `ShiftCutDialog` (incluido diálogo de confirmación) y `OpenShiftDialog`.
  - [x] Deduplicación estricta en SQL (`SELECT DISTINCT c.* ... GROUP BY c.id`) y en memoria por `id`, excluyendo anclas técnicas `CORTE-FDB-%` y limpiando duplicados exactos en `$0.00` sin referencias FK.
  - [x] Encabezado del modal y tarjetas del historial mostrando el nombre real/legible del usuario (nunca `cajero-principal` ni solo `admin-001`).
- [x] **3. Verificación Tanda 1:**
  - [x] Prueba automatizada `client/test/shift_cut_dedup_and_concurrency_test.dart` en verde.
  - [x] `flutter analyze` (`No issues found!`) y `flutter test` en verde.

---

## 🟠 TANDA 2: Impresión Real de Acentos en Tickets + Auditoría Integral de Todo el Flujo de Tickets

- [x] **1. Impresión real de acentos y caracteres en español (`á, é, í, ó, ú, Á, É, Í, Ó, Ú, ñ, Ñ, ü, Ü, ¿, ¡`):**
  - [x] Implementado `EscPosCodePage` en `esc_pos_ticket_builder.dart` con 3 modos configurables persistidos en `BusinessConfig` y `SettingsScreen`:
    1. `CP850 (Multilingüe - Recomendado)` *(Por defecto)*: `ESC t 2` (`[0x1B, 0x74, 0x02]`) + mapa exacto de bytes CP850.
    2. `WPC1252 (Windows Latin-1)`: `ESC t 16` (`[0x1B, 0x74, 0x10]`) + codificación Latin-1/Windows-1252.
    3. `ASCII sin acentos`: respaldo manual para impresoras muy antiguas.
  - [x] Auditado `backend/internal/printer/printer.go`: envío RAW byte a byte (`Datatype: "RAW"` con bucle completo de escritura en `WritePrinter` y escritura directa TCP `:9100`) sin recodificar bytes `> 0x7F`; validado con `backend/internal/printer/printer_test.go` y recompilado `pos_backend.exe`.
  - [x] Mejorado botón **"🖨️ Imprimir Ticket de Prueba (Con Acentos)"** en `SettingsScreen` con bloque explícito `Cerrajería y Electrónica — á é í ó ú Á É Í Ó Ú ñ Ñ ü Ü ¿ ¡ $123.45` e indicación de tabla ESC/POS activa.
- [x] **2. Auditoría integral de los 5 flujos de tickets:**
  - [x] **(a) Cobro real (`checkout_dialog.dart` + `pos_screen.dart`):** Unificado el `folioTicket` entre SQLite y ticket impreso, preservado `clienteNombre` antes de vaciar carrito, agregado `montoRecibido` (`RECIBIDO:`) + `CAMBIO ENTREGADO:` real y `esCopia: false`.
  - [x] **(b) Reimpresión desde Historial (`sales_history_screen.dart`):** Marca `*** COPIA DE COMPROBANTE ***`, folio limpio para código de barras escaneable, fecha local (`fechaVentaLocal`) y desglose real de pagos mixtos (`_extractSalePayments`).
  - [x] **(c) Vista previa en pantalla (`printer_service.dart`):** Respeta tipografía/tamaño de `BusinessConfig`, incluye botón directo **Copiar** y renderiza sin overflow en móvil (`390x844`) y escritorio (`1440x900`).
  - [x] **(d) Copiar al portapapeles (`sales_history_screen.dart`):** Lee `BusinessConfig.ensureLoaded()`, respeta `58mm`/`80mm` y desglose real de pagos con acentos íntegros.
  - [x] **(e) Cotización (`quote_dialog.dart`):** Lee `BusinessConfig.ensureLoaded()` y `TicketPrintData.fromBusinessConfig` con SKU, P.U., descuentos y acentos íntegros.
  - [x] Ortografía/acentos corregidos en `numeroALetras` (`DIECISÉIS`, `VEINTIÚN`, `VEINTIDÓS`, `VEINTITRÉS`, `VEINTISÉIS`, `UN MILLÓN`) y alineación segura de `TOTAL A PAGAR` en 58mm y 80mm.
- [x] **3. Pruebas automatizadas y verificación Tanda 2:**
  - [x] Creado `client/test/ticket_audit_test.dart` validando `CP850`, `WPC1252`, `ASCII`, `numeroALetras`, ticket de cobro completo, reimpresión, 58mm/80mm, `printAccentTestPage` y vista previa responsiva.
  - [x] Ejecutados `go test -v ./...`, recompilación de `pos_backend.exe`, `flutter analyze` (`No issues found!`) y `flutter test` (35/35 en verde).

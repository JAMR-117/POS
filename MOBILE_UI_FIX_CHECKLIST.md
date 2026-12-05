# CHECKLIST DE OPTIMIZACIÓN MÓVIL Y CORRECCIÓN DE BUGS (POS CARprog)

**Principio Arquitectónico:** Un solo proyecto adaptable por tamaño de pantalla (Breakpoints de ancho `< 600px` y alto `< 500px`), preservando intacto el diseño de Escritorio (`>= 1024px`).

---

## 🔴 TANDA 1: Bug Crítico de BD (Imagen 3), Datos Reales del Ticket Térmico (Imagen 2) y Aviso Sutil de Impresora (Imagen 4) — ✅ COMPLETADA

- [x] **1.1 Corregir `FOREIGN KEY constraint failed (Sqlite code 1811)` al editar productos y auditar repositorios:**
  - [x] Reemplazar `ConflictAlgorithm.replace` / `INSERT OR REPLACE` en `ProductRepository` (`saveProduct` e `importCatalogFromCSV`) por `UPDATE` + `INSERT` seguro sin borrado de fila padre.
  - [x] Auditar todos los demás repositorios (`ClientRepository`, `UserRepository`, `SyncWorker`, `DatabaseHelper`) y reemplazar usos riesgosos de `ConflictAlgorithm.replace` en `clientes`, `usuarios`, `productos`, `ventas`, `detalles_venta`, `abonos_credito`, `app_metadata` y `configuracion_negocio`.
  - [x] Auditar todas las relaciones `FOREIGN KEY` en `database_helper.dart` y `schema.sql`.
  - [x] Crear prueba unitaria (`test/tanda1_integrity_and_ticket_test.dart`): crear producto + servicio vinculado + registrar venta → editar departamento y precios → verificar guardado sin errores y FKs intactas.
- [x] **1.2 Sincronización real de datos del negocio y configuración en Ticket Térmico (Imagen 2):**
  - [x] Auditar flujo completo: `main.dart` → `BusinessConfig` (SQLite + SharedPreferences) → `TicketPrintData.fromBusinessConfig(...)` → `EscPosTicketBuilder` → `PrinterService` → `pos_screen.dart`, `sales_history_screen.dart`, `shift_cut_dialog.dart` y `quote_dialog.dart`.
  - [x] Cargar `BusinessConfig.load(dbHelper: dbHelper)` al arranque en `main.dart` y suscribir `PosScreen` a `BusinessConfig.notifier` como única fuente de verdad para Ticket Térmico y Cotización.
- [x] **1.3 Reemplazar aviso intrusivo de impresora/servidor Go (Imagen 4):**
  - [x] Eliminar mensaje `"Servidor de impresión local (Go) inalcanzable. Verifique que iniciar_servidor.bat esté activo."` y el `SnackBar` naranja grande.
  - [x] Mostrar aviso sutil y discreto (`PrinterService.showPrintResultFeedback`: `"Impresora desconectada"` en barra flotante oscura compacta con acción `"Ver ticket"`).
- [x] **1.4 Verificación Tanda 1:**
  - [x] `flutter analyze` con **0 errores, 0 advertencias**.
  - [x] `flutter test test/tanda1_integrity_and_ticket_test.dart` pasando al 100% (4/4 pruebas).

---

## 🟠 TANDA 2: Sistema Compacto de Breakpoints, Ocultamiento Visual de Atajos y Rediseño del Buscador (Imágenes 1, 4, 5 y 7) — ✅ COMPLETADA

- [x] **2.1 Helper Responsivo Completo (`responsive_layout.dart`):**
  - [x] Añadir `isCompactWidth (< 600px)`, `isCompactHeight (< 500px)` e `isCompactScreen` (y extensiones en `BuildContext`).
  - [x] Crear helper `buttonLabel` que omita `[F1]`, `[F2]`, `[F6]`, `[F7]`, `[F8]`, `[F9]`, `[F10]`, `[F11]`, `[F12]`, `[ESC]`, `[ENTER]` en modo compacto manteniendo activos los `Shortcuts`/`Actions`.
- [x] **2.2 Rediseño del Buscador de Productos para Pantallas Chicas (Imágenes 1, 5 y 7):**
  - [x] Modal a pantalla completa en `isCompactScreen` (`insetPadding: EdgeInsets.zero`, respetando `MediaQuery.viewInsetsOf(context).bottom`) con cabecera compacta (`"Buscar"` + contador + `X`, sin `Cerrar [ESC]`).
  - [x] Ocultar fila de chips de atajos en `isCompactScreen` y evitar auto-teclado en `isCompactHeight` (horizontal).
  - [x] Lista `Expanded` (`ListView.separated`) de tarjetas compactas (nombre, SKU, molde clicable, stock, precio, botón lápiz Editar y agregar con 1 toque) visible incluso con teclado abierto.
  - [x] Conservar vista actual de tabla completa y atajos en Escritorio (`>= 1024px`).
- [x] **2.3 Ajustes en Pantalla Principal de Caja (`pos_screen.dart` y `sync_status_badge.dart` — Imagen 4):**
  - [x] Quitar `[F1]`, `[F6]`, `[F7]`, `[F8]`, `[F9]`, `[F10]`, `[F11]`, `[F12]` de chips, drawer, barra inferior y botones en modo compacto mediante `context.buttonLabel(...)`.
  - [x] Evitar levantamiento automático de teclado con `_refocusSearch()` en `isCompactScreen`.
  - [x] Mejorar contraste del badge `Sin red (N)` (`SyncStatusBadge(onDarkBackground: true)`) sobre el `AppBar` azul marino.
- [x] **2.4 Verificación Tanda 2:**
  - [x] `flutter analyze` con **0 errores, 0 advertencias**.
  - [x] `flutter test test/tanda2_search_and_compact_test.dart` pasando al 100% (4/4 pruebas).

---

## 🟡 TANDA 3: Formularios Responsivos y Eliminación de Desbordamientos en Campos (Imágenes 3, 6 y 8) — ✅ COMPLETADA

- [x] **3.1 Corregir `DropdownButtonFormField` y filas de 3 columnas en `product_form_screen.dart`:**
  - [x] `isExpanded: true` y `Text(..., overflow: TextOverflow.ellipsis, maxLines: 1)` en el dropdown de Departamento (tanto móvil como escritorio).
  - [x] En `isCompactWidth (< 600px)`, Departamento ocupa el 100% del ancho en su propia fila (`'Departamento *'`), y debajo Stock Físico y Stock Mínimo en 2 columnas (`'Stock Físico'`, `'Stock Mínimo'`) sin truncar etiquetas; además etiquetas concisas en filas de precios.
  - [x] Scroll cómodo en `isCompactHeight` (horizontal con teclado) con `padding` que respeta `MediaQuery.viewInsetsOf(context).bottom` y `ScrollViewKeyboardDismissBehavior.onDrag`.
  - [x] Encabezados de secciones envueltos en `Expanded` para evitar overflows horizontales en 390px.
- [x] **3.2 Auditoría transversal de todos los demás formularios del proyecto:**
  - [x] `clients_screen.dart`: `isExpanded: true` + `ellipsis` en Tarifa Asignada y apilamiento vertical de Teléfono/Tarifa en `< 600px`.
  - [x] `settings_screen.dart`, `client_selection_dialog.dart`, `product_or_service_action_dialog.dart`: añadido `isExpanded: true` y `Text(..., overflow: TextOverflow.ellipsis, maxLines: 1)` en todos los `DropdownButtonFormField`.
  - [x] `cash_movement_dialog.dart`: título y fila de efectivo disponible protegidos con `Expanded`/`Flexible`.
  - [x] `common_article_dialog.dart` y `checkout_dialog.dart`: botones `AGREGAR [ENTER]`, `CANCELAR [ESC]` y `COBRAR [ENTER]` adaptados con `context.buttonLabel(...)`.
- [x] **3.3 Verificación Tanda 3:**
  - [x] `flutter analyze` con **0 errores, 0 advertencias**.
  - [x] `flutter test test/tanda3_forms_responsive_test.dart` pasando al 100% (4/4 pruebas).

---

## 🔵 TANDA 4: Vista Previa de Ticket Térmico (Imagen 2) + Auditoría Integral y Pruebas Multi-Orientación — ✅ COMPLETADA

- [x] **4.1 Corregir Modal de Vista Previa de Ticket Térmico (`printer_service.dart` + `esc_pos_ticket_builder.dart` — Imagen 2):**
  - [x] Encabezado adaptable (`Expanded` + `FittedBox(fit: BoxFit.scaleDown)` + botón `X` compacto) que nunca desborda en móvil.
  - [x] Recuadro amarillo con `SingleChildScrollView` + `FittedBox(fit: BoxFit.scaleDown)` + `softWrap: false` y `wrapText(..., width)` en `EscPosTicketBuilder.buildPlainText`, evitando rotura de columnas monoespaciadas o cortes inferiores.
  - [x] Sin botón redundante `Cerrar` en `isCompactScreen` (conservado en escritorio).
- [x] **4.2 Auditoría final de vistas restantes en pantallas chicas (vertical y horizontal):**
  - [x] Revisados `quote_dialog.dart`, `clients_screen.dart`, `open_shift_dialog.dart`, `shift_cut_dialog.dart`, `inventory_screen.dart`, `sales_history_screen.dart` y `settings_screen.dart`.
  - [x] Eliminados botones `Cerrar` redundantes en `isCompactScreen` en `QuoteDialog` y Estado de Cuenta de `ClientsScreen`.
  - [x] Evitado auto-enfoque de teclado en `OpenShiftDialog` cuando `isCompactHeight` es `true`.
- [x] **4.3 Suite de Pruebas Automatizadas Multi-Orientación (`client/test/mobile_audit_test.dart`):**
  - [x] **13/13 pruebas aprobadas** en Celular Vertical (`390x844`), Celular Vertical con Teclado (`viewInsets.bottom: 300`), Celular Horizontal (`844x390`) y Escritorio (`1440x900`) con `0 RenderFlex overflows`.
  - [x] **25/25 pruebas totales** de las 4 Tandas aprobadas (`tanda1` 4/4, `tanda2` 4/4, `tanda3` 4/4, `mobile_audit_test` 13/13) y `flutter analyze` con **0 errores, 0 advertencias**.

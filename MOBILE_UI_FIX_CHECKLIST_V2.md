# CHECKLIST V2: CORRECCIÓN DE CHECKOUT, HISTORIAL MÓVIL, TICKET E INVENTARIO (POS CARprog)

**Principio Arquitectónico:** Un solo proyecto adaptable por tamaño de pantalla (`isCompactWidth` / `isCompactScreen`), manteniendo intacto el diseño de Escritorio (`width >= 1024px`).

---

## 🔴 TANDA 1: Error `FOREIGN KEY` en Cobro + Confirmación de Stock Insuficiente Offline + Clave/P.U. en Ticket y Carrito Móvil — ✅ COMPLETADA

- [x] **1.1 Corregir `SQLITE_CONSTRAINT_FOREIGNKEY (code 787)` al cobrar servicios temporales / artículos comunes:**
  - [x] Auditar `sales_repository.dart`, `database_helper.dart`, `cart_controller.dart` y creación de `SRV-TEMP-...` / `ART-COMUN`.
  - [x] Añadido `_ensureProductoExistsForSale` en `SalesRepository.processSaleTransaction` para garantizar que cualquier `SRV-TEMP-...` o `ART-COMUN` tenga fila padre válida en `productos` antes de insertar en `detalles_venta`.
  - [x] Añadido `_resolveInsumoRow` para resolver `insumo_utilizado_id` por `id`, `sku`, `codigo_barras` o `codigo_equivalencia` (ej. `'R1'` → `productos.id` real) antes de guardar en `detalles_venta`, descontar stock y registrar `sync_queue`.
- [x] **1.2 Restaurar validación interactiva de Inventario Insuficiente (*Soft-Stop*) en modo 100% Local/Offline y Móvil:**
  - [x] `_tryAddProduct` y `_tryUpdateQuantity` en `pos_screen.dart` consultan ahora la existencia fresca en SQLite local (sin depender de caché desactualizada) e incluyen insumos ya reservados en carrito por servicios dinámicos.
  - [x] Corregidos overflows de `InsufficientStockDialog` en 390px y adaptados botones con `context.buttonLabel(...)` para la doble elección (*Ajustar al límite* vs *Continuar en negativo*).
  - [x] Prueba 100% local (`test/v2_tanda1_checkout_fk_stock_ticket_test.dart`): **3/3 pruebas aprobadas**.
- [x] **1.3 Clave/SKU y Precio Unitario en Ticket Final + Clave/SKU en Carrito Móvil + Limpieza en Checkout:**
  - [x] Actualizado `esc_pos_ticket_builder.dart` (`buildTicket` y `buildPlainText`) para mostrar en cada partida: **Clave/SKU (`[SKU]`)**, **Descripción**, **Cantidad**, **Precio Individual (P.U.)** e **Importe Total** en 80mm y 58mm.
  - [x] Restaurado badge visible de **Clave / SKU** (y de insumo en servicios) en las tarjetas del carrito móvil en `pos_screen.dart`.
  - [x] Confirmado ocultamiento de `[ESC]` y `[ENTER]` en `checkout_dialog.dart` cuando `isCompactScreen` es `true` y `flutter analyze` con **0 errores**.

---

## 🟠 TANDA 2: Historial Completo en Móvil (KPIs + Ventana Emergente con Menú Desplegable y Copiar Ticket) — ✅ COMPLETADA

- [x] **2.1 Recuperar KPIs financieros del periodo en móvil (`sales_history_screen.dart`):**
  - [x] Mostrar **Ventas Totales**, **Entradas**, **Salidas** y **Balance** en cuadrícula compacta 2x2 colapsable en `isCompactScreen` (conservando las 4 columnas originales en escritorio).
  - [x] Corregido overflow del encabezado de fecha diaria (`dayHeader`) en `_buildGroupedSalesList` en 390px.
- [x] **2.2 Ventana Emergente de Detalle Completo del Ticket / Movimiento en Móvil:**
  - [x] Modal emergente (`showModalBottomSheet` + `DraggableScrollableSheet`) al tocar cualquier venta en móvil o en la pestaña *Todos los Movimientos*, con folio, estado, fecha/hora exacta, cliente, cajero, pagos, notas, partidas (Clave/SKU, cantidad, descripción, P.U., total) y resumen financiero.
  - [x] Menú desplegable (`PopupMenuButton`) en cabecera del modal + barra rápida: **Reimprimir ticket**, **Copiar ticket** (portapapeles con confirmación `"Ticket copiado"`, habilitado también en el panel de escritorio), **Devolución / Cambio** (RBAC) y **Cancelar venta** (RBAC).
  - [x] Verificado con `flutter analyze` (**0 errores**) y `flutter test test/v2_tanda2_history_mobile_test.dart` (**2/2 pruebas aprobadas**).

---

## 🔵 TANDA 3: Rediseño Móvil de Todas las Vistas de Inventario y Pruebas Finales — ✅ COMPLETADA

- [x] **3.1 Corregir todas las pestañas de `inventory_screen.dart` en `isCompactScreen`:**
  - [x] AppBar y encabezado embebido: título compacto `"Inventario"`, botón compacto `"Nuevo"` y contraste alto en badge `SyncStatusBadge` (`onDarkBackground: true`).
  - [x] Pestaña Catálogo y Existencias: tarjetas móviles con `Wrap` anti-overflow mostrando Clave/SKU, Nombre, Departamento, Molde (`codigoEquivalencia`), Ubicación, Precio Público, Stock y botones táctiles (`Detalle` / `Editar`).
  - [x] Pestaña Recepción / Compras: lista en tarjetas compactas (SKU + Nombre arriba; Cantidad + Costo Compra + Subtotal + Eliminar abajo) + pie inferior en `Wrap` y botón ancho completo `Confirmar Entrada`.
  - [x] Pestaña Auditoría por Gaveta: filtros en `Wrap` con `DropdownButtonFormField(isExpanded: true)` + tarjetas compactas (SKU, Ubicación, Diferencia, Nombre, Stock Sistema, Conteo Físico) + pie compacto con `Aplicar Ajustes`.
  - [x] Pestaña Kardex / Movimientos: filtros apilados + tarjetas compactas con fecha `Flexible(ellipsis)` para evitar overflows en 390px (ocultando la cabecera de tabla de 8 columnas en móvil).
- [x] **3.2 Validación Final:**
  - [x] `flutter analyze` en `client/`: **0 errores / 0 advertencias**.
  - [x] `client/test/mobile_audit_test.dart` ampliado cubriendo `pos_screen`, `checkout_dialog`, `sales_history_screen` (KPIs + modal detalle + Copiar ticket) y las 4 pestañas de `inventory_screen` en **`432x681`** y **`390x844`**: **26/26 pruebas aprobadas con 0 overflows**.

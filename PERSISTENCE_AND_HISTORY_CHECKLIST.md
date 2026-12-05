# Checklist: Auditoría de Persistencia, Script de 1 Pestaña y Periodo Personalizado

## 🔴 TANDA 1: Auditoría y Corrección de Persistencia (Tickets + Compras) + Script de 1 Sola Pestaña

- [x] **1. Auditoría y corrección de persistencia de Tickets (Ventas) y Compras (Recepción de Mercancía):**
  - [x] Auditar `sales_repository.dart`, `inventory_repository.dart`, `product_repository.dart`, `database_helper.dart` y `sync_worker.dart` (commits SQLite, `sync_queue`, y protección de Pull Sync para no sobrescribir stock/ventas/compras pendientes).
  - [x] Auditar y corregir zona horaria (UTC vs. Local) en filtros de fechas de `sales_repository.dart` (`getSalesHistory`, `getInventoryMovements`, `getCashMovements`, `getCreditPayments`) convirtiendo `startDate`/`endDate` a `.toUtc().toIso8601String()`.
  - [x] Auditar `backend/internal/sync/service.go` (PostgreSQL y `localStore`) y agregar soporte faltante de `ENTRADA_MERCANCIA` y `CLIENTE_GUARDADO` en `processSingleEventLocal`.
  - [x] Verificar estado de Docker / PostgreSQL (Docker Desktop no iniciado actualmente) y ejecutar pruebas de integración Go en `backend/internal/sync/service_test.go`.
  - [x] Crear pruebas automatizadas en `client/test/tanda1_persistence_and_timezone_test.dart` verificando: (1) persistencia real en disco de venta + recepción/compra + nuevo stock + `sync_queue` tras cerrar/reabrir SQLite; (2) venta a las 22:00 hora local (día siguiente en UTC) visible al filtrar por *Hoy*.
- [x] **2. Corrección del Script de Inicio del POS (1 sola pestaña):**
  - [x] Inspeccionar `iniciar_pos.bat` e identificar causa raíz (`flutter run -d chrome` abre perfil temporal efímero + pestañas adicionales y borra IndexedDB al reiniciar).
  - [x] Corregir `iniciar_pos.bat` para liberar puertos `3000`/`8080`, usar `flutter run -d web-server --web-port=3000 --web-hostname=127.0.0.1` y abrir exactamente **1 pestaña** en `http://localhost:3000` cuando el puerto responda (conservando IndexedDB persistente).
- [x] **3. Verificación Tanda 1:**
  - [x] `flutter analyze`: 0 errores (`No issues found!`).
  - [x] `flutter test test/tanda1_persistence_and_timezone_test.dart`: 2/2 pasando en verde.
  - [x] `go test -v ./...`: todos los paquetes pasando en verde (`cmd/api` e `internal/sync`).

---

## 🟠 TANDA 2: Restaurar "Periodo Personalizado" en el Historial (Fecha Inicio y Fecha Fin)

- [x] **1. Opción "Personalizado (Elegir fechas)" en `sales_history_screen.dart`:**
  - [x] Agregar opción "Personalizado (Elegir fechas)" con ícono de calendario al menú vertical del botón izquierdo (`Periodo`).
  - [x] Abrir `showDateRangePicker` estilizado con `#1F4E79`, `firstDate: DateTime(2020)`, `lastDate: DateTime.now()`, precargando el último rango seleccionado.
  - [x] Aplicar rango exacto `00:00:00` local a `23:59:59.999` local respetando la conversión horaria de Tanda 1.
  - [x] Actualizar etiqueta compacta del botón (`dd/MM - dd/MM` en móvil, `dd/MM/yyyy - dd/MM/yyyy` en escritorio) sin overflow y recargar lista + KPIs combinando con el filtro de Estatus.
  - [x] Permitir reabrir el selector al tocar nuevamente "Personalizado (Elegir fechas)".
- [x] **2. Verificación Tanda 2:**
  - [x] Prueba de widget en `client/test/tanda2_custom_date_range_test.dart` validando rango personalizado, filtrado, etiqueta, combinación con estatus, reapertura y 0 overflows en `390x844` y `1440x900`.
  - [x] `flutter analyze` (0 errores) y `flutter test` (7/7 en verde).

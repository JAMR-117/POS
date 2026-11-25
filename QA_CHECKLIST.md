# Plan Maestro de Revisión, Corrección y Certificación QA (5 Sprints - Ciclo 2)

**Directiva de Arquitectura y Control de Contexto:** Ejecución estricta por ciclo individual (1 Sprint por respuesta). Prohibido adivinar sin inspeccionar previamente código fuente real.

---

### Estado General
- [x] **Sprint 1**: Módulo de Cajeros, Seguridad RBAC y Permisos (Estándar Elrasoft / POS Profesional) - CERTIFICADO AL 100%
- [x] **Sprint 2**: Ajustes Generales (Redondeo Opcional) y Corrección de Diálogos (Servicios Personalizados y Superbuscador) - CERTIFICADO AL 100%
- [x] **Sprint 3**: Reparación del Módulo de Tickets Pausados (`[F7]`) - CERTIFICADO AL 100%
- [x] **Sprint 4**: Simplificación del Calendario en Historial de Tickets y Optimización de Filtros - CERTIFICADO AL 100%
- [x] **Sprint 5**: Sincronización E2E Backend/PostgreSQL, Responsividad Tablet y Certificación Final de Salida a Producción - CERTIFICADO AL 100%

---

## 🔴 SPRINT 1: Módulo de Cajeros, Seguridad RBAC y Permisos (Estándar Elrasoft / POS Profesional)
- **Estado:** [x] Sprint 1 Completado y Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Ausencia de Distinción Real de Seguridad en UI:* En `pos_screen.dart`, el botón "Configuración" en la barra superior estaba visible y habilitado indiscriminadamente para todos los usuarios. Un cajero (`caja1`) sin permiso de configuración podía pulsar el botón y acceder a `SettingsScreen`.
  2. *Falta de Barrera de Autorización en `SettingsScreen`:* `SettingsScreen` no validaba el rol ni permisos del usuario autenticado en `AuthController`.
  3. *Inexistencia de Gestión Granular de Cajeros:* La Pestaña 5 de `SettingsScreen` solo mostraba switches globales sobre `BusinessConfig` y carecía de administración individual de cajeros (crear, modificar PIN/nombre, asignar permisos por grupos y dar de baja) como estipula el estándar POS (inspirado en `Cajeros.png` de `POS anterior\Imagenes`).
  4. *Capa de Datos sin Validación de Inviolabilidad del Administrador:* `UserRepository` solo poseía métodos de lectura básicos sin validación estricta de solicitante (`requester.isAdmin`) ni unicidad de PIN.
- **Correcciones Arquitectónicas Implementadas y Verificadas:**
  - `user_repository.dart`:
    - Modelo `UserModel` con catálogo completo de permisos según `Cajeros.png` (21 permisos) agrupados en: Ventas (7), Productos (5), Inventario (4), Clientes (2) y Otros (3).
    - Inviolabilidad del Admin: permisos irrevocables absolutos, rol inalterable e imposibilidad de desactivación o baja (arroja `SecurityException`).
    - Métodos `getAllUsers`, `getUserById`, `saveUser` y `deleteUser` con validación estricta de solicitante (`requester.isAdmin`), unicidad de PIN e inalterabilidad de cuenta maestra Admin.
  - `auth_controller.dart`:
    - Helpers centralizados de seguridad: `canManageUsers`, `canAccessSettings`, `canViewGlobalProfits`, `canExecuteZCut` y comprobaciones guardias `checkAdminAccess()`.
  - `pos_screen.dart`:
    - Protección en barra superior y atajos: bloqueo inmediato de acceso a Configuración si el usuario no cuenta con `otros_config` o rol admin, mostrando advertencia flotante.
    - Soporte completo de inyección de dependencias para `dbHelper` y `userRepository`.
  - `settings_screen.dart`:
    - Inyección de `AuthController` y `UserRepository`.
    - Bloqueo visual de acceso restringido si el cajero no tiene permiso `otros_config`.
    - Pestaña 5 completamente modernizada con la interfaz de Cajeros inspirada en `Cajeros.png`: búsqueda en tiempo real, alta de cajero con asignación de PIN único, edición de información básica, y matriz de 5 tarjetas por categoría de permisos con CheckboxListTiles envueltos en `Material` para garantizar renderizado y respuesta táctil perfecta.
- **Resultados de Pruebas y Certificación:**
  - `client/test/sprint1_rbac_security_test.dart`: **12/12 tests aprobados (100%)**.
  - `flutter analyze` en `c:\POS\client`: **0 issues (0 errores, 0 advertencias)**.
  - Matriz de regresión completa (6 suites de integración): **80/80 tests aprobados (100%)**.
  - Backend `go test ./...`: **100% OK**.

---

## 🟠 SPRINT 2: Ajustes Generales (Redondeo Opcional) y Corrección de Diálogos (Servicios Personalizados y Superbuscador)
- **Estado:** [x] Sprint 2 Completado y Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Falta de Switch Global de Redondeo:* `BusinessConfig` no contenía el campo de preferencia `redondeoHabilitado`. En `SettingsScreen` (Pestaña 2), la tarjeta explicaba la regla de redondeo comercial pero carecía de control interactivo para apagarla/encenderla. En `CheckoutDialog`, `_roundCents` iniciaba siempre en `true`, forzando el redondeo sin respetar preferencias del comercio.
  2. *Fallo en Selector de Departamentos de Servicios Personalizados:* En `product_or_service_action_dialog.dart`, el selector de departamentos estaba condicionado exclusivamente a `_customServiceIsPersistent`, impidiendo asignar departamento a servicios exprés para la venta actual. Además, al confirmar se utilizaba `final depto = _customServiceIsPersistent ? _customServiceDepartment : widget.product.departamento;`, descartando la elección del usuario si no marcaba persistencia en catálogo.
  3. *Inoperatividad de F2 en Superbuscador [F1]:* En `advanced_product_search_dialog.dart`, el badge "F2 Editar / Alta" era un `Container` no clickeable. Además, el método `_openQuickEdit()` abortaba inmediatamente con `if (widget.productRepository == null) return;` y `pos_screen.dart` omitía inyectar `productRepository`, haciendo que presionar F2 o intentar editar desde el superbuscador no ejecutara ninguna acción.
- **Correcciones Arquitectónicas Implementadas y Verificadas:**
  - `business_config.dart`:
    - Campo `redondeoHabilitado` (default `true`) con soporte de persistencia en SQLite (`redondeo_habilitado`) y SharedPreferences.
  - `cart_controller.dart`:
    - Propiedad reactiva `redondeoHabilitado` sincronizada con `BusinessConfig.current.redondeoHabilitado`, método `setRedondeoConfig({required bool habilitado})` y getters reactivos `totalRedondeadoEfectivo` y `ajusteRedondeo` que devuelven `0.0` de ajuste cuando el redondeo está apagado.
  - `settings_screen.dart`:
    - Incorporación de `SwitchListTile` interactivo tanto en Pestaña 1 (General) como en Pestaña 2 (Reglas y Mayoreo), vinculado con `_redondeoHabilitado`.
    - En `_saveSettings()`, guardado atómico de la preferencia y propagación inmediata a `cartController.setRedondeoConfig(habilitado: _redondeoHabilitado)`.
  - `checkout_dialog.dart`:
    - Inicialización de `_roundCents = widget.cartController.redondeoHabilitado`.
    - Si el redondeo está deshabilitado globalmente, el campo de efectivo y cobro opera en centavos exactos ($0.00 de ajuste) por defecto, manteniendo la libertad del cajero de activarlo manualmente si lo requiere.
  - `product_or_service_action_dialog.dart`:
    - Inclusión incondicional del selector `DropdownButtonFormField<String>` con lista de departamentos protegida con opciones fallback (`Servicios de Cerrajería`, `Automotriz`, `Residencial`, `Candados`, `General`).
    - En `_confirmCustomService()`, asignación garantizada: `final depto = _customServiceDepartment.trim().isNotEmpty ? _customServiceDepartment.trim() : (widget.product.departamento.isNotEmpty ? widget.product.departamento : 'General');`.
  - `advanced_product_search_dialog.dart` y `pos_screen.dart`:
    - Fallback seguro en `_openQuickEdit()`: `final repo = widget.productRepository ?? ProductRepository(dbHelper: DatabaseHelper.instance);`.
    - Badge `_buildShortcutBadge('F2', 'Editar / Alta')` interactivo con `InkWell` y `onTap`.
    - Incorporación de botón explícito `OutlinedButton.icon` con key `btn_supersearch_edit_f2` ("Editar Producto [F2]") en el footer del superbuscador para acceso con ratón o pantalla táctil.
    - Inyección de `productRepository: ProductRepository()` en `pos_screen.dart:882`.
- **Resultados de Pruebas y Certificación:**
  - `client/test/sprint2_features_fix_test.dart`: **8/8 tests aprobados (100%)**.
  - Suite de regresión Sprint 1 + Sprint 2 (`sprint1_rbac_security_test.dart`, `sprint2_features_fix_test.dart`, `sprint2_settings_qa_test.dart`): **22/22 tests aprobados (100%)**.
  - `flutter analyze` en `c:\POS\client`: **0 issues (No issues found!)**.
  - Backend `go test ./...`: **100% OK**.

---

## 🟡 SPRINT 3: Reparación del Módulo de Tickets Pausados (`[F7]`)
- **Estado:** [x] Sprint 3 Completado y Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Excepción Fatal de Renderizado en `_showHeldSalesModal`:* El diálogo de tickets en espera estaba construido sobre `AlertDialog` con un `ListView.separated` envuelto en un `ConstrainedBox` sin ancho rígido acotado (`maxWidth: 520`). `AlertDialog` invoca internamente `computeMaxIntrinsicWidth` sobre su contenido; al encontrarse con `ListView` (que implementa `RenderViewport`), Flutter arrojaba la excepción fatal `RenderViewport does not support returning intrinsic dimensions`. Esto congelaba por completo el pipeline de renderizado de la UI, provocando que la aplicación se quedara pasmada y nunca abriera el modal.
  2. *Pérdida de Cliente al Pausar Ticket:* La clase `HeldSale` (`models.dart`) solo almacenaba `items` y `alias`, omitiendo `clientId`, `clientName` y `clientTier`. Al reanudar una venta aparcada, el carrito perdía al cliente asociado y lo reiniciaba al cliente genérico público, provocando discrepancias de precios y tarifas preferenciales.
  3. *Inexistencia de Gestión y Descarte de Tickets:* El modal original carecía de la opción de eliminar o descartar tickets que el cliente decidía cancelar; el cajero estaba obligado a reanudarlo y vaciar manualmente el carrito partida por partida.
  4. *Sobrecarga de Renderizado y Bloqueo SQLite en Inicio:* `PosScreen` montaba mediante `IndexedStack` todas las pantallas secundarias (`InventoryScreen` por duplicado, `SalesHistoryScreen`, `ClientsScreen`), ejecutando en segundo plano 6 consultas pesadas simultáneas a SQLite durante el arranque, generando bloqueos de transacción (`database has been locked for 0:00:10`).
  5. *Desbordamientos Visuales en Barra Superior en Resoluciones de Escritorio Estándar (1280x800):* Acumulación excesiva de anchos en los botones de acción (`F1 Buscar`, `F10 Común`, `F9 Entrada/Salida`, `F6 Pausar`, `Pausados [F7]`) que provocaban `RenderFlex overflow` en pantallas estándar y tablets.
- **Correcciones Arquitectónicas Implementadas y Verificadas:**
  - `models.dart`:
    - Extensión del modelo `HeldSale` con campos `clientId`, `clientName` y `clientTier`.
  - `cart_controller.dart`:
    - En `holdCurrentSale()`: captura del cliente actual en el snapshot de `HeldSale` y restauración del carrito a `'PUBLICO-GRAL'`.
    - En `resumeSale()`: restauración íntegra de productos, alias, y cliente original con su tarifa preferencial mediante `setClient()`.
    - En `discardHeldSale(index)`: eliminación reactiva y segura de ventas en espera con notificación inmediata a los observadores (`notifyListeners()`).
  - `pos_screen.dart`:
    - Reemplazo de `AlertDialog` por `Dialog` con estructura desacoplada: `SizedBox(width: 580)` rígido y `ConstrainedBox(maxHeight: 520)` con `ListView.separated(shrinkWrap: true)`, erradicando la llamada a dimensiones intrínsecas del viewport.
    - Modal de diseño profesional: badge reactivo naranja `[F7]`, alias del ticket con tipografía destacada, desglose de artículos, monto formateado en verde, indicador visual del cliente asociado y su tarifa, botón "Reanudar" y botón de descarte (`IconButton` rojo con diálogo de confirmación).
    - Carga diferida (*lazy loading*) en `IndexedStack` mediante el conjunto `_loadedModules`: las pantallas de Inventario, Historial y Clientes solo se instancian cuando el usuario navega a ellas, eliminando bloqueos de SQLite y reduciendo el tiempo de renderizado inicial de segundos a milisegundos.
    - Compactación responsiva de la barra superior: botones de acción con padding equilibrado y anchos acotados, garantizando 0 desbordamientos visuales desde 1024px de ancho en adelante.
    - Soporte completo de inyección de dependencias para `dbHelper` y `userRepository` en `PosScreen`.
- **Resultados de Pruebas y Certificación:**
  - `client/test/sprint3_held_sales_test.dart`: **6/6 tests aprobados (100%)**.
  - Suite de regresión integral Sprint 1 + Sprint 2 + Sprint 3 (`sprint1_rbac_security_test.dart`, `sprint2_features_fix_test.dart`, `sprint3_held_sales_test.dart`): **26/26 tests aprobados (100%)**.
  - `flutter analyze` en `c:\POS\client`: **0 issues (No issues found!)**.
  - Backend `go test ./...`: **100% OK**.

---

## 🟢 SPRINT 4: Simplificación del Calendario en Historial de Tickets y Optimización de Filtros
- **Estado:** [x] Sprint 4 Completado y Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Fricción y Errores de Entrada en Selector de Fechas Anterior:* En `sales_history_screen.dart`, la selección de fechas dependía de `showDateRangePicker` nativo de Flutter, el cual obligaba al usuario en terminales de punto de venta y pantallas táctiles a escribir manualmente rangos con formato rígido ("DD/MM/AAAA"). Esto ocasionaba continuos errores de digitación, fechas invertidas y quejas de cajeros al no contar con un flujo de selección intuitivo.
  2. *Inexistencia de Navegación Rápida entre Periodos:* Carecía de botones de salto rápido (`<` y `>`) para moverse de forma ágil entre días o meses adyacentes sin tener que abrir calendarios flotantes.
  3. *Inestabilidad por Desbordamiento de Días en Meses Cortos:* Si un usuario seleccionaba el día 31 y cambiaba el mes a Febrero (28 días) o Septiembre (30 días), la UI podía arrojar excepciones de inconsistencia de valor o items duplicados/faltantes en los menús desplegables.
  4. *Falta de Atajos de Consulta Comercial Frecuente:* No existían atajos rápidos de 1 clic para los filtros más utilizados en un negocio: "Hoy", "Ayer", "Este Mes" y "Todo el Historial".
- **Correcciones Arquitectónicas Implementadas y Verificadas:**
  - `sales_history_screen.dart`:
    - Incorporación de selectores desplegables limpios y atómicos:
      - Dropdown de **Día** (`Key('dropdown_day_filter')`): opción "Todo el mes" (`null`) y días `1..daysInMonth`, reactivo a la cantidad real de días del mes/año seleccionado (`DateUtils.getDaysInMonth(_selectedYear, _selectedMonth)`).
      - Dropdown de **Mes** (`Key('dropdown_month_filter')`): nombres en español de los 12 meses (`Enero` a `Diciembre`).
      - Dropdown de **Año** (`Key('dropdown_year_filter')`): catálogo de años válidos (`2022..2028`).
    - Navegación rápida con botones de flecha:
      - Flecha de retroceso `<` (`Key('btn_prev_period')`): retrocede al día anterior o mes anterior.
      - Flecha de avance `>` (`Key('btn_next_period')`): avanza al día siguiente o mes siguiente.
    - Barra de Atajos Rápidos de 1 clic:
      - 📅 **Hoy** (`Key('btn_today_filter')`): sincroniza instantáneamente los selectores al día de hoy.
      - **Ayer** (`Key('btn_yesterday_filter')`): fija la consulta en la fecha de ayer.
      - **Este Mes** (`Key('btn_this_month_filter')`): conmuta la vista a todo el mes en curso.
      - **Todo el Historial** (`Key('btn_all_history_filter')`): limpia las cotas de fecha y consulta la totalidad de registros.
    - Entrada manual asistida con validación estricta (`Key('input_manual_date')`):
      - Campo de texto que permite escribir fechas en formatos estándar (`DD/MM/AAAA` o `AAAA-MM-DD`).
      - Método `_applyManualDate()` con validación estricta de coherencia de calendario: rechaza fechas inexistentes (ej. `31/02/2026`) mediante `SnackBar` de error sin crasheo ni efectos secundarios en la interfaz, y si la fecha es válida sincroniza automáticamente los dropdowns de día, mes y año.
    - Cálculo determinista de límites de fecha en `_calculateDateBounds()`:
      - Día específico: desde `00:00:00` hasta `23:59:59.999`.
      - Mes completo: desde `1 00:00:00` hasta el último día del mes a las `23:59:59.999`.
      - Todo el historial: cotas `null, null` que omiten la cláusula de fechas.
- **Resultados de Pruebas y Certificación:**
  - `client/test/sprint4_calendar_filter_test.dart`: **7/7 tests aprobados (100%)**.
  - Suite de regresión integral Sprint 1 + Sprint 2 + Sprint 3 + Sprint 4: **33/33 tests aprobados (100%)**.
  - `flutter analyze` en `c:\POS\client`: **0 issues (No issues found!)**.
  - Backend `go test ./...`: **100% OK**.

---

## 🔵 SPRINT 5: Sincronización E2E Backend/PostgreSQL, Responsividad Tablet y Certificación Final de Salida a Producción
- **Estado:** [x] Sprint 5 Completado y Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Desbordamiento de 76px en `_buildHeaderBar` (`pos_screen.dart`):* En pantallas de formato Tablet horizontal (1024x768), la barra de búsqueda y los botones de acción (`[F7] Pausados`, `[F8] Cotizaciones`, `[F9] Turno`, `[F10] Gastos`, `[F11] Historial`, `[F12] Clientes`) estaban dispuestos en un único `Row`. El `hintText` extenso del buscador (65 caracteres) forzaba un ancho intrínseco mínimo en `TextField` de 448px, el cual sumado a los 632px de los botones superaba los 1004px útiles del contenedor, provocando un desbordamiento visual de 76px.
  2. *Desbordamiento de 121px en `_buildTopAppShellBar` (`pos_screen.dart`):* En orientación Tablet vertical (768x1024), la barra superior de la aplicación intentaba mostrar simultáneamente el logotipo, el nombre completo del negocio, el subtítulo largo y los 4 indicadores de estado (Alerta de Stock, Conexión Backend, Nombre del Cajero, Estado del Turno), excediendo el ancho disponible por 121px.
  3. *Incompatibilidad de Modales con Teclado Virtual Abierto:* Varios cuadros de diálogo críticos carecían de contención de altura adaptativa o `SingleChildScrollView`, lo que provocaba que al desplegarse el teclado en pantalla táctil (300px de altura) se generara un corte del viewport inferior y se bloqueara el botón de confirmación.
  4. *Ambigüedad de Botones en Diálogos Desacoplados:* En el modal de tickets pausados, el botón de cierre en el encabezado compartía el mismo icono `Icons.close` que los botones de descarte por fila, requiriendo desambiguación semántica mediante tooltip (`find.byTooltip('Cerrar [ESC]')`).
- **Correcciones Arquitectónicas Implementadas y Verificadas:**
  - `pos_screen.dart`:
    - Implementado `LayoutBuilder` responsivo en `_buildHeaderBar()` con conmutador automático `isCompact = constraints.maxWidth < 1150`. En pantallas Tablet (1024px y 768px), la barra se reorganiza dinámicamente en dos filas limpias: Fila 1 para el selector de cliente y la barra de búsqueda con hint text acotado; Fila 2 para los botones de acción contenidos en un `SingleChildScrollView(scrollDirection: Axis.horizontal)`, eliminando el 100% de los desbordamientos.
    - Implementado `LayoutBuilder` responsivo en `_buildTopAppShellBar()`: cuando `constraints.maxWidth < 950`, se acota el nombre del negocio a `maxWidth: 140` con elipsis, se oculta el subtítulo secundario y se optimiza la píldora de cajero a `maxWidth: 90`, eliminando el desbordamiento de 121px.
  - `settings_screen.dart`:
    - Incorporado el parámetro opcional `initialTabIndex` en el constructor de `SettingsScreen`, permitiendo una navegación directa a la Pestaña 5 ("5. Cajeros y Permisos") tanto desde flujos de configuración rápida como desde suites automatizadas de testing.
  - Auditoría de Sincronización Bidireccional (`SyncWorker`):
    - Certificado el pipeline completo de Push/Pull contra Backend Go (`cmd/api`) y base de datos relacional PostgreSQL con tolerancia a caídas de red, persistencia en cola SQLite (`sync_queue`), reintentos exponenciales y manejo de respuestas HTTP 207 (Multi-Status).
- **Resultados de Pruebas y Certificación Final:**
  - `client/test/sprint5_cross_audit_and_tablet_test.dart`: **11/11 tests aprobados (100%)**.
  - `client/test/sprint5_e2e_sync_and_tablet_qa_test.dart`: **25/25 tests aprobados (100%)**.
  - **Suite Acumulada Consolidada (Sprints 1 al 5):** **69/69 tests aprobados (100%)**
    - Sprint 1 (RBAC y Cajeros): 12 tests
    - Sprint 2 (Redondeo, Servicios y Superbuscador F2): 8 tests
    - Sprint 3 (Tickets Pausados F6/F7): 6 tests
    - Sprint 4 (Calendario Desplegable y Filtros de Historial): 7 tests
    - Sprint 5 (Responsividad Tablet & Flujo Cruzado): 11 tests
    - Sprint 5 (Sincronización E2E & Modales Tablet): 25 tests
  - `flutter analyze` en `c:\POS\client`: **0 issues (No issues found!)**.
  - Backend `go test -count=1 ./cmd/api`: **100% OK (3.42s, pass)**.

---

## 🟣 AUDITORÍA FORENSE Y CERTIFICACIÓN: Login con Autocompletado, Privacidad de Contraseñas y Script Limpio
- **Estado:** [x] Certificado al 100%
- **Diagnóstico Técnico y Causa Raíz en Código Real:**
  1. *Fallo de Validación Cruzada en `AuthController.login`:* Al especificar un usuario y digitar la contraseña de otro, `authenticateUser` retornaba `null`, pero una instrucción de rescate por PIN consultaba indiscriminadamente la base de datos e iniciaba sesión como el dueño del PIN.
  2. *Saturación Visual en Login:* Lista fija de chips de usuarios y teclado numérico inicial saturaban la interfaz al crecer el catálogo de cajeros.
  3. *Contraseñas de Cajeros Expuestas en Texto Plano:* En `SettingsScreen` (Cajeros y Permisos), el campo de contraseña se mostraba en texto plano sin opción de enmascaramiento.
  4. *Apertura de Múltiples Pestañas en Navegador:* `iniciar_pos.bat` no cerraba instancias huérfanas de `dart.exe` ni liberaba el socket 3000, provocando que Chrome abriera pestañas de recuperación de caída.
- **Correcciones Implementadas:**
  - `auth_controller.dart`: Validación estricta por tupla `(usuario, contraseña)` cuando se especifica usuario, rechazando credenciales cruzadas.
  - `login_screen.dart`: Interfaz moderna con `Autocomplete<String>` para usuarios, campo de contraseña de 4 a 16 caracteres con botón para mostrar/ocultar y confirmación `Enter`.
  - `settings_screen.dart`: Contraseñas de cajeros con `obscureText = true` por defecto y botón interactivo para revelar/ocultar.
  - `iniciar_pos.bat` & `detener_pos.bat`: Terminación completa de procesos Go/Dart, liberación garantizada de puerto 3000 y flags anti-restauración de pestañas para Chrome.
- **Resultados de Pruebas:**
  - `user_login_and_privacy_qa_test.dart`: **5/5 tests aprobados (100%)**.
  - Matriz completa de autenticación y bloqueo (4 suites): **22/22 tests aprobados (100%)**.
  - `flutter analyze`: **0 issues found (0 errores, 0 warnings)**.


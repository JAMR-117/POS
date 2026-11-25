import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Importaciones de Hardware y Core
import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/sync/sync_api_client.dart';
import 'package:client/data/sync/sync_models.dart';
import 'package:client/data/sync/sync_worker.dart';

// Importaciones de Controladores y Repositorios
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';

// Importaciones de Pantallas y Diálogos
import 'package:client/presentation/screens/login_screen.dart';
import 'package:client/presentation/screens/clients_screen.dart';
import 'package:client/presentation/screens/inventory_screen.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/cash_movement_dialog.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';
import 'package:client/presentation/widgets/client_selection_dialog.dart';
import 'package:client/presentation/widgets/product_or_service_action_dialog.dart';
import 'package:client/presentation/widgets/quote_dialog.dart';
import 'package:client/presentation/widgets/advanced_product_search_dialog.dart';
import 'package:client/presentation/widgets/open_shift_dialog.dart';

// =============================================================================
// TEST FAKES DETERMINISTAS PARA SPRINT 5 E2E & TABLET QA
// =============================================================================

class FakeSyncDatabaseHelper extends DatabaseHelper {
  final Database _db;
  FakeSyncDatabaseHelper(this._db) : super.internal();

  @override
  Future<Database> get database async => _db;

  @override
  Future<String?> getMetadata(String key) async => null;

  @override
  Future<void> setMetadata(String key, String value) async {}

  @override
  Future<List<InventoryMovementRecord>> getInventoryMovements({int limit = 50}) async => [];
}

class FakePrinterService extends PrinterService {
  PrinterConfig _cfg = const PrinterConfig(
    type: PrinterConnectionType.windowsSpooler,
    printerName: 'POS-80-Thermal',
    paperSize: PaperSize.mm80,
  );

  final List<TicketPrintData> printedTickets = [];

  @override
  PrinterConfig get config => _cfg;

  @override
  Future<void> saveConfig(PrinterConfig newConfig) async {
    _cfg = newConfig;
  }

  @override
  Future<List<String>> fetchInstalledPrinters() async {
    return ['POS-80-Thermal', 'EPSON TM-T20'];
  }

  @override
  Future<PrintResult> printSaleTicketAsync(TicketPrintData data, {bool openCashDrawer = true}) async {
    printedTickets.add(data);
    return const PrintResult(success: true, message: 'Impreso correctamente');
  }

  @override
  Future<PrintResult> printTestPage() async {
    return const PrintResult(success: true, message: 'Ticket de prueba enviado.');
  }
}

class FakeUserRepository extends UserRepository {
  final List<UserModel> users = [
    const UserModel(
      id: 'admin-1',
      nombre: 'Administrador Demo',
      pinAcceso: '1234',
      rol: 'admin',
      activo: true,
      permisos: {
        'ventas_cobrar': true,
        'otros_corte': true,
        'inventario_editar': true,
        'configuracion_acceso': true,
      },
    ),
  ];

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    try {
      return users.firstWhere((u) => u.pinAcceso == pin && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getActiveUsers() async => users;
}

class FakeClientRepository extends ClientRepository {
  final List<Cliente> clients = [
    Cliente(
      id: 'cli-001',
      nombre: 'Cliente Taller Mecánico',
      rfcODni: 'RFC123456789',
      telefono: '5511223344',
      tarifaPreferencial: 'Taller',
      limiteCredito: 5000.0,
      saldoDeudor: 1200.0,
      activo: true,
    ),
  ];

  @override
  Future<List<Cliente>> getClients([String query = '']) async => List.unmodifiable(clients);

  Future<Cliente?> getClientById(String id) async {
    try {
      return clients.firstWhere((c) => c.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<ClientMovementItem>> getClientAccountHistory(String clienteId) async => [];

  @override
  Future<void> saveClient(Cliente client) async {
    clients.removeWhere((c) => c.id == client.id);
    clients.add(client);
  }
}

class FakeProductRepository extends ProductRepository {
  final List<Product> catalog = [
    Product(
      id: 'prod-001',
      nombre: 'Llave Forja Ford H75',
      descripcion: 'Llave automotriz estándar',
      sku: 'FO-H75',
      codigoBarras: '7501234567890',
      departamento: 'Automotriz',
      marca: 'JMA',
      codigoEquivalencia: 'H75-P',
      ubicacion: 'Gaveta A-1',
      precioCompra: 12.0,
      precioVenta: 50.0,
      precioCerrajero: 30.0,
      precioTaller: 35.0,
      precioMayoreo: 25.0,
      cantidadMayoreo: 10.0,
      stockActual: 45.0,
      stockMinimo: 10.0,
      esServicio: false,
    ),
  ];

  @override
  Future<List<Product>> getAllProducts() async => List.unmodifiable(catalog);

  @override
  Future<List<Product>> searchProducts({
    String? query,
    String? departamento,
    String? marca,
    bool? soloServicios,
    bool? soloFisicos,
    String? sortBy,
  }) async => List.unmodifiable(catalog);

  @override
  Future<List<String>> getDistinctLocations() async => ['Gaveta A-1'];
}

class FakeShiftRepository extends ShiftRepository {
  ShiftRecord? activeShift;
  ShiftSummary? summary;

  FakeShiftRepository({this.activeShift, this.summary});

  @override
  Future<ShiftRecord?> getActiveShift() async => activeShift;

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    return summary ??
        const ShiftSummary(
          shiftId: 'shift-1',
          montoInicial: 800.0,
          ventasEfectivo: 1200.0,
          ventasTarjeta: 600.0,
          ventasTransferencia: 0.0,
          totalVentas: 1800.0,
          totalTickets: 6,
          totalEfectivoEsperado: 2000.0,
          entradasEfectivo: 0.0,
          salidasEfectivo: 0.0,
          gananciaEstimada: 750.0,
          ventasPorDepartamento: {'Automotriz': 1800.0},
        );
  }

  @override
  Future<ShiftSummary> generateCorteX(String shiftId) async => getShiftSummary(shiftId);

  @override
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async => getShiftSummary('consol');
}

class FakeSalesRepository extends SalesRepository {
  final List<Product> services = [];

  @override
  Future<List<Product>> getApplicableServicesForDepartment(String departamento) async => services;

  @override
  Future<List<Product>> searchProductsAdvanced(String query, {int limit = 35}) async => [
        Product(
          id: 'prod-001',
          nombre: 'Llave Forja Ford H75',
          descripcion: 'Llave automotriz estándar',
          sku: 'FO-H75',
          codigoBarras: '7501234567890',
          departamento: 'Automotriz',
          marca: 'JMA',
          codigoEquivalencia: 'H75-P',
          ubicacion: 'Gaveta A-1',
          precioCompra: 12.0,
          precioVenta: 50.0,
          stockActual: 45.0,
          stockMinimo: 10.0,
          esServicio: false,
        ),
      ];

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async => [];

  @override
  Future<List<SaleDetailItem>> getSaleDetails(String ventaId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getInventoryMovements({
    DateTime? startDate,
    DateTime? endDate,
    String? query,
    int limit = 300,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getCashMovements({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getCreditPayments({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => [];
}

// =============================================================================
// MAIN TEST SUITE - SPRINT 5 E2E SYNC & TABLET QA
// =============================================================================

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  // ---------------------------------------------------------------------------
  // GRUPO 1: SINCRONIZACIÓN BIDIRECCIONAL E2E (PUSH + PULL CON POSTGRES/GO)
  // ---------------------------------------------------------------------------
  group('Sprint 5 - Grupo 1: Sincronización Bidireccional E2E', () {
    late Database db;
    late FakeSyncDatabaseHelper dbHelper;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      dbHelper = FakeSyncDatabaseHelper(db);

      // Crear esquema idéntico a SQLite de producción para sincronización
      await db.execute('''
        CREATE TABLE sync_queue (
          id TEXT PRIMARY KEY,
          event_type TEXT NOT NULL,
          payload TEXT NOT NULL,
          sync_status TEXT DEFAULT 'pending',
          retry_count INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          synced_at TEXT,
          error_code TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE productos (
          id TEXT PRIMARY KEY,
          codigo_barras TEXT,
          sku TEXT,
          nombre TEXT NOT NULL,
          descripcion TEXT NOT NULL,
          marca TEXT,
          codigo_equivalencia TEXT,
          ubicacion TEXT,
          precio_compra REAL DEFAULT 0,
          precio_venta REAL DEFAULT 0,
          precio_cerrajero REAL,
          precio_taller REAL,
          precio_mayoreo REAL,
          cantidad_mayoreo REAL,
          stock_actual REAL DEFAULT 0,
          stock_minimo REAL DEFAULT 5,
          es_a_granel INTEGER DEFAULT 0,
          es_servicio INTEGER DEFAULT 0,
          insumo_vinculado_id TEXT,
          cantidad_insumo REAL DEFAULT 1,
          ventas_ultimos_30dias REAL DEFAULT 0,
          total_unidades_vendidas REAL DEFAULT 0,
          departamento TEXT DEFAULT 'General',
          departamentos_aplicables TEXT DEFAULT 'Todos',
          created_at TEXT,
          updated_at TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE clientes (
          id TEXT PRIMARY KEY,
          nombre TEXT NOT NULL,
          telefono TEXT,
          correo TEXT,
          direccion TEXT,
          limite_credito REAL DEFAULT 0,
          saldo_deudor REAL DEFAULT 0,
          created_at TEXT
        )
      ''');
    });

    tearDown(() async {
      await db.close();
    });

    test('1.1. Push Exitoso: Despacho de Eventos y ACK del Servidor', () async {
      final nowIso = DateTime.now().toUtc().toIso8601String();

      await db.insert('sync_queue', {
        'id': 'evt-sale-001',
        'event_type': 'VENTA_REGISTRADA',
        'payload': jsonEncode({
          'venta_id': 'v-001',
          'folio_ticket': 'T-001',
          'totales': {'total': 350.0},
        }),
        'sync_status': 'pending',
        'retry_count': 0,
        'created_at': nowIso,
      });

      await db.insert('sync_queue', {
        'id': 'evt-cash-002',
        'event_type': 'MOVIMIENTO_CAJA',
        'payload': jsonEncode({
          'movimiento_id': 'mov-002',
          'tipo': 'entrada',
          'monto': 200.0,
        }),
        'sync_status': 'pending',
        'retry_count': 0,
        'created_at': nowIso,
      });

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response('{"status":"ok"}', 200);
        }
        if (request.url.path == '/api/v1/sync') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final events = body['events'] as List<dynamic>;
          expect(events.length, 2);

          return http.Response(
            jsonEncode({
              'acks': ['evt-sale-001', 'evt-cash-002'],
              'errors': {},
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/sync/pull') {
          return http.Response(jsonEncode({'products': [], 'clients': []}), 200);
        }
        return http.Response('Not found', 404);
      });

      final apiClient = SyncApiClient(baseUrl: 'http://127.0.0.1:8080', client: mockHttp);
      final worker = SyncWorker(dbHelper: dbHelper, apiClient: apiClient);

      await worker.processPendingQueue();

      final rows = await db.query('sync_queue');
      expect(rows.length, 2);
      expect(rows[0]['sync_status'], 'synced');
      expect(rows[0]['synced_at'], isNotNull);
      expect(rows[1]['sync_status'], 'synced');
      expect(rows[1]['synced_at'], isNotNull);
      expect(worker.pendingCount, 0);
      expect(worker.status, SyncStatusState.synced);
    });

    test('1.2. Fallos Parciales (Multi-Status 207) e Incremento de Reintentos', () async {
      final nowIso = DateTime.now().toUtc().toIso8601String();

      await db.insert('sync_queue', {
        'id': 'evt-ok-001',
        'event_type': 'VENTA_REGISTRADA',
        'payload': jsonEncode({'venta_id': 'v-ok'}),
        'sync_status': 'pending',
        'retry_count': 0,
        'created_at': nowIso,
      });

      await db.insert('sync_queue', {
        'id': 'evt-fail-002',
        'event_type': 'AJUSTE_INVENTARIO',
        'payload': jsonEncode({'ajuste_id': 'aj-err'}),
        'sync_status': 'pending',
        'retry_count': 4,
        'created_at': nowIso,
      });

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') return http.Response('{"status":"ok"}', 200);
        if (request.url.path == '/api/v1/sync') {
          return http.Response(
            jsonEncode({
              'acks': ['evt-ok-001'],
              'errors': {'evt-fail-002': 'ERR_INVALID_PRODUCT_ID'},
            }),
            207,
          );
        }
        if (request.url.path == '/api/v1/sync/pull') {
          return http.Response(jsonEncode({'products': [], 'clients': []}), 200);
        }
        return http.Response('Not found', 404);
      });

      final apiClient = SyncApiClient(baseUrl: 'http://127.0.0.1:8080', client: mockHttp);
      final worker = SyncWorker(dbHelper: dbHelper, apiClient: apiClient);

      await worker.processPendingQueue();

      final rowOk = (await db.query('sync_queue', where: "id = 'evt-ok-001'")).first;
      expect(rowOk['sync_status'], 'synced');

      final rowFail = (await db.query('sync_queue', where: "id = 'evt-fail-002'")).first;
      expect(rowFail['retry_count'], 5);
      expect(rowFail['sync_status'], 'failed');
      expect(rowFail['error_code'], 'ERR_INVALID_PRODUCT_ID');
    });

    test('1.3. Cola Offline y Reanudación Automática sin Pérdida de Datos', () async {
      final nowIso = DateTime.now().toUtc().toIso8601String();

      await db.insert('sync_queue', {
        'id': 'evt-offline-001',
        'event_type': 'VENTA_REGISTRADA',
        'payload': jsonEncode({'venta_id': 'v-offline'}),
        'sync_status': 'pending',
        'retry_count': 0,
        'created_at': nowIso,
      });

      bool serverOnline = false;

      final mockHttp = MockClient((request) async {
        if (!serverOnline) {
          return http.Response('Service Unavailable', 503);
        }
        if (request.url.path == '/health') return http.Response('{"status":"ok"}', 200);
        if (request.url.path == '/api/v1/sync') {
          return http.Response(jsonEncode({'acks': ['evt-offline-001'], 'errors': {}}), 200);
        }
        if (request.url.path == '/api/v1/sync/pull') {
          return http.Response(jsonEncode({'products': [], 'clients': []}), 200);
        }
        return http.Response('Not found', 404);
      });

      final apiClient = SyncApiClient(baseUrl: 'http://127.0.0.1:8080', client: mockHttp);
      final worker = SyncWorker(dbHelper: dbHelper, apiClient: apiClient);

      // Intento 1: Servidor caído (Offline)
      await worker.processPendingQueue();
      expect(worker.isOnline, isFalse);
      expect(worker.status, SyncStatusState.offline);
      expect(worker.pendingCount, 1);

      final rowPending = (await db.query('sync_queue')).first;
      expect(rowPending['sync_status'], 'pending');

      // Intento 2: Red restablecida
      serverOnline = true;
      await worker.processPendingQueue();
      expect(worker.isOnline, isTrue);
      expect(worker.status, SyncStatusState.synced);
      expect(worker.pendingCount, 0);

      final rowSynced = (await db.query('sync_queue')).first;
      expect(rowSynced['sync_status'], 'synced');
    });

    test('1.4. Pull Catálogo PostgreSQL: Actualización Local en SQLite', () async {
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') return http.Response('{"status":"ok"}', 200);
        if (request.url.path == '/api/v1/sync') {
          return http.Response(jsonEncode({'acks': [], 'errors': {}}), 200);
        }
        if (request.url.path == '/api/v1/sync/pull') {
          return http.Response(
            jsonEncode({
              'products': [
                {
                  'id': 'prod-pg-1',
                  'codigo_barras': '750999888111',
                  'sku': 'CHIP-ID48',
                  'nombre': 'Transponder Megamos ID48',
                  'descripcion': 'Chip de cristal virgen',
                  'marca': 'JMA',
                  'precio_compra': 45.0,
                  'precio_venta': 120.0,
                  'stock_actual': 30.0,
                  'stock_minimo': 5.0,
                  'departamento': 'Electrónica',
                }
              ],
              'clients': [
                {
                  'id': 'cli-pg-1',
                  'nombre': 'Agencia Automotriz del Norte',
                  'telefono': '5544332211',
                  'email': 'contacto@agencianorte.mx',
                  'direccion': 'Av. Principal #100',
                  'limite_credito': 25000.0,
                  'saldo_deudor': 3500.0,
                }
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final apiClient = SyncApiClient(baseUrl: 'http://127.0.0.1:8080', client: mockHttp);
      final worker = SyncWorker(dbHelper: dbHelper, apiClient: apiClient);

      await worker.processPendingQueue();

      final prods = await db.query('productos', where: "id = 'prod-pg-1'");
      expect(prods.length, 1);
      expect(prods.first['sku'], 'CHIP-ID48');
      expect(prods.first['precio_venta'], 120.0);
      expect(prods.first['stock_actual'], 30.0);

      final clients = await db.query('clientes', where: "id = 'cli-pg-1'");
      expect(clients.length, 1);
      expect(clients.first['nombre'], 'Agencia Automotriz del Norte');
      expect(clients.first['saldo_deudor'], 3500.0);
    });

    test('1.5. Soporte Integral de los 6 Tipos de Eventos de Negocio', () async {
      final events = [
        'VENTA_REGISTRADA',
        'VENTA_CANCELADA',
        'AJUSTE_INVENTARIO',
        'MOVIMIENTO_CAJA',
        'CORTE_CAJA_REGISTRADO',
        'ABONO_REGISTRADO',
      ];

      final nowIso = DateTime.now().toUtc().toIso8601String();
      for (int i = 0; i < events.length; i++) {
        await db.insert('sync_queue', {
          'id': 'evt-$i',
          'event_type': events[i],
          'payload': jsonEncode({'type': events[i], 'index': i}),
          'sync_status': 'pending',
          'retry_count': 0,
          'created_at': nowIso,
        });
      }

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/health') return http.Response('{"status":"ok"}', 200);
        if (request.url.path == '/api/v1/sync') {
          return http.Response(
            jsonEncode({
              'acks': List.generate(events.length, (i) => 'evt-$i'),
              'errors': {},
            }),
            200,
          );
        }
        if (request.url.path == '/api/v1/sync/pull') {
          return http.Response(jsonEncode({'products': [], 'clients': []}), 200);
        }
        return http.Response('Not found', 404);
      });

      final apiClient = SyncApiClient(baseUrl: 'http://127.0.0.1:8080', client: mockHttp);
      final worker = SyncWorker(dbHelper: dbHelper, apiClient: apiClient);

      await worker.processPendingQueue();

      final pendingRows = await db.query('sync_queue', where: "sync_status = 'pending'");
      expect(pendingRows.isEmpty, isTrue);
      final syncedRows = await db.query('sync_queue', where: "sync_status = 'synced'");
      expect(syncedRows.length, 6);
    });
  });

  // ---------------------------------------------------------------------------
  // GRUPO 2: RESPONSIVIDAD TABLET CON TECLADO VIRTUAL ABIERTO (0 OVERFLOWS)
  // ---------------------------------------------------------------------------
  group('Sprint 5 - Grupo 2: Responsividad Tablet con Teclado Virtual Abierto', () {
    final tabletResolutions = [
      {'name': 'Tablet Horizontal (1024x768)', 'size': const Size(1024, 768)},
      {'name': 'Tablet Vertical (768x1024)', 'size': const Size(768, 1024)},
    ];

    late AuthController authCtrl;
    late ShiftController shiftCtrl;
    late CartController cartCtrl;
    late FakePrinterService fakePrinter;
    late FakeClientRepository clientRepo;
    late FakeProductRepository productRepo;
    late FakeShiftRepository shiftRepo;
    late FakeSalesRepository salesRepo;
    late FakeSyncDatabaseHelper fakeDbHelper;

    setUp(() async {
      authCtrl = AuthController(userRepository: FakeUserRepository());
      await authCtrl.login('1234');

      shiftRepo = FakeShiftRepository(
        activeShift: ShiftRecord(
          id: 'shift-1',
          usuarioId: 'admin-1',
          montoInicial: 800.0,
          montoVentasEfectivo: 0.0,
          montoVentasTarjeta: 0.0,
          montoVentasOtros: 0.0,
          montoRetiros: 0.0,
          tipoCorte: 'X',
          discrepancia: 0.0,
          fechaApertura: DateTime.now(),
          estado: 'abierto',
        ),
      );
      shiftCtrl = ShiftController(shiftRepository: shiftRepo);
      await shiftCtrl.checkActiveShift();

      cartCtrl = CartController();
      fakePrinter = FakePrinterService();
      clientRepo = FakeClientRepository();
      productRepo = FakeProductRepository();
      salesRepo = FakeSalesRepository();
      fakeDbHelper = FakeSyncDatabaseHelper(await databaseFactoryFfi.openDatabase(inMemoryDatabasePath));
    });

    for (final res in tabletResolutions) {
      final resName = res['name'] as String;
      final targetSize = res['size'] as Size;

      testWidgets('2.1. LoginScreen en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: LoginScreen(
              authController: authCtrl,
              userRepository: FakeUserRepository(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en LoginScreen en $resName con teclado virtual');
      });

      testWidgets('2.2. CheckoutDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        final p = (await productRepo.getAllProducts()).first;
        cartCtrl.addProduct(p);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showDialog(
                    context: ctx,
                    builder: (_) => CheckoutDialog(
                      cartController: cartCtrl,
                      corteCajaId: 'corte-tablet-001',
                      clientRepository: clientRepo,
                    ),
                  ),
                  child: const Text('Cobrar'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Cobrar'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en CheckoutDialog en $resName con teclado virtual');
      });

      testWidgets('2.3. CashMovementDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => CashMovementDialog.show(ctx, shiftCtrl),
                  child: const Text('Movimiento'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Movimiento'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en CashMovementDialog en $resName con teclado virtual');
      });

      testWidgets('2.4. ShiftCutDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => ShiftCutDialog.show(ctx, shiftCtrl, printerService: fakePrinter),
                  child: const Text('Corte'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Corte'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en ShiftCutDialog en $resName con teclado virtual');
      });

      testWidgets('2.5. ClientSelectionDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => ClientSelectionDialog.show(ctx, clientRepository: clientRepo),
                  child: const Text('Seleccionar Cliente'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Seleccionar Cliente'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en ClientSelectionDialog en $resName con teclado virtual');
      });

      testWidgets('2.6. ProductOrServiceActionDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        final p = (await productRepo.getAllProducts()).first;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => ProductOrServiceActionDialog.show(
                    context: ctx,
                    product: p,
                    salesRepository: salesRepo,
                  ),
                  child: const Text('Acción Producto'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Acción Producto'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en ProductOrServiceActionDialog en $resName con teclado virtual');
      });

      testWidgets('2.7. QuoteDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        final p = (await productRepo.getAllProducts()).first;
        cartCtrl.addProduct(p);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => QuoteDialog.show(
                    ctx,
                    items: cartCtrl.items,
                    subtotal: cartCtrl.subtotal,
                    descuentoTotal: cartCtrl.descuentoTotal,
                    total: cartCtrl.total,
                    nombreNegocio: 'CARprog Cerrajería',
                    clienteNombre: 'Cliente Mostrador',
                    printerService: fakePrinter,
                  ),
                  child: const Text('Cotización'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Cotización'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en QuoteDialog en $resName con teclado virtual');
      });

      testWidgets('2.8. AdvancedProductSearchDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => AdvancedProductSearchDialog.show(
                    context: ctx,
                    salesRepository: salesRepo,
                  ),
                  child: const Text('Búsqueda Avanzada'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Búsqueda Avanzada'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en AdvancedProductSearchDialog en $resName con teclado virtual');
      });

      testWidgets('2.9. OpenShiftDialog en $resName con Teclado Virtual Abierto (300px)', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => OpenShiftDialog.show(ctx, shiftCtrl),
                  child: const Text('Abrir Turno'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir Turno'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Overflow en OpenShiftDialog en $resName con teclado virtual');
      });

      testWidgets('2.10. Pantallas Completas (Clients, Inventory, History, Settings) en $resName con Teclado Virtual', (tester) async {
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        // 1. ClientsScreen
        await tester.pumpWidget(
          MaterialApp(
            home: ClientsScreen(
              shiftController: shiftCtrl,
              clientRepository: clientRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en ClientsScreen en $resName con teclado');

        // 2. InventoryScreen
        await tester.pumpWidget(
          MaterialApp(
            home: InventoryScreen(
              apiClient: InventoryApiClient(),
              authController: authCtrl,
              productRepository: productRepo,
              dbHelper: fakeDbHelper,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en InventoryScreen en $resName con teclado');

        // 3. SalesHistoryScreen
        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              authController: authCtrl,
              salesRepository: salesRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en SalesHistoryScreen en $resName con teclado');

        // 4. SettingsScreen
        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              printerService: fakePrinter,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en SettingsScreen en $resName con teclado');
      });
    }
  });
}

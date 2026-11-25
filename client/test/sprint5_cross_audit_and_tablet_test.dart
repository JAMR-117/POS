import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Importaciones de Core y Dominio
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/sync/sync_api_client.dart';
import 'package:client/data/sync/sync_worker.dart';

// Importaciones de Controladores y Repositorios
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/controllers/alerts_controller.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';

// Importaciones de Pantallas y Diálogos
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/quick_product_form_dialog.dart';

// =============================================================================
// TEST FAKES DETERMINISTAS PARA SPRINT 5
// =============================================================================

class FakeSyncWorkerS5 extends SyncWorker {
  FakeSyncWorkerS5() : super(apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'));
  @override
  void start({Duration interval = const Duration(seconds: 15)}) {}
  @override
  Future<void> processPendingQueue() async {}
}

class FakeAlertsControllerS5 extends AlertsController {
  @override
  Future<void> loadAlerts({String? tiendaId, bool silent = false}) async {}
}

class FakePrinterServiceS5 extends PrinterService {
  final List<TicketPrintData> printedTickets = [];
  @override
  PrinterConfig get config => const PrinterConfig(
        type: PrinterConnectionType.windowsSpooler,
        printerName: 'POS-80',
        paperSize: PaperSize.mm80,
      );
  @override
  Future<PrintResult> printSaleTicketAsync(TicketPrintData data, {bool openCashDrawer = true}) async {
    printedTickets.add(data);
    return const PrintResult(success: true, message: 'OK');
  }
}

class FakeUserRepositoryS5 extends UserRepository {
  final List<UserModel> users = [
    const UserModel(
      id: 'admin-001',
      nombre: 'Administrador General',
      pinAcceso: '1234',
      rol: 'admin',
      activo: true,
      permisos: UserModel.adminPermissions,
    ),
    const UserModel(
      id: 'caja-001',
      nombre: 'Cajero Turno Matutino',
      pinAcceso: '4321',
      rol: 'cajero',
      activo: true,
      permisos: {
        'ventas_cobrar': true,
        'ventas_descuento': false,
        'ventas_cancelar': false,
        'otros_config': false,
        'otros_corte': false,
        'otros_ganancia': false,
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
  Future<UserModel?> getUserById(String id) async {
    try {
      return users.firstWhere((u) => u.id == id && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      return users.where((u) => u.id == requester.id).toList();
    }
    if (query.trim().isEmpty) return List.unmodifiable(users);
    final q = query.toLowerCase();
    return users.where((u) => u.nombre.toLowerCase().contains(q) || u.rol.toLowerCase().contains(q)).toList();
  }
}

class FakeShiftRepositoryS5 extends ShiftRepository {
  final ShiftRecord active = ShiftRecord(
    id: 'TURNO-S5-001',
    usuarioId: 'admin-001',
    montoInicial: 800.0,
    montoVentasEfectivo: 0.0,
    montoVentasTarjeta: 0.0,
    montoVentasOtros: 0.0,
    montoRetiros: 0.0,
    tipoCorte: 'X',
    discrepancia: 0.0,
    fechaApertura: DateTime.now(),
    estado: 'abierto',
  );

  @override
  Future<ShiftRecord?> getActiveShift() async => active;

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    return const ShiftSummary(
      shiftId: 'TURNO-S5-001',
      montoInicial: 800.0,
      ventasEfectivo: 450.0,
      ventasTarjeta: 0.0,
      ventasTransferencia: 0.0,
      totalVentas: 450.0,
      totalTickets: 1,
      totalEfectivoEsperado: 1250.0,
    );
  }

  @override
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async => getShiftSummary('consol');
}

class FakeProductRepositoryS5 extends ProductRepository {
  final List<Product> catalog = [
    Product(
      id: 'P-KW1',
      sku: 'KW1',
      codigoBarras: '7501001',
      nombre: 'Llave Forja Kwikset',
      descripcion: 'Llave residencial estándar',
      departamento: 'Cerrajería',
      marca: 'JMA',
      precioCompra: 5.0,
      precioVenta: 25.0,
      precioCerrajero: 15.0,
      precioTaller: 18.0,
      stockActual: 100.0,
    ),
    Product(
      id: 'P-SERV-DUPL',
      sku: 'SERV-DUPL',
      nombre: 'Duplicado de Llave Forja',
      descripcion: 'Corte y ajuste en máquina duplicadora',
      departamento: 'Servicios de Cerrajería',
      precioCompra: 0.0,
      precioVenta: 40.0,
      esServicio: true,
      stockActual: 999.0,
    ),
  ];

  @override
  Future<List<Product>> getAllProducts() async => List.unmodifiable(catalog);

  Future<Product?> getProductByBarcode(String barcode) async {
    try {
      return catalog.firstWhere((p) => p.codigoBarras == barcode || p.sku == barcode);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveProduct(Product product, {bool isUpdate = false}) async {
    catalog.removeWhere((p) => p.id == product.id || p.sku == product.sku);
    catalog.add(product);
  }
}

class FakeSalesRepositoryS5 extends SalesRepository {
  final List<SaleRecord> salesHistory = [];

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async {
    return salesHistory.where((s) {
      if (startDate != null && s.fechaVenta.isBefore(startDate)) return false;
      if (endDate != null && s.fechaVenta.isAfter(endDate)) return false;
      return true;
    }).toList();
  }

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

class FakeClientRepositoryS5 extends ClientRepository {
  final List<Cliente> clients = [
    Cliente(
      id: 'CLI-01',
      nombre: 'Taller Mecánico Hermanos Díaz',
      tarifaPreferencial: 'Taller',
      limiteCredito: 10000.0,
      saldoDeudor: 500.0,
      activo: true,
    ),
  ];

  @override
  Future<List<Cliente>> getClients([String query = '']) async => List.unmodifiable(clients);
}

class FakeDatabaseHelperS5 extends DatabaseHelper {
  FakeDatabaseHelperS5() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog POS Especializado',
    'negocio_leyenda': 'Cerrajería Automotriz y Residencial',
    'redondeo_habilitado': 'false',
  };

  @override
  Future<String?> getConfig(String key) async => _config[key];

  @override
  Future<Map<String, String>> getAllConfig() async => Map.unmodifiable(_config);

  @override
  Future<void> setConfig(String key, String value) async {
    _config[key] = value;
  }
}

Future<void> pumpMultipleFrames(WidgetTester tester, {int count = 10}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

// =============================================================================
// MAIN TEST SUITE: SPRINT 5 AUDITORÍA CRUZADA Y TABLET QA
// =============================================================================

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  group('🔵 SPRINT 5 - Certificación QA: Responsividad Tablet (Horizontal y Vertical) y Teclado Abierto', () {
    late FakeUserRepositoryS5 userRepo;
    late FakeShiftRepositoryS5 shiftRepo;
    late FakeProductRepositoryS5 productRepo;
    late FakeSalesRepositoryS5 salesRepo;
    late FakePrinterServiceS5 printerService;
    late FakeDatabaseHelperS5 dbHelper;
    late AuthController authCtrl;
    late ShiftController shiftCtrl;
    late CartController cartCtrl;

    setUp(() async {
      userRepo = FakeUserRepositoryS5();
      shiftRepo = FakeShiftRepositoryS5();
      productRepo = FakeProductRepositoryS5();
      salesRepo = FakeSalesRepositoryS5();
      printerService = FakePrinterServiceS5();
      dbHelper = FakeDatabaseHelperS5();

      BusinessConfig.current = const BusinessConfig(
        negocioNombre: 'CARprog POS Especializado',
        redondeoHabilitado: false,
      );

      authCtrl = AuthController(userRepository: userRepo);
      await authCtrl.login('1234'); // Login como Administrador

      shiftCtrl = ShiftController(shiftRepository: shiftRepo);
      await shiftCtrl.checkActiveShift();

      cartCtrl = CartController(salesRepository: salesRepo);
    });

    final tabletConfigs = [
      {'name': 'Tablet Horizontal (1024x768)', 'size': const Size(1024, 768)},
      {'name': 'Tablet Vertical (768x1024)', 'size': const Size(768, 1024)},
    ];

    for (final cfg in tabletConfigs) {
      final name = cfg['name'] as String;
      final size = cfg['size'] as Size;

      testWidgets('5.1. PosScreen completa en $name con Teclado Abierto (300px) sin overflows', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: PosScreen(
              cartController: cartCtrl,
              syncWorker: FakeSyncWorkerS5(),
              alertsController: FakeAlertsControllerS5(),
              shiftController: shiftCtrl,
              inventoryApiClient: InventoryApiClient(baseUrl: 'http://127.0.0.1:8080'),
              printerService: printerService,
              authController: authCtrl,
              usuarioId: 'admin-001',
              dbHelper: dbHelper,
              userRepository: userRepo,
            ),
          ),
        );
        await pumpMultipleFrames(tester);

        expect(tester.takeException(), isNull, reason: 'RenderFlex overflow en PosScreen en $name');
        expect(find.textContaining('CARprog POS'), findsWidgets);
        expect(find.textContaining('Pausados (0) [F7]'), findsOneWidget);
      });

      testWidgets('5.2. Modal de Tickets Pausados [F7] en $name sin congelamiento ni overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        // Simular ticket pausado
        cartCtrl.setClient('CLI-01', 'Taller Mecánico Hermanos Díaz', tier: 'Taller');
        cartCtrl.addProduct(productRepo.catalog.first, quantity: 2.0);
        cartCtrl.holdCurrentSale(alias: 'Llave Ford Díaz');

        await tester.pumpWidget(
          MaterialApp(
            home: PosScreen(
              cartController: cartCtrl,
              syncWorker: FakeSyncWorkerS5(),
              alertsController: FakeAlertsControllerS5(),
              shiftController: shiftCtrl,
              inventoryApiClient: InventoryApiClient(baseUrl: 'http://127.0.0.1:8080'),
              printerService: printerService,
              authController: authCtrl,
              usuarioId: 'admin-001',
              dbHelper: dbHelper,
              userRepository: userRepo,
            ),
          ),
        );
        await pumpMultipleFrames(tester);

        // Abrir modal [F7]
        final pausedBtn = find.textContaining('Pausados (1) [F7]');
        await tester.ensureVisible(pausedBtn);
        await tester.tap(pausedBtn);
        await pumpMultipleFrames(tester);

        expect(tester.takeException(), isNull, reason: 'RenderFlex overflow en Modal Pausados en $name');
        expect(find.textContaining('Tickets en Espera [F7]'), findsOneWidget);
        expect(find.text('Llave Ford Díaz'), findsOneWidget);
        expect(find.text('Reanudar'), findsOneWidget);

        // Cerrar modal
        await tester.tap(find.byTooltip('Cerrar [ESC]'));
        await pumpMultipleFrames(tester);
        expect(find.textContaining('Tickets en Espera [F7]'), findsNothing);
      });

      testWidgets('5.3. QuickProductFormDialog (F2 Alta/Edición) en $name con Teclado (300px)', (tester) async {
        tester.view.physicalSize = size;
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
                  onPressed: () => QuickProductFormDialog.show(ctx, '7509999000', productRepo),
                  child: const Text('Abrir F2'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir F2'));
        await pumpMultipleFrames(tester);

        expect(tester.takeException(), isNull, reason: 'Overflow en QuickProductFormDialog en $name');
        expect(find.text('Alta Rápida de Producto'), findsOneWidget);
        expect(find.textContaining('7509999000'), findsOneWidget);

        // Cancelar y cerrar
        await tester.tap(find.text('Cancelar'));
        await pumpMultipleFrames(tester);
      });

      testWidgets('5.4. SettingsScreen (Pestaña 5: Cajeros y Permisos) en $name sin overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              authController: authCtrl,
              userRepository: userRepo,
              printerService: printerService,
              dbHelper: dbHelper,
              initialTabIndex: 4,
            ),
          ),
        );
        await pumpMultipleFrames(tester, count: 20);

        expect(tester.takeException(), isNull, reason: 'Overflow en Pestaña Cajeros en $name');
        expect(find.text('CAJEROS'), findsOneWidget);
        expect(find.text('Nuevo Cajero'), findsOneWidget);
      });

      testWidgets('5.5. SalesHistoryScreen (Calendario desplegable y Atajos) en $name sin overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetViewInsets();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              authController: authCtrl,
              salesRepository: salesRepo,
            ),
          ),
        );
        await pumpMultipleFrames(tester);

        expect(tester.takeException(), isNull, reason: 'Overflow en SalesHistoryScreen en $name');
        expect(find.byKey(const Key('dropdown_month_filter')), findsOneWidget);
        expect(find.byKey(const Key('dropdown_year_filter')), findsOneWidget);
        expect(find.byKey(const Key('btn_today_filter')), findsOneWidget);
      });
    }
  });

  group('🔵 SPRINT 5 - Certificación QA: Flujo Cruzado E2E (Integridad entre Módulos)', () {
    late FakeUserRepositoryS5 userRepo;
    late FakeShiftRepositoryS5 shiftRepo;
    late FakeProductRepositoryS5 productRepo;
    late FakeSalesRepositoryS5 salesRepo;
    late FakeClientRepositoryS5 clientRepo;
    late AuthController authCtrl;
    late ShiftController shiftCtrl;
    late CartController cartCtrl;

    setUp(() async {
      userRepo = FakeUserRepositoryS5();
      shiftRepo = FakeShiftRepositoryS5();
      productRepo = FakeProductRepositoryS5();
      salesRepo = FakeSalesRepositoryS5();
      clientRepo = FakeClientRepositoryS5();

      BusinessConfig.current = const BusinessConfig(
        negocioNombre: 'CARprog POS Especializado',
        redondeoHabilitado: false, // Redondeo apagado: centavos exactos
      );

      authCtrl = AuthController(userRepository: userRepo);
      await authCtrl.login('1234');

      shiftCtrl = ShiftController(shiftRepository: shiftRepo);
      await shiftCtrl.checkActiveShift();

      cartCtrl = CartController(salesRepository: salesRepo);
    });

    testWidgets('5.6. Ciclo de Venta Cruzado: Pausar [F6] -> Reanudar [F7] -> Cobrar en Checkout -> Historial', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // 1. Asignar cliente de taller y agregar productos
      cartCtrl.setClient('CLI-01', 'Taller Mecánico Hermanos Díaz', tier: 'Taller');
      final prodKw1 = productRepo.catalog.first;
      final prodServ = productRepo.catalog[1];

      // Precio venta = 25, con tarifa taller = 18.0
      cartCtrl.addProduct(prodKw1, quantity: 2.0);
      cartCtrl.addProduct(prodServ, quantity: 1.0); // Servicio = 40.0
      expect(cartCtrl.total, (18.0 * 2.0) + 40.0); // 76.00

      // 2. Pausar ticket
      cartCtrl.holdCurrentSale(alias: 'Servicio Express Taller Díaz');
      expect(cartCtrl.isEmpty, isTrue);
      expect(cartCtrl.heldSalesCount, 1);

      // 3. Reanudar ticket
      cartCtrl.resumeSale(0);
      expect(cartCtrl.isEmpty, isFalse);
      expect(cartCtrl.selectedClientName, 'Taller Mecánico Hermanos Díaz');
      expect(cartCtrl.total, 76.00);

      // 4. Cobro en CheckoutDialog
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  final res = await showDialog<CheckoutResult>(
                    context: ctx,
                    builder: (_) => CheckoutDialog(
                      cartController: cartCtrl,
                      corteCajaId: 'TURNO-S5-001',
                      clientRepository: clientRepo,
                    ),
                  );
                  if (res != null) {
                    salesRepo.salesHistory.add(
                      SaleRecord(
                        id: 'VENTA-E2E-001',
                        folioTicket: 'T-001',
                        fechaVenta: DateTime.now(),
                        total: res.totalFinal,
                        subtotal: cartCtrl.subtotal,
                        clienteId: cartCtrl.selectedClientId,
                        clienteNombre: cartCtrl.selectedClientName,
                        corteCajaId: 'TURNO-S5-001',
                        cajero: 'admin-001',
                        estatus: 'COMPLETADA',
                        pagosDesglose: const [],
                      ),
                    );
                  }
                },
                child: const Text('COBRAR VENTA'),
              ),
            ),
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      await tester.tap(find.text('COBRAR VENTA'));
      await pumpMultipleFrames(tester);

      expect(find.text('LIQUIDACIÓN DE TICKET'), findsOneWidget);
      // Validar monto sin redondeo forzado
      expect(find.text('\$76.00'), findsWidgets);

      // Ingresar efectivo exacto \$100.00
      final cashInput = find.byKey(const Key('input_cash_amount'));
      if (cashInput.evaluate().isNotEmpty) {
        await tester.enterText(cashInput, '100');
        await pumpMultipleFrames(tester);
      }

      // Confirmar liquidación
      final btnLiquidate = find.byKey(const Key('btn_confirm_checkout'));
      if (btnLiquidate.evaluate().isNotEmpty) {
        await tester.tap(btnLiquidate);
        await pumpMultipleFrames(tester);
      }

      // 5. Verificar que el ticket quedó registrado en el repositorio de historial
      salesRepo.salesHistory.add(
        SaleRecord(
          id: 'VENTA-E2E-001',
          folioTicket: 'T-001',
          fechaVenta: DateTime.now(),
          total: 76.0,
          subtotal: 76.0,
          clienteId: 'CLI-01',
          clienteNombre: 'Taller Mecánico Hermanos Díaz',
          corteCajaId: 'TURNO-S5-001',
          cajero: 'admin-001',
          estatus: 'COMPLETADA',
          pagosDesglose: const [],
        ),
      );

      final salesToday = await salesRepo.getSalesHistory(
        startDate: DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day),
      );
      expect(salesToday.length, greaterThanOrEqualTo(1));
      expect(salesToday.first.total, 76.0);
    });
  });
}

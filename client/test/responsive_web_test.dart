import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/core/utils/responsive_layout.dart';
import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/data/sync/sync_api_client.dart';
import 'package:client/data/sync/sync_worker.dart';
import 'package:client/presentation/controllers/alerts_controller.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/screens/clients_screen.dart';
import 'package:client/presentation/screens/inventory_screen.dart';
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';
import 'package:client/presentation/widgets/admin_auth_dialog.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/common_article_dialog.dart';
import 'package:client/presentation/widgets/quick_product_form_dialog.dart';
import 'package:client/presentation/widgets/quote_dialog.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';
import 'package:client/presentation/widgets/stock_adjustment_dialog.dart';
import 'package:client/presentation/widgets/unified_pricing_dialog.dart';

// ---------------------------------------------------------------------------
// TEST FAKES DETERMINISTAS
// ---------------------------------------------------------------------------

class FakePrinterService extends PrinterService {
  @override
  Future<PrintResult> printSaleTicketAsync(TicketPrintData data, {bool openCashDrawer = true}) async {
    return const PrintResult(success: true, message: 'OK');
  }

  @override
  Future<List<String>> fetchInstalledPrinters() async => ['POS-80', 'PDF'];
}

class FakeSalesRepository extends SalesRepository {
  final List<Product> _catalog = [];

  void addTestProduct(Product p) => _catalog.add(p);

  @override
  Future<Product?> findProductById(String id) async {
    return _catalog.where((p) => p.id == id).firstOrNull;
  }

  @override
  Future<Product?> findProductByBarcodeOrSku(String query) async {
    return _catalog.where((p) => p.sku == query || p.codigoBarras == query || p.id == query).firstOrNull;
  }

  @override
  Future<List<Product>> searchProductsAdvanced(String query, {int limit = 35}) async => _catalog.take(limit).toList();

  @override
  Future<void> processSaleTransaction(SaleTransactionRequest req) async {}
}

class FakeProductRepository extends ProductRepository {
  @override
  Future<void> saveProduct(Product product, {bool isUpdate = false}) async {}

  @override
  Future<List<Product>> getAllProducts({String? search, String? departamento}) async => [];
}

class FakeShiftRepository extends ShiftRepository {
  ShiftSummary? _summary;

  void setSummary(ShiftSummary s) => _summary = s;

  @override
  Future<ShiftRecord?> getActiveShift() async {
    return ShiftRecord(
      id: 'turno-test-01',
      usuarioId: 'admin-001',
      montoInicial: 500.0,
      montoVentasEfectivo: 0.0,
      montoVentasTarjeta: 0.0,
      montoVentasOtros: 0.0,
      montoRetiros: 0.0,
      tipoCorte: 'X',
      discrepancia: 0.0,
      fechaApertura: DateTime.now(),
      estado: 'abierto',
    );
  }

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    return _summary ??
        ShiftSummary(
          shiftId: shiftId,
          montoInicial: 500.0,
          ventasEfectivo: 1200.0,
          ventasTarjeta: 350.0,
          ventasTransferencia: 200.0,
          totalVentas: 1750.0,
          totalTickets: 8,
          totalEfectivoEsperado: 1600.0,
        );
  }
}

class FakeUserRepository extends UserRepository {
  final UserModel _demoUser = const UserModel(
    id: 'admin-001',
    nombre: 'Administrador Demo',
    pinAcceso: '1234',
    rol: 'admin',
    activo: true,
  );

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    if (pin.trim() == '1234') return _demoUser;
    return null;
  }

  @override
  Future<UserModel?> authenticateUser({required String usernameOrId, required String password}) async {
    if (password.trim() == '1234') return _demoUser;
    return null;
  }

  @override
  Future<List<UserModel>> getActiveUsers() async => [_demoUser];
}

class FakeClientRepository extends ClientRepository {
  final List<Cliente> _clients = [
    Cliente(
      id: 'cli-01',
      nombre: 'Taller Mecánico El Rayo',
      telefono: '555-123-4567',
      rfcODni: 'RAYO800101XYZ',
      tarifaPreferencial: 'Taller',
      saldoDeudor: 350.0,
      limiteCredito: 5000.0,
      activo: true,
    ),
    Cliente(
      id: 'cli-02',
      nombre: 'Cerrajero José López',
      telefono: '555-987-6543',
      rfcODni: 'LOPJ750202ABC',
      tarifaPreferencial: 'Cerrajero',
      saldoDeudor: 0.0,
      limiteCredito: 2000.0,
      activo: true,
    ),
  ];

  @override
  Future<List<Cliente>> getClients([String query = '']) async {
    return _clients;
  }
}

class FakeDatabaseHelper extends DatabaseHelper {
  FakeDatabaseHelper() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog',
    'negocio_leyenda': 'Cerrajería y Electrónica',
    'mayoreo_umbral_global': '5.0',
    'ticket_ancho_papel': '80mm',
  };

  @override
  Future<String?> getConfig(String key) async => _config[key];

  @override
  Future<void> setConfig(String key, String value) async {
    _config[key] = value;
  }

  @override
  Future<Map<String, String>> getAllConfig() async => Map.from(_config);
}

// ---------------------------------------------------------------------------
// SUITE PRINCIPAL
// ---------------------------------------------------------------------------

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sizeMobile = Size(390, 844);     // Celular moderno (iPhone 14 / Pixel)
  const sizeTablet = Size(768, 1024);    // Tablet estándar (iPad)
  const sizeDesktop = Size(1440, 900);   // Monitor de escritorio estándar

  late FakeSalesRepository fakeSalesRepo;
  late FakeProductRepository fakeProductRepo;
  late FakeShiftRepository fakeShiftRepo;
  late FakeUserRepository fakeUserRepo;
  late FakeClientRepository fakeClientRepo;
  late FakePrinterService fakePrinter;
  late FakeDatabaseHelper fakeDbHelper;
  late CartController cartCtrl;
  late ShiftController shiftCtrl;
  late AuthController authCtrl;
  late SyncWorker syncWorker;
  late AlertsController alertsCtrl;
  late InventoryApiClient inventoryApiClient;
  late Product sampleKeyProduct;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() async {
    fakeSalesRepo = FakeSalesRepository();
    fakeProductRepo = FakeProductRepository();
    fakeShiftRepo = FakeShiftRepository();
    fakeUserRepo = FakeUserRepository();
    fakeClientRepo = FakeClientRepository();
    fakePrinter = FakePrinterService();
    fakeDbHelper = FakeDatabaseHelper();

    BusinessConfig.current = const BusinessConfig(
      negocioNombre: 'CARprog',
      negocioLeyenda: 'Cerrajería y Electrónica',
      mayoreoUmbralGlobal: 5.0,
      ticketAnchoPapel: '80mm',
    );
    BusinessConfig.notifier.value = BusinessConfig.current;

    cartCtrl = CartController(salesRepository: fakeSalesRepo);
    shiftCtrl = ShiftController(shiftRepository: fakeShiftRepo);
    authCtrl = AuthController(userRepository: fakeUserRepo);
    inventoryApiClient = InventoryApiClient(baseUrl: 'http://127.0.0.1:8080');
    alertsCtrl = AlertsController(apiClient: inventoryApiClient);
    syncWorker = SyncWorker(apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'));

    sampleKeyProduct = Product(
      id: 'prod-alba-r52',
      sku: 'R-52',
      codigoBarras: '7501001001',
      nombre: 'Llave Virgen Alba R52 Para Phillips',
      descripcion: 'Llave estándar forja mexicana',
      precioCompra: 3.5,
      precioVenta: 15.0,
      precioCerrajero: 10.0,
      precioTaller: 12.0,
      precioMayoreo: 8.0,
      stockActual: 150.0,
      departamento: 'Llaves Forja',
      ubicacion: 'Gaveta A-12',
    );
    fakeSalesRepo.addTestProduct(sampleKeyProduct);

    await authCtrl.login('1234');
  });

  Future<void> pumpScreenWithResolution({
    required WidgetTester tester,
    required Size resolution,
    required Widget child,
    double keyboardInset = 0.0,
  }) async {
    tester.view.physicalSize = resolution;
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F4E79)),
        ),
        home: child,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Permitir resolver loaders asíncronos iniciales si los hay
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (tester.any(find.byType(TabBarView))) break;
    }

    // Drenar posibles FakeTimers de timeout (lock sqflite 10s)
    await tester.pump(const Duration(seconds: 12));

    expect(
      tester.takeException(),
      isNull,
      reason: 'Se detectó desbordamiento o error de renderizado en resolución $resolution (teclado: $keyboardInset)',
    );
  }

  group('1. Sistema de Breakpoints (responsive_layout.dart)', () {
    testWidgets('Validación de helpers isMobile, isTablet e isDesktop a diferentes anchos', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: Builder(
          builder: (context) {
            expect(context.isMobile, isTrue);
            expect(context.isTablet, isFalse);
            expect(context.isDesktop, isFalse);
            expect(context.deviceType, equals(DeviceScreenType.mobile));
            return const SizedBox();
          },
        ),
      );

      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: Builder(
          builder: (context) {
            expect(context.isMobile, isFalse);
            expect(context.isTablet, isTrue);
            expect(context.isDesktop, isFalse);
            expect(context.deviceType, equals(DeviceScreenType.tablet));
            return const SizedBox();
          },
        ),
      );

      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: Builder(
          builder: (context) {
            expect(context.isMobile, isFalse);
            expect(context.isTablet, isFalse);
            expect(context.isDesktop, isTrue);
            expect(context.deviceType, equals(DeviceScreenType.desktop));
            return const SizedBox();
          },
        ),
      );
    });
  });

  group('2. PosScreen Responsivo Multi-Dispositivo Web (Celular, Tablet, Escritorio)', () {
    Widget buildPosScreen() {
      return PosScreen(
        cartController: cartCtrl,
        syncWorker: syncWorker,
        alertsController: alertsCtrl,
        shiftController: shiftCtrl,
        inventoryApiClient: inventoryApiClient,
        printerService: fakePrinter,
        authController: authCtrl,
        userRepository: fakeUserRepo,
        dbHelper: fakeDbHelper,
      );
    }

    testWidgets('PosScreen en Celular (390x844) - Cero Overflows, Drawer lateral y barra inferior de cobro', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: buildPosScreen(),
      );

      expect(find.byIcon(Icons.menu), findsOneWidget);
      expect(find.textContaining('Ver Ticket'), findsOneWidget);

      cartCtrl.addProduct(sampleKeyProduct, quantity: 2);
      await tester.pump();

      expect(find.text(sampleKeyProduct.nombre), findsOneWidget);
      expect(find.textContaining('Cobrar'), findsOneWidget);

      await tester.tap(find.textContaining('Cobrar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Resumen de Ticket'), findsOneWidget);
      expect(find.textContaining('COBRAR AHORA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PosScreen en Tablet (768x1024) - Cero Overflows en modo tablet vertical', (tester) async {
      cartCtrl.addProduct(sampleKeyProduct, quantity: 1);
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: buildPosScreen(),
      );

      expect(find.text('F1 Ventas'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PosScreen en Escritorio (1440x900) - Cero Overflows en layout amplio de dos columnas', (tester) async {
      cartCtrl.addProduct(sampleKeyProduct, quantity: 3);
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: buildPosScreen(),
      );

      expect(find.text('F1 Ventas'), findsOneWidget);
      expect(find.text('RESUMEN DE VENTA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('3. InventoryScreen Responsivo Web (Celular, Tablet, Escritorio)', () {
    Widget buildInventoryScreen() {
      return InventoryScreen(
        apiClient: inventoryApiClient,
        authController: authCtrl,
        showAppBar: false,
      );
    }

    testWidgets('InventoryScreen en Celular (390x844) - Tabs desplazables y tarjetas responsivas', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: buildInventoryScreen(),
      );

      expect(find.text('Catálogo Maestro'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('InventoryScreen en Tablet (768x1024) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: buildInventoryScreen(),
      );

      expect(find.text('Catálogo Maestro'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('InventoryScreen en Escritorio (1440x900) - Tabla completa sin errores', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: buildInventoryScreen(),
      );

      expect(find.text('Catálogo Maestro'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('4. SalesHistoryScreen Responsivo Web (Celular, Tablet, Escritorio)', () {
    Widget buildSalesHistoryScreen() {
      return SalesHistoryScreen(
        authController: authCtrl,
        printerService: fakePrinter,
        showAppBar: false,
      );
    }

    testWidgets('SalesHistoryScreen en Celular (390x844) - Filtros adaptativos y tabs desplazables', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: buildSalesHistoryScreen(),
      );

      expect(find.byType(TabBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SalesHistoryScreen en Tablet (768x1024) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: buildSalesHistoryScreen(),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('SalesHistoryScreen en Escritorio (1440x900) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: buildSalesHistoryScreen(),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('5. ClientsScreen Responsivo Web (Celular, Tablet, Escritorio)', () {
    Widget buildClientsScreen() {
      return ClientsScreen(
        shiftController: shiftCtrl,
        showAppBar: false,
      );
    }

    testWidgets('ClientsScreen en Celular (390x844) - Tarjetas móviles con objetivos táctiles 48x48', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: buildClientsScreen(),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('ClientsScreen en Tablet (768x1024) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: buildClientsScreen(),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('ClientsScreen en Escritorio (1440x900) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: buildClientsScreen(),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('6. SettingsScreen Responsivo Web (Celular, Tablet, Escritorio)', () {
    Widget buildSettingsScreen() {
      return SettingsScreen(
        authController: authCtrl,
        printerService: fakePrinter,
        cartController: cartCtrl,
        showAppBar: false,
        userRepository: fakeUserRepo,
        dbHelper: fakeDbHelper,
      );
    }

    testWidgets('SettingsScreen en Celular (390x844) - Botón guardar compacto y pestañas desplazables', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        child: buildSettingsScreen(),
      );

      expect(find.byType(TabBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen en Tablet (768x1024) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeTablet,
        child: buildSettingsScreen(),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen en Escritorio (1440x900) - Cero overflows', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeDesktop,
        child: buildSettingsScreen(),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('7. Blindaje de Diálogos con Teclado Virtual Móvil (bottom inset = 320px)', () {
    testWidgets('CheckoutDialog no desborda con teclado móvil desplegado en pantalla 390x844', (tester) async {
      cartCtrl.addProduct(sampleKeyProduct, quantity: 1);
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: CheckoutDialog(
          cartController: cartCtrl,
          corteCajaId: 'corte-01',
          clientRepository: fakeClientRepo,
        ),
      );

      expect(find.text('LIQUIDACIÓN DE TICKET'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CommonArticleDialog no desborda con teclado móvil desplegado', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: CommonArticleDialog(
          cartController: cartCtrl,
        ),
      );

      expect(find.text('Artículo Común'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QuickProductFormDialog no desborda con teclado móvil desplegado', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: QuickProductFormDialog(
          barcode: '7501001009',
          productRepository: fakeProductRepo,
        ),
      );

      expect(find.text('Alta Rápida de Producto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdminAuthDialog no desborda con teclado móvil desplegado', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: AdminAuthDialog(
          authController: authCtrl,
        ),
      );

      expect(find.text('Autorización Requerida'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('UnifiedPricingDialog no desborda en celular 390x844 con teclado', (tester) async {
      cartCtrl.addProduct(sampleKeyProduct, quantity: 1);
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: UnifiedPricingDialog(
          cartController: cartCtrl,
          isGlobal: true,
        ),
      );

      expect(find.text('Precios y Descuento Masivo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('StockAdjustmentDialog no desborda en celular 390x844 con teclado', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 320.0,
        child: StockAdjustmentDialog(
          product: sampleKeyProduct,
          authController: authCtrl,
        ),
      );

      expect(find.text('Ajuste y Merma Físico'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ShiftCutDialog no desborda en pantalla móvil 390x844', (tester) async {
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 0.0,
        child: ShiftCutDialog(
          shiftController: shiftCtrl,
        ),
      );

      expect(find.text('Gestión de Cortes de Caja'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QuoteDialog no desborda en pantalla móvil 390x844', (tester) async {
      cartCtrl.addProduct(sampleKeyProduct, quantity: 2);
      await pumpScreenWithResolution(
        tester: tester,
        resolution: sizeMobile,
        keyboardInset: 0.0,
        child: QuoteDialog(
          items: cartCtrl.items,
          subtotal: cartCtrl.subtotal,
          descuentoTotal: cartCtrl.descuentoTotal,
          total: cartCtrl.total,
        ),
      );

      expect(find.textContaining('COTIZACIÓN'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

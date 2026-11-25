import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/data/sync/sync_api_client.dart';
import 'package:client/data/sync/sync_worker.dart';
import 'package:client/presentation/controllers/alerts_controller.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/screens/pos_screen.dart';

class FakeAlertsControllerUI extends AlertsController {
  @override
  Future<void> loadAlerts({String? tiendaId, bool silent = false}) async {}
}

class FakeSyncWorkerUI extends SyncWorker {
  FakeSyncWorkerUI() : super(apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'));

  @override
  void start({Duration interval = const Duration(seconds: 15)}) {}

  @override
  Future<void> processPendingQueue() async {}

  @override
  void triggerSyncNow() {}
}

class FakePrinterServiceUI extends PrinterService {
  @override
  PrinterConfig get config => const PrinterConfig();
}

class FakeShiftRepositoryUI extends ShiftRepository {
  final ShiftRecord _shift = ShiftRecord(
    id: 'TURNO-TEST-001',
    usuarioId: 'admin',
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

  @override
  Future<ShiftRecord?> getActiveShift() async => _shift;

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    return const ShiftSummary(
      shiftId: 'TURNO-TEST-001',
      montoInicial: 500.0,
      ventasEfectivo: 0.0,
      ventasTarjeta: 0.0,
      ventasTransferencia: 0.0,
      totalVentas: 0.0,
      totalTickets: 0,
      totalEfectivoEsperado: 500.0,
    );
  }

  @override
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async {
    return const ShiftSummary(
      shiftId: 'DIA-CONSOLIDADO',
      montoInicial: 500.0,
      ventasEfectivo: 0.0,
      ventasTarjeta: 0.0,
      ventasTransferencia: 0.0,
      totalVentas: 0.0,
      totalTickets: 0,
      totalEfectivoEsperado: 500.0,
    );
  }
}

class FakeDatabaseHelperUI extends DatabaseHelper {
  FakeDatabaseHelperUI() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog POS',
    'negocio_leyenda': 'Cerrajería y Seguridad',
  };
  @override
  Future<String?> getConfig(String key) async => _config[key];
  @override
  Future<Map<String, String>> getAllConfig() async => Map.unmodifiable(_config);
}

class FakeUserRepositoryUI extends UserRepository {
  final List<UserModel> _users = [
    const UserModel(
      id: 'admin',
      nombre: 'Administrador',
      pinAcceso: '1234',
      rol: 'admin',
      permisos: UserModel.adminPermissions,
      activo: true,
    ),
  ];

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    try {
      return _users.firstWhere((u) => u.pinAcceso == pin && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UserModel?> getUserById(String id) async {
    try {
      return _users.firstWhere((u) => u.id == id && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async => _users;
}

class FakeSalesRepositoryUI extends SalesRepository {}

Future<void> pumpFrames(WidgetTester tester, {int count = 10, Duration duration = const Duration(milliseconds: 50)}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(duration);
  }
}

Product _makeProduct({
  required String id,
  required String sku,
  required String nombre,
  required double precio,
}) {
  return Product(
    id: id,
    sku: sku,
    nombre: nombre,
    descripcion: nombre,
    departamento: 'Cerrajería',
    precioCompra: precio * 0.4,
    precioVenta: precio,
    stockActual: 50,
  );
}

Widget _buildTestApp({
  required CartController cartCtrl,
  required AuthController authCtrl,
  required ShiftController shiftCtrl,
  DatabaseHelper? dbHelper,
  UserRepository? userRepo,
}) {
  return MaterialApp(
    home: PosScreen(
      cartController: cartCtrl,
      syncWorker: FakeSyncWorkerUI(),
      alertsController: FakeAlertsControllerUI(),
      shiftController: shiftCtrl,
      inventoryApiClient: InventoryApiClient(baseUrl: 'http://127.0.0.1:8080'),
      printerService: FakePrinterServiceUI(),
      authController: authCtrl,
      usuarioId: 'admin',
      dbHelper: dbHelper ?? FakeDatabaseHelperUI(),
      userRepository: userRepo ?? FakeUserRepositoryUI(),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('🟡 SPRINT 3 - Certificación QA: Módulo de Tickets Pausados ([F6] y [F7])', () {
    late CartController cartCtrl;
    late AuthController authCtrl;
    late ShiftController shiftCtrl;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      BusinessConfig.current = const BusinessConfig();

      final userRepo = FakeUserRepositoryUI();
      authCtrl = AuthController(userRepository: userRepo);
      await authCtrl.login('1234');

      final shiftRepo = FakeShiftRepositoryUI();
      shiftCtrl = ShiftController(shiftRepository: shiftRepo);
      await shiftCtrl.checkActiveShift();

      cartCtrl = CartController(salesRepository: FakeSalesRepositoryUI());
    });

    tearDown(() async {
      // Drenar timers pendientes de sqflite_common_ffi
    });

    testWidgets('3.1. Pausar ticket con alias personalizado actualiza el badge reactivo [F7]', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      cartCtrl.addProduct(_makeProduct(id: 'P1', sku: 'KW1', nombre: 'Llave Kwikset', precio: 25.0), quantity: 3.0);
      expect(cartCtrl.total, 75.0);

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Estado inicial: 0 tickets pausados
      expect(find.text('Pausados (0) [F7]'), findsOneWidget);

      // Clic en Pausar [F6]
      await tester.tap(find.text('Pausar [F6]'));
      await pumpFrames(tester);

      // Modal de pausar con TextField de alias
      expect(find.text('Pausar Ticket [F6]'), findsOneWidget);
      final aliasInput = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(aliasInput, findsOneWidget);
      await tester.enterText(aliasInput, 'Cliente Don Juan - Llave Casa');
      await pumpFrames(tester);

      // Confirmar pausar
      await tester.tap(find.text('Pausar Ticket [Enter]'));
      await pumpFrames(tester);

      // Carrito debe quedar limpio
      expect(cartCtrl.isEmpty, isTrue);
      expect(cartCtrl.heldSalesCount, 1);

      // Badge superior actualizado
      expect(find.text('Pausados (1) [F7]'), findsOneWidget);
    });

    testWidgets('3.2. Modal [F7] renderiza sin congelamiento, mostrando alias, montos y cliente', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Configurar ticket pausado con cliente específico
      cartCtrl.setClient('CLI-007', 'Taller El Rayo', tier: 'Taller');
      cartCtrl.addProduct(_makeProduct(id: 'P2', sku: 'CHEV-01', nombre: 'Control Chevrolet 3B', precio: 450.0), quantity: 1.0);
      cartCtrl.holdCurrentSale(alias: 'Taller El Rayo - Aveo 2018');

      expect(cartCtrl.heldSalesCount, 1);

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Abrir modal de pausados
      await tester.tap(find.text('Pausados (1) [F7]'));
      await pumpFrames(tester);

      // Verificar que el diálogo se renderiza correctamente
      expect(find.text('Tickets en Espera [F7] (1)'), findsOneWidget);
      expect(find.text('Taller El Rayo - Aveo 2018'), findsOneWidget);
      expect(find.text('\$450.00'), findsOneWidget);
      expect(find.textContaining('Taller El Rayo (Taller)'), findsOneWidget);
      expect(find.text('Reanudar'), findsOneWidget);

      // Cerrar modal
      await tester.tap(find.text('Cerrar [ESC]'));
      await pumpFrames(tester);

      expect(find.text('Tickets en Espera [F7] (1)'), findsNothing);
    });

    testWidgets('3.3. Reanudar ticket recupera productos, totales y datos de cliente asignado', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Crear y pausar
      cartCtrl.setClient('CLI-999', 'Cerrajero Mario', tier: 'Cerrajero');
      cartCtrl.addProduct(_makeProduct(id: 'P3', sku: 'M3K', nombre: 'Carcasa Ford', precio: 120.0), quantity: 2.0);
      cartCtrl.holdCurrentSale(alias: 'Mario - Carcasas Ford');

      expect(cartCtrl.isEmpty, isTrue);

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Abrir modal
      await tester.tap(find.text('Pausados (1) [F7]'));
      await pumpFrames(tester);

      // Clic en Reanudar
      await tester.tap(find.text('Reanudar'));
      await pumpFrames(tester);

      // Validar restauración en el carrito
      expect(cartCtrl.items.length, 1);
      expect(cartCtrl.items.first.nombre, 'Carcasa Ford');
      expect(cartCtrl.items.first.cantidad, 2.0);
      expect(cartCtrl.total, 240.0);
      expect(cartCtrl.selectedClientName, 'Cerrajero Mario');
      expect(cartCtrl.selectedClientTier, 'Cerrajero');
      expect(cartCtrl.heldSalesCount, 0);

      // Badge en barra vuelve a (0)
      expect(find.text('Pausados (0) [F7]'), findsOneWidget);
    });

    testWidgets('3.4. Descartar ticket en espera actualiza la lista y el contador reactivamente', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Pausar 2 tickets
      cartCtrl.addProduct(_makeProduct(id: 'P1', sku: 'A1', nombre: 'Producto A', precio: 10.0), quantity: 1.0);
      cartCtrl.holdCurrentSale(alias: 'Ticket A Cancelar');

      cartCtrl.addProduct(_makeProduct(id: 'P2', sku: 'B2', nombre: 'Producto B', precio: 20.0), quantity: 1.0);
      cartCtrl.holdCurrentSale(alias: 'Ticket B Conservar');

      expect(cartCtrl.heldSalesCount, 2);

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Abrir modal
      await tester.tap(find.text('Pausados (2) [F7]'));
      await pumpFrames(tester);

      expect(find.text('Tickets en Espera [F7] (2)'), findsOneWidget);
      expect(find.text('Ticket A Cancelar'), findsOneWidget);
      expect(find.text('Ticket B Conservar'), findsOneWidget);

      // Clic en el botón de eliminar del primer ticket
      final deleteButtons = find.byIcon(Icons.delete_outline);
      expect(deleteButtons, findsNWidgets(2));
      await tester.tap(deleteButtons.first);
      await pumpFrames(tester);

      // Modal de confirmación
      expect(find.text('¿Descartar Ticket?'), findsOneWidget);
      await tester.tap(find.text('Descartar'));
      await pumpFrames(tester);

      // Lista reactiva actualizada sin congelamientos
      expect(cartCtrl.heldSalesCount, 1);
      expect(find.text('Tickets en Espera [F7] (1)'), findsOneWidget);
      expect(find.text('Ticket A Cancelar'), findsNothing);
      expect(find.text('Ticket B Conservar'), findsOneWidget);

      // Cerrar modal
      await tester.tap(find.text('Cerrar [ESC]'));
      await pumpFrames(tester);

      expect(find.text('Pausados (1) [F7]'), findsOneWidget);
    });

    testWidgets('3.5. Reanudación automática aparta el carrito activo actual al cargar otro', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Venta en espera previa
      cartCtrl.addProduct(_makeProduct(id: 'P_OLD', sku: 'OLD', nombre: 'Llave Antigua', precio: 30.0), quantity: 1.0);
      cartCtrl.holdCurrentSale(alias: 'Venta Aparcada #1');

      // Venta actualmente en mostrador
      cartCtrl.addProduct(_makeProduct(id: 'P_NEW', sku: 'NEW', nombre: 'Cilindro Nuevo', precio: 150.0), quantity: 1.0);
      expect(cartCtrl.items.length, 1);

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Abrir modal y reanudar Venta Aparcada #1
      await tester.tap(find.text('Pausados (1) [F7]'));
      await pumpFrames(tester);

      await tester.tap(find.text('Reanudar'));
      await pumpFrames(tester);

      // El carrito activo ahora tiene Llave Antigua
      expect(cartCtrl.items.first.nombre, 'Llave Antigua');
      // Y el cilindro nuevo fue automáticamente aparcado como ticket en espera
      expect(cartCtrl.heldSalesCount, 1);
      expect(cartCtrl.heldSales.first.items.first.nombre, 'Cilindro Nuevo');
    });

    testWidgets('3.6. Barra de herramientas responsive: Pausados [F7] visible en 1280x800', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(cartCtrl: cartCtrl, authCtrl: authCtrl, shiftCtrl: shiftCtrl));
      await pumpFrames(tester);

      // Comprobar que en 1280x800 el botón Pausados [F7] está presente y visible sin RenderFlex overflow
      final heldBtn = find.text('Pausados (0) [F7]');
      expect(heldBtn, findsOneWidget);

      final renderObject = tester.renderObject(heldBtn);
      expect(renderObject.attached, isTrue);
    });
  });
}

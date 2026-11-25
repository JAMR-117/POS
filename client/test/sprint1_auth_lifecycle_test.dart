import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/repositories/user_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/sync/sync_api_client.dart';
import 'package:client/data/sync/sync_worker.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/controllers/alerts_controller.dart';
import 'package:client/presentation/screens/login_screen.dart';
import 'package:client/presentation/screens/pos_screen.dart';

// --- FAKES PARA INTEGRACIÓN CONTROLADA ---

class FakeUserRepository extends UserRepository {
  final List<UserModel> _users = [
    const UserModel(
      id: 'admin-001',
      nombre: 'Administrador Principal',
      pinAcceso: '1234',
      rol: 'admin',
      activo: true,
      permisos: {
        'ventas_cobrar': true,
        'otros_config': true,
        'otros_corte': true,
        'otros_ganancia': true,
      },
    ),
    const UserModel(
      id: 'cajero-001',
      nombre: 'Caja 1',
      pinAcceso: '5678',
      rol: 'cajero',
      activo: true,
      permisos: {
        'ventas_cobrar': true,
        'otros_config': false,
        'otros_corte': true,
        'otros_ganancia': false,
      },
    ),
  ];

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    await Future.delayed(const Duration(milliseconds: 5));
    try {
      return _users.firstWhere((u) => u.pinAcceso == pin && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UserModel?> authenticateUser({
    required String usernameOrId,
    required String password,
  }) async {
    await Future.delayed(const Duration(milliseconds: 5));
    try {
      return _users.firstWhere(
        (u) =>
            u.activo &&
            (u.id.toLowerCase() == usernameOrId.toLowerCase() ||
             u.nombre.toLowerCase() == usernameOrId.toLowerCase()) &&
            u.pinAcceso == password,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getActiveUsers() async {
    await Future.delayed(const Duration(milliseconds: 5));
    return _users.where((u) => u.activo).toList();
  }
}

class FakeShiftRepository extends ShiftRepository {
  final ShiftRecord _shift = ShiftRecord(
    id: 'TURNO-TEST-001',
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

class FakeSalesRepository extends SalesRepository {}

class FakeAlertsController extends AlertsController {
  @override
  Future<void> loadAlerts({String? tiendaId, bool silent = false}) async {}
}

class FakeSyncWorker extends SyncWorker {
  FakeSyncWorker() : super(apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'));

  @override
  void start({Duration interval = const Duration(seconds: 15)}) {}

  @override
  Future<void> processPendingQueue() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({
      'negocio_nombre': 'CARprog POS',
      'negocio_leyenda': 'Cerrajería y Electrónica',
    });
  });

  late FakeUserRepository fakeUserRepo;
  late FakeShiftRepository fakeShiftRepo;
  late FakeSalesRepository fakeSalesRepo;
  late AuthController authController;
  late ShiftController shiftController;
  late CartController cartController;
  late AlertsController alertsController;
  late PrinterService printerService;
  late SyncWorker syncWorker;
  late InventoryApiClient inventoryApiClient;

  setUp(() {
    fakeUserRepo = FakeUserRepository();
    fakeShiftRepo = FakeShiftRepository();
    fakeSalesRepo = FakeSalesRepository();

    authController = AuthController(userRepository: fakeUserRepo);
    shiftController = ShiftController(shiftRepository: fakeShiftRepo);
    cartController = CartController(salesRepository: fakeSalesRepo);
    inventoryApiClient = InventoryApiClient(baseUrl: 'http://127.0.0.1:8080');
    alertsController = FakeAlertsController();
    printerService = PrinterService();
    syncWorker = FakeSyncWorker();
  });

  Future<void> pumpFrames(WidgetTester tester, {int count = 12, Duration duration = const Duration(milliseconds: 50)}) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(duration);
    }
  }

  Widget buildTestRootApp() {
    return MaterialApp(
      title: 'POS QA Certification',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1F4E79),
      ),
      home: ListenableBuilder(
        listenable: authController,
        builder: (context, _) {
          if (!authController.isAuthenticated) {
            return LoginScreen(
              key: const ValueKey('login_screen'),
              authController: authController,
            );
          }
          return PosScreen(
            key: ValueKey('pos_screen_${authController.currentUser?.id ?? "active"}'),
            cartController: cartController,
            syncWorker: syncWorker,
            alertsController: alertsController,
            shiftController: shiftController,
            inventoryApiClient: inventoryApiClient,
            printerService: printerService,
            authController: authController,
            usuarioId: authController.currentUser?.nombre ?? 'Cajero Principal',
            nombreNegocio: 'CERRAJERÍA Y ELECTRÓNICA AUTOMOTRIZ',
          );
        },
      ),
    );
  }

  group('Sprint 1: Certificación QA de Sesión y Ciclo de Vida Auth', () {
    testWidgets(
      'Flujo Completo: Login Admin -> PosScreen -> Logout -> Login Cajero (PIN) -> Verificar NO pasmado -> PosScreen Rol Cajero -> Logout -> Reingreso Admin',
      (tester) async {
        // Ajustar resolución de pantalla a Escritorio/POS Full HD
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // 1. Iniciar App en estado desautenticado
        await tester.pumpWidget(buildTestRootApp());
        await pumpFrames(tester);

        // Verificar que LoginScreen está en pantalla con los elementos clave
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.text('CARprog POS'), findsOneWidget);
        expect(find.textContaining('clave de acceso'), findsOneWidget);
        expect(authController.isAuthenticated, isFalse);

        // 2. Ingresar usuario ('admin-001') y PIN de Admin ('1234') y confirmar
        await tester.enterText(find.byKey(const Key('input_username')), 'admin-001');
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester);

        // 3. Verificar que entró a PosScreen como Administrador
        expect(find.byType(LoginScreen), findsNothing);
        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.isAdmin, isTrue);
        expect(authController.currentUser?.nombre, 'Administrador Principal');
        expect(find.text('Administrador Principal'), findsOneWidget);

        // 4. Cerrar Sesión desde PosScreen (pulsando botón del candado)
        final logoutBtn = find.byTooltip('Bloquear Terminal / Salir');
        expect(logoutBtn, findsOneWidget);
        await tester.tap(logoutBtn);
        await pumpFrames(tester);

        // 5. Verificar que regresó inmediatamente a LoginScreen y PosScreen fue desmontada
        expect(find.byType(PosScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(authController.isAuthenticated, isFalse);
        expect(authController.currentUser, isNull);

        // 6. Ingresar usuario Cajero ('Caja 1') e ingresar contraseña ('5678')
        await tester.enterText(find.byKey(const Key('input_username')), 'Caja 1');
        await tester.enterText(find.byKey(const Key('input_password')), '5678');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester);

        // 7. CERTIFICACIÓN CLAVE: Verificar que NO se quedó pasmado en el login
        // La pantalla de LoginScreen desaparece y da paso a PosScreen sin bloqueos
        expect(find.byType(LoginScreen), findsNothing, reason: 'LoginScreen no debe quedarse pasmada en pantalla');
        expect(find.byType(PosScreen), findsOneWidget, reason: 'Debe haber transicionado a PosScreen');
        expect(authController.isAuthenticated, isTrue);
        expect(authController.isAdmin, isFalse, reason: 'El usuario autenticado debe ser un cajero, no admin');
        expect(authController.currentUser?.nombre, 'Caja 1');
        expect(find.text('Caja 1'), findsOneWidget);

        // 8. Cerrar Sesión nuevamente como Cajero
        final logoutBtn2 = find.byTooltip('Bloquear Terminal / Salir');
        expect(logoutBtn2, findsOneWidget);
        await tester.tap(logoutBtn2);
        await pumpFrames(tester);

        // Verificar que volvió a LoginScreen
        expect(find.byType(PosScreen), findsNothing);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(authController.isAuthenticated, isFalse);

        // 9. Reingresar como Administrador para certificar ciclo infinito sin fugas de memoria
        await tester.enterText(find.byKey(const Key('input_username')), 'Administrador Principal');
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.isAdmin, isTrue);
        expect(find.text('Administrador Principal'), findsOneWidget);
      },
    );

    testWidgets(
      'Ciclo Rápido con Selección de Usuario y Contraseña (Admin -> Logout -> Caja 1 -> Logout)',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(buildTestRootApp());
        await pumpFrames(tester);

        // Iniciar sesión indicando 'Administrador Principal' e ingresando clave
        await tester.enterText(find.byKey(const Key('input_username')), 'Administrador Principal');
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAdmin, isTrue);

        // Logout
        await tester.tap(find.byTooltip('Bloquear Terminal / Salir'));
        await pumpFrames(tester);

        // Iniciar sesión indicando 'Caja 1' e ingresando clave
        await tester.enterText(find.byKey(const Key('input_username')), 'Caja 1');
        await tester.enterText(find.byKey(const Key('input_password')), '5678');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAdmin, isFalse);
        expect(authController.currentUser?.nombre, 'Caja 1');
      },
    );

    test('UserModel parsea correctamente permisos RBAC y activo en tipos heterogéneos', () {
      final jsonMap = {
        'id': 'caja-test',
        'nombre': 'Cajero Turno Noche',
        'pin_acceso': '9999',
        'rol': 'cajero',
        'activo': 1,
        'permisos': '{"ventas_cobrar":true,"ventas_salidas":false,"otros_config":false}',
      };

      final user = UserModel.fromMap(jsonMap);
      expect(user.id, 'caja-test');
      expect(user.isAdmin, isFalse);
      expect(user.hasPermission('ventas_cobrar'), isTrue);
      expect(user.hasPermission('ventas_salidas'), isFalse);
      expect(user.hasPermission('otros_config'), isFalse);
      expect(user.activo, isTrue);
    });
  });
}

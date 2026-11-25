import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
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
import 'package:client/presentation/screens/login_screen.dart';
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';

// --- FAKES CONTROLADOS PARA PRUEBAS QA ---

class FakeDatabaseHelperUI extends DatabaseHelper {
  FakeDatabaseHelperUI() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog POS',
    'negocio_leyenda': 'Cerrajería y Seguridad',
    'mayoreo_umbral_global': '5.0',
    'ticket_ancho_papel': '80mm',
  };
  final Map<String, String> _metadata = {};

  @override
  Future<String?> getConfig(String key) async => _config[key];

  @override
  Future<void> setConfig(String key, String value) async {
    _config[key] = value;
  }

  @override
  Future<Map<String, String>> getAllConfig() async => Map.from(_config);

  @override
  Future<String?> getMetadata(String key) async => _metadata[key];

  @override
  Future<void> setMetadata(String key, String value) async {
    _metadata[key] = value;
  }

  @override
  Future<List<InventoryMovementRecord>> getInventoryMovements({int limit = 50}) async => [];
}

class FakeUserRepository extends UserRepository {
  final List<UserModel> _users;

  FakeUserRepository({List<UserModel>? initialUsers})
      : _users = initialUsers ??
            [
              const UserModel(
                id: 'admin-001',
                nombre: 'Administrador Principal',
                pinAcceso: '1234',
                rol: 'admin',
                activo: true,
                permisos: UserModel.adminPermissions,
              ),
              const UserModel(
                id: 'caja1',
                nombre: 'Caja 1',
                pinAcceso: '5678',
                rol: 'cajero',
                activo: true,
                permisos: {
                  'ventas_cobrar': true,
                  'otros_config': false,
                  'otros_corte': true,
                },
              ),
              const UserModel(
                id: 'caja2',
                nombre: 'Caja 2',
                pinAcceso: '9999',
                rol: 'cajero',
                activo: true,
                permisos: {
                  'ventas_cobrar': true,
                  'otros_config': false,
                },
              ),
            ];

  @override
  Future<UserModel?> authenticateUser({
    required String usernameOrId,
    required String password,
  }) async {
    final cleanUser = usernameOrId.trim().toLowerCase();
    final cleanPass = password.trim();
    try {
      return _users.firstWhere(
        (u) =>
            u.activo &&
            (u.id.toLowerCase() == cleanUser || u.nombre.toLowerCase() == cleanUser) &&
            u.pinAcceso == cleanPass,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    final cleanPass = pin.trim();
    try {
      return _users.firstWhere((u) => u.activo && u.pinAcceso == cleanPass);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getActiveUsers() async {
    return _users.where((u) => u.activo).toList();
  }

  @override
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async {
    final clean = query.trim().toLowerCase();
    var list = _users.toList();
    if (requester != null && !requester.isAdmin) {
      list = list.where((u) => u.id == requester.id).toList();
    }
    if (clean.isNotEmpty) {
      list = list.where((u) => u.nombre.toLowerCase().contains(clean) || u.id.toLowerCase().contains(clean)).toList();
    }
    return list;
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
      'negocio_leyenda': 'Cerrajería y Electrónica Automotriz',
    });
  });

  late FakeDatabaseHelperUI fakeDb;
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
    SharedPreferences.setMockInitialValues({});
    fakeDb = FakeDatabaseHelperUI();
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

  Widget buildRootApp() {
    return MaterialApp(
      title: 'POS QA Certification',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF1F4E79)),
      home: ListenableBuilder(
        listenable: authController,
        builder: (context, _) {
          if (!authController.isAuthenticated) {
            return LoginScreen(
              key: const ValueKey('login_screen'),
              authController: authController,
              userRepository: fakeUserRepo,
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
            userRepository: fakeUserRepo,
            dbHelper: fakeDb,
            usuarioId: authController.currentUser?.nombre ?? 'Cajero Principal',
            nombreNegocio: 'CERRAJERÍA Y ELECTRÓNICA AUTOMOTRIZ',
          );
        },
      ),
    );
  }

  group('QA Certificación: Login por Usuario + Contraseña y Privacidad', () {
    test(
      'Punto 1.1: Validación estricta de identidad - Rechazo al usar la contraseña de usuario2 con usuario1',
      () async {
        // usuario1 es 'caja1' (clave real: '5678')
        // usuario2 es 'admin-001' (clave real: '1234')
        // Si ingresamos usuario 'caja1' y clave de admin '1234':
        final loginRechazado = await authController.login('1234', usernameOrId: 'caja1');
        expect(loginRechazado, isFalse, reason: 'Debe rechazar la clave de admin cuando se especificó caja1');
        expect(authController.isAuthenticated, isFalse);
        expect(authController.currentUser, isNull);
        expect(authController.errorMessage, contains('Credenciales incorrectas'));

        // Intento inverso: usuario 'Administrador Principal' con clave de caja1 '5678':
        final loginRechazado2 = await authController.login('5678', usernameOrId: 'Administrador Principal');
        expect(loginRechazado2, isFalse, reason: 'Debe rechazar la clave de caja1 para el usuario Administrador');
        expect(authController.isAuthenticated, isFalse);
        expect(authController.currentUser, isNull);

        // Intento correcto: usuario 'caja1' con clave legítima '5678':
        final loginExitoso = await authController.login('5678', usernameOrId: 'caja1');
        expect(loginExitoso, isTrue, reason: 'Debe iniciar sesión únicamente con credenciales coincidentes');
        expect(authController.isAuthenticated, isTrue);
        expect(authController.currentUser?.id, 'caja1');
        expect(authController.currentUser?.nombre, 'Caja 1');
      },
    );

    testWidgets(
      'Punto 1.2: Login UI con Autocompletado y validación estricta de credenciales en pantalla',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildRootApp());
        await pumpFrames(tester);

        // Verificar que LoginScreen se presenta sin numpad fijo ni lista de chips saturada
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byKey(const Key('input_username')), findsOneWidget);
        expect(find.byKey(const Key('input_password')), findsOneWidget);
        expect(find.byKey(const Key('btn_submit_login')), findsOneWidget);

        // 1. Probar autocompletado: escribir "Caja" en el campo de usuario
        await tester.enterText(find.byKey(const Key('input_username')), 'Caja');
        await pumpFrames(tester);

        // Debe sugerir "Caja 1" y "Caja 2"
        expect(find.text('Caja 1'), findsOneWidget);
        expect(find.text('Caja 2'), findsOneWidget);

        // Seleccionar "Caja 1" del autocompletado
        await tester.tap(find.text('Caja 1'));
        await pumpFrames(tester);

        // 2. Ingresar contraseña incorrecta (clave de admin '1234')
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await pumpFrames(tester);

        // Presionar botón Iniciar Sesión
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester, count: 12);

        // Debe permanecer en LoginScreen y mostrar SnackBar de error
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byType(PosScreen), findsNothing);
        expect(authController.isAuthenticated, isFalse);

        // 3. Ingresar contraseña legítima de Caja 1 ('5678') y presionar Enter
        await tester.enterText(find.byKey(const Key('input_password')), '5678');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpFrames(tester, count: 15);

        // Debe transicionar a PosScreen con éxito
        expect(find.byType(LoginScreen), findsNothing);
        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.currentUser?.id, 'caja1');
      },
    );

    testWidgets(
      'Punto 1.3: Alternar visibilidad de contraseña en LoginScreen (Mostrar/Ocultar)',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildRootApp());
        await pumpFrames(tester);

        final passFieldFinder = find.byKey(const Key('input_password'));
        final toggleBtnFinder = find.byKey(const Key('btn_toggle_password_visibility'));

        expect(passFieldFinder, findsOneWidget);
        expect(toggleBtnFinder, findsOneWidget);

        // Por defecto: obscureText = true
        TextField passField = tester.widget<TextField>(passFieldFinder);
        expect(passField.obscureText, isTrue);

        // Alternar para ver contraseña
        await tester.tap(toggleBtnFinder);
        await pumpFrames(tester);

        passField = tester.widget<TextField>(passFieldFinder);
        expect(passField.obscureText, isFalse);

        // Alternar para volver a ocultar
        await tester.tap(toggleBtnFinder);
        await pumpFrames(tester);

        passField = tester.widget<TextField>(passFieldFinder);
        expect(passField.obscureText, isTrue);
      },
    );

    testWidgets(
      'Punto 2: Privacidad de contraseñas al ver o modificar cajeros en SettingsScreen (Admin)',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        // Autenticar como Administrador
        await authController.login('1234', usernameOrId: 'admin-001');
        expect(authController.isAdmin, isTrue);

        await tester.pumpWidget(
          MaterialApp(
            home: SettingsScreen(
              authController: authController,
              userRepository: fakeUserRepo,
              dbHelper: fakeDb,
              showAppBar: true,
            ),
          ),
        );
        await pumpFrames(tester, count: 12);

        // Navegar a Pestaña 5: Cajeros y Permisos
        await tester.tap(find.text('5. Cajeros y Permisos'));
        await pumpFrames(tester, count: 12);

        // Seleccionar a "Caja 1" en la lista de cajeros
        final caja1Tile = find.widgetWithText(ListTile, 'Caja 1');
        expect(caja1Tile, findsOneWidget);
        await tester.tap(caja1Tile);
        await pumpFrames(tester, count: 12);

        final cashierPassFinder = find.byKey(const Key('input_cashier_password'));
        final cashierToggleFinder = find.byKey(const Key('btn_toggle_cashier_password'));

        expect(cashierPassFinder, findsOneWidget);
        expect(cashierToggleFinder, findsOneWidget);

        // REQUISITO ESTRICTO: La contraseña debe estar oculta por defecto (obscureText = true)
        TextField cashierPassField = tester.widget<TextField>(cashierPassFinder);
        expect(cashierPassField.obscureText, isTrue, reason: 'La contraseña del cajero debe estar oculta por defecto');

        // Alternar visibilidad con el botón de ojo
        await tester.tap(cashierToggleFinder);
        await pumpFrames(tester);

        cashierPassField = tester.widget<TextField>(cashierPassFinder);
        expect(cashierPassField.obscureText, isFalse, reason: 'Debe revelarse al pulsar el botón');

        // Alternar nuevamente
        await tester.tap(cashierToggleFinder);
        await pumpFrames(tester);

        cashierPassField = tester.widget<TextField>(cashierPassFinder);
        expect(cashierPassField.obscureText, isTrue, reason: 'Debe volverse a ocultar');
      },
    );

    testWidgets(
      'Punto 3: Cambio de sesión repetido sin bloqueos ni carga infinita (Admin -> Logout -> Caja 1 -> Logout)',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(buildRootApp());
        await pumpFrames(tester);

        // 1. Ingresar como Administrador
        await tester.enterText(find.byKey(const Key('input_username')), 'Administrador Principal');
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester, count: 15);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.isAdmin, isTrue);

        // 2. Cerrar sesión / Bloquear
        final lockBtn = find.byTooltip('Bloquear Terminal / Salir');
        expect(lockBtn, findsOneWidget);
        await tester.tap(lockBtn);
        await pumpFrames(tester, count: 12);

        // Verificar regreso limpio a LoginScreen
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(find.byType(PosScreen), findsNothing);
        expect(authController.isAuthenticated, isFalse);

        // 3. Ingresar como Caja 1
        await tester.enterText(find.byKey(const Key('input_username')), 'Caja 1');
        await tester.enterText(find.byKey(const Key('input_password')), '5678');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester, count: 15);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.currentUser?.nombre, 'Caja 1');

        // 4. Cerrar sesión nuevamente
        await tester.tap(find.byTooltip('Bloquear Terminal / Salir'));
        await pumpFrames(tester, count: 12);

        expect(find.byType(LoginScreen), findsOneWidget);
        expect(authController.isAuthenticated, isFalse);

        // 5. Reingresar como Administrador
        await tester.enterText(find.byKey(const Key('input_username')), 'admin-001');
        await tester.enterText(find.byKey(const Key('input_password')), '1234');
        await tester.tap(find.byKey(const Key('btn_submit_login')));
        await pumpFrames(tester, count: 15);

        expect(find.byType(PosScreen), findsOneWidget);
        expect(authController.isAuthenticated, isTrue);
        expect(authController.isAdmin, isTrue);
      },
    );
  });
}

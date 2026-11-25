import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/database_helper.dart';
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

// =============================================================================
// FAKES DETERMINISTAS
// =============================================================================

class FakeDatabaseHelperQA extends DatabaseHelper {
  FakeDatabaseHelperQA() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog POS Especializado',
    'negocio_leyenda': 'Cerrajería Automotriz',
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

class FakeUserRepositoryQA extends UserRepository {
  final List<UserModel> users;

  FakeUserRepositoryQA({List<UserModel>? initialUsers})
      : users = initialUsers != null ? List.from(initialUsers) : [],
        super(dbHelper: FakeDatabaseHelperQA());

  @override
  Future<UserModel?> authenticateUser({
    required String usernameOrId,
    required String password,
  }) async {
    final cleanUser = usernameOrId.trim().toLowerCase();
    final cleanPass = password.trim();
    try {
      return users.firstWhere(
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
    final clean = pin.trim();
    try {
      return users.firstWhere((u) => u.pinAcceso == clean && u.activo);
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
  Future<List<UserModel>> getActiveUsers() async {
    return users.where((u) => u.activo).toList();
  }

  @override
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      return users.where((u) => u.id == requester.id).toList();
    }
    final q = query.trim().toLowerCase();
    return users.where((u) {
      if (q.isEmpty) return true;
      return u.nombre.toLowerCase().contains(q) || u.id.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Future<void> saveUser(UserModel user, {UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      throw const SecurityException('Acceso denegado: solo un Administrador puede crear o modificar usuarios');
    }
    final cleanPin = user.pinAcceso.trim();
    if (cleanPin.length < 4 || cleanPin.length > 16) {
      throw ArgumentError('La clave / contraseña debe tener entre 4 y 16 caracteres.');
    }
    // Con autenticación por Usuario + Contraseña se permite compartir contraseñas
    final idx = users.indexWhere((u) => u.id == user.id);
    if (idx != -1) {
      users[idx] = user;
    } else {
      users.add(user);
    }
  }

  @override
  Future<void> deleteUser(String userId, {UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      throw const SecurityException('Acceso denegado: solo un Administrador puede eliminar o dar de baja a un usuario');
    }
    if (userId == 'admin-001') {
      throw const SecurityException('El Administrador posee permisos globales irrevocables y no puede ser eliminado');
    }
    users.removeWhere((u) => u.id == userId);
  }

  @override
  Future<void> changePassword({
    required String userId,
    required String oldPassword,
    required String newPassword,
    UserModel? requester,
  }) async {
    final cleanOld = oldPassword.trim();
    final cleanNew = newPassword.trim();

    if (cleanNew.length < 4 || cleanNew.length > 16) {
      throw ArgumentError('La nueva contraseña debe tener entre 4 y 16 caracteres.');
    }

    final targetUser = await getUserById(userId);
    if (targetUser == null) {
      throw ArgumentError('El usuario especificado no existe.');
    }

    final isSelf = requester != null && requester.id == userId;
    final isAdminRequester = requester != null && requester.isAdmin;

    if (!isSelf && !isAdminRequester) {
      throw const SecurityException('Acceso denegado: no cuenta con autorización para cambiar la contraseña de otro usuario.');
    }

    if (targetUser.pinAcceso != cleanOld) {
      throw const SecurityException('La contraseña anterior es incorrecta.');
    }

    if (cleanOld == cleanNew) {
      throw ArgumentError('La nueva contraseña no puede ser igual a la anterior.');
    }

    final idx = users.indexWhere((u) => u.id == userId);
    if (idx != -1) {
      users[idx] = targetUser.copyWith(pinAcceso: cleanNew);
    }
  }
}

class FakePrinterServiceQA extends PrinterService {
  PrinterConfig _cfg = const PrinterConfig(
    type: PrinterConnectionType.disabled,
    printerName: 'POS-Thermal',
    paperSize: PaperSize.mm80,
  );

  @override
  PrinterConfig get config => _cfg;

  @override
  Future<void> saveConfig(PrinterConfig newConfig) async {
    _cfg = newConfig;
  }
}

class FakeSalesRepositoryQA extends SalesRepository {
  FakeSalesRepositoryQA() : super(dbHelper: FakeDatabaseHelperQA());
}

class FakeShiftRepositoryQA extends ShiftRepository {
  FakeShiftRepositoryQA() : super(dbHelper: FakeDatabaseHelperQA());

  @override
  Future<ShiftRecord?> getActiveShift() async {
    return ShiftRecord(
      id: 'SHIFT-001',
      usuarioId: 'admin-001',
      montoInicial: 1000.0,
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
}

class FakeSyncWorkerQA extends SyncWorker {
  FakeSyncWorkerQA()
      : super(
          dbHelper: FakeDatabaseHelperQA(),
          apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'),
        );
}

class FakeAlertsControllerQA extends AlertsController {
  FakeAlertsControllerQA() : super(apiClient: InventoryApiClient(baseUrl: 'http://127.0.0.1:8080'));

  @override
  Future<void> loadAlerts({String? tiendaId, bool silent = false}) async {}
}

Future<void> pumpMultipleFrames(WidgetTester tester, {int count = 10}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

// =============================================================================
// SUITE QA: RBAC, AUTENTICACIÓN USUARIO + PASSWORD Y PERMISOS PERSISTENTES
// =============================================================================

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDatabaseHelperQA fakeDbHelper;
  late FakeUserRepositoryQA userRepo;
  late AuthController authCtrl;
  late CartController cartCtrl;
  late ShiftController shiftCtrl;
  late FakePrinterServiceQA printerService;

  final adminUser = UserModel(
    id: 'admin-001',
    nombre: 'Administrador Principal',
    pinAcceso: '1234',
    rol: 'admin',
    activo: true,
    permisos: Map<String, dynamic>.from(UserModel.adminPermissions),
  );

  final cashier1 = UserModel(
    id: 'caja1',
    nombre: 'Caja 1',
    pinAcceso: '5678',
    rol: 'cajero',
    activo: true,
    permisos: Map<String, dynamic>.from(UserModel.defaultCashierPermissions),
  );

  // Cajero que intencionalmente comparte la contraseña '1234' del Admin para probar no-colisión
  final cashierSharedPass = UserModel(
    id: 'caja_compartida',
    nombre: 'Caja Temporal Compartida',
    pinAcceso: '1234',
    rol: 'cajero',
    activo: true,
    permisos: Map<String, dynamic>.from(UserModel.defaultCashierPermissions),
  );

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fakeDbHelper = FakeDatabaseHelperQA();
    userRepo = FakeUserRepositoryQA(
      initialUsers: [adminUser, cashier1, cashierSharedPass],
    );
    authCtrl = AuthController(userRepository: userRepo);
    cartCtrl = CartController(salesRepository: FakeSalesRepositoryQA());
    shiftCtrl = ShiftController(shiftRepository: FakeShiftRepositoryQA());
    printerService = FakePrinterServiceQA();
  });

  group('Punto 1: Login con Usuario + Contraseña (4-16 chars, confirmación con Enter, no colisión)', () {
    testWidgets('1.1. Seleccionar usuario explícito, escribir clave, confirmar con Enter y evitar colisión', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            authController: authCtrl,
            userRepository: userRepo,
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // Ingresar el usuario que comparte clave '1234'
      final userInput = find.byKey(const Key('input_username'));
      expect(userInput, findsOneWidget);
      await tester.enterText(userInput, 'caja_compartida');
      await tester.pump();

      // Ingresar contraseña '1234'
      final passInput = find.byKey(const Key('input_password'));
      expect(passInput, findsOneWidget);
      await tester.enterText(passInput, '1234');
      await tester.pump();

      // Al tener 4 caracteres NO debe auto-autenticar
      expect(authCtrl.isAuthenticated, isFalse);

      // Confirmar con el botón de Iniciar Sesión
      await tester.tap(find.byKey(const Key('btn_submit_login')));
      await pumpMultipleFrames(tester);

      // VERIFICACIÓN: Se autenticó como 'caja_compartida' y NO como 'admin-001'
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.currentUser?.id, 'caja_compartida');
      expect(authCtrl.currentUser?.nombre, 'Caja Temporal Compartida');
      expect(authCtrl.isAdmin, isFalse);
    });

    testWidgets('1.2. Al cerrar sesión o bloquear se limpia el estado previo de contraseña', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Iniciar sesión con Admin
      final logged = await authCtrl.login('1234', usernameOrId: 'admin-001');
      expect(logged, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: authCtrl,
            builder: (context, _) {
              if (!authCtrl.isAuthenticated) {
                return LoginScreen(
                  key: const ValueKey('login_screen'),
                  authController: authCtrl,
                  userRepository: userRepo,
                );
              }
              return PosScreen(
                cartController: cartCtrl,
                syncWorker: FakeSyncWorkerQA(),
                alertsController: FakeAlertsControllerQA(),
                shiftController: shiftCtrl,
                inventoryApiClient: InventoryApiClient(baseUrl: 'http://127.0.0.1:8080'),
                printerService: printerService,
                authController: authCtrl,
                usuarioId: authCtrl.currentUser?.id ?? 'admin-001',
                dbHelper: fakeDbHelper,
                userRepository: userRepo,
              );
            },
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // Bloquear terminal
      await tester.tap(find.byTooltip('Bloquear Terminal / Salir'));
      await pumpMultipleFrames(tester);

      // Se muestra la pantalla de Login limpia
      expect(find.byKey(const ValueKey('login_screen')), findsOneWidget);
      expect(authCtrl.isAuthenticated, isFalse);
    });
  });

  group('Punto 2: Cambio de contraseña exigiendo la anterior y sin bloquear al Administrador', () {
    testWidgets('2.1. Administrador cambia su propia contraseña con clave anterior sin error de permisos', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Login como Admin
      await authCtrl.login('1234', usernameOrId: 'admin-001');

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4, // Pestaña 5: Cajeros y Permisos
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // El botón de cambiar contraseña debe estar presente
      final btnChangePass = find.byKey(const Key('btn_change_password'));
      expect(btnChangePass, findsOneWidget);
      await tester.ensureVisible(btnChangePass);
      await tester.tap(btnChangePass);
      await tester.pumpAndSettle();

      // El diálogo se abre
      expect(find.textContaining('Cambiar Contraseña - Administrador Principal'), findsOneWidget);

      // Ingresar clave anterior incorrecta
      await tester.enterText(find.widgetWithText(TextField, 'Contraseña Actual (Obligatoria)'), '9999');
      await tester.enterText(find.widgetWithText(TextField, 'Nueva Contraseña (4 a 16 caracteres)'), 'admin4321');
      await tester.enterText(find.widgetWithText(TextField, 'Confirmar Nueva Contraseña'), 'admin4321');
      await tester.tap(find.text('Actualizar Contraseña'));
      await tester.pumpAndSettle();

      // Debe mostrar error de clave anterior incorrecta
      expect(find.text('La contraseña anterior es incorrecta.'), findsOneWidget);

      // Ahora ingresar clave anterior correcta ('1234')
      await tester.enterText(find.widgetWithText(TextField, 'Contraseña Actual (Obligatoria)'), '1234');
      await tester.tap(find.text('Actualizar Contraseña'));
      await tester.pumpAndSettle();

      // Debe cerrar el diálogo exitosamente
      expect(find.textContaining('Cambiar Contraseña - Administrador Principal'), findsNothing);

      // La contraseña del Admin debe haberse actualizado a 'admin4321'
      final updatedAdmin = await userRepo.getUserById('admin-001');
      expect(updatedAdmin?.pinAcceso, 'admin4321');
      expect(authCtrl.currentUser?.pinAcceso, 'admin4321');
    });

    testWidgets('2.2. Restricción RBAC: Cajero no-admin solo puede ver su propia cuenta y no puede crear ni borrar cajeros', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Iniciar sesión como Caja 1
      await authCtrl.login('5678', usernameOrId: 'caja1');

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4,
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // Para un cajero, el encabezado es 'MI CUENTA' y NO 'CAJEROS'
      expect(find.text('MI CUENTA'), findsOneWidget);
      // No debe existir el botón de 'Nuevo Cajero' ni 'Dar de baja'
      expect(find.text('Nuevo Cajero'), findsNothing);
      expect(find.text('Dar de baja'), findsNothing);
      // Solo debe tener el botón 'Cambiar Mi Contraseña'
      final btnChangeMyPass = find.byKey(const Key('btn_change_my_password'));
      expect(btnChangeMyPass, findsOneWidget);
      await tester.ensureVisible(btnChangeMyPass);
    });
  });

  group('Punto 3: Persistencia de permisos de cajero y reflejo real en sesión', () {
    testWidgets('3.1. Admin modifica permisos de Caja 1, guarda, y al loguear Caja 1 tiene los permisos activos', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // 1. Admin entra a Configuración -> Cajeros
      await authCtrl.login('1234', usernameOrId: 'admin-001');

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4,
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // 2. Seleccionar 'Caja 1' en la lista de usuarios
      await tester.tap(find.text('Caja 1').first);
      await pumpMultipleFrames(tester);

      // Verificar que 'ventas_salidas' inicialmente es false para Caja 1
      final c1Pre = await userRepo.getUserById('caja1');
      expect(c1Pre?.hasPermission('ventas_salidas'), isFalse);

      // 3. Activar el permiso 'Registrar Salidas' (ventas_salidas)
      final salidasTile = find.widgetWithText(CheckboxListTile, 'Registrar Salidas');
      expect(salidasTile, findsOneWidget);
      await tester.ensureVisible(salidasTile);
      await tester.tap(salidasTile);
      await pumpMultipleFrames(tester);

      // 4. Guardar Cajero
      final saveBtn = find.text('Guardar Cajero');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // 5. Verificar persistencia en base de datos
      final c1Post = await userRepo.getUserById('caja1');
      expect(c1Post?.hasPermission('ventas_salidas'), isTrue, reason: 'El permiso ventas_salidas debe persistir en la BD');

      // 6. Cerrar sesión del Admin e iniciar sesión como Caja 1
      authCtrl.logout();
      final loginSuccess = await authCtrl.login('5678', usernameOrId: 'caja1');
      expect(loginSuccess, isTrue);

      // 7. Verificar reflejo real en la sesión de Caja 1
      expect(authCtrl.currentUser?.hasPermission('ventas_salidas'), isTrue);
    });
  });

  group('Punto 4: Botones de guardar por sección (sin duplicados ambiguos)', () {
    testWidgets('4.1. En pestañas generales se muestra "Guardar Configuración", pero en Cajeros se oculta', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234', usernameOrId: 'admin-001');

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            dbHelper: fakeDbHelper,
            showAppBar: true,
            initialTabIndex: 0, // Pestaña 1: Negocio y Marca
          ),
        ),
      );
      await pumpMultipleFrames(tester);

      // En la pestaña 0 (Negocio y Marca), el botón superior "Guardar Configuración" SÍ se muestra
      expect(find.text('💾 Guardar Configuración'), findsOneWidget);
      expect(find.text('Guardar Cajero'), findsNothing);

      // Cambiar a la pestaña 4 (5. Cajeros y Permisos)
      final tabCajeros = find.text('5. Cajeros y Permisos');
      await tester.ensureVisible(tabCajeros);
      await tester.tap(tabCajeros);
      await tester.pumpAndSettle();

      // En la pestaña Cajeros y Permisos, el botón superior de Guardar Configuración NO debe mostrarse
      expect(find.text('💾 Guardar Configuración'), findsNothing, reason: 'No debe haber botón duplicado/ambiguo en la barra superior al estar en Cajeros');
      // Y debe mostrarse únicamente el botón contextual de la sección: 'Guardar Cajero'
      expect(find.text('Guardar Cajero'), findsOneWidget);
    });
  });
}

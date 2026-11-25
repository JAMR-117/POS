import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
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
import 'package:client/presentation/screens/login_screen.dart';
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';

// =============================================================================
// TEST FAKES DETERMINISTAS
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
    final conflict = users.any((u) => u.pinAcceso == cleanPin && u.id != user.id && u.activo);
    if (conflict) {
      throw ArgumentError('El PIN "$cleanPin" ya se encuentra asignado.');
    }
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

    final conflict = users.any((u) => u.pinAcceso == cleanNew && u.id != userId && u.activo);
    if (conflict) {
      throw ArgumentError('La contraseña ya está en uso por otro usuario.');
    }

    final idx = users.indexWhere((u) => u.id == userId);
    if (idx != -1) {
      users[idx] = targetUser.copyWith(pinAcceso: cleanNew);
    }
  }
}

class FakePrinterServiceQA extends PrinterService {
  PrinterConfig _cfg = const PrinterConfig(
    type: PrinterConnectionType.windowsSpooler,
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

class FakeShiftRepositoryQA extends ShiftRepository {
  final ShiftRecord active = ShiftRecord(
    id: 'TURNO-QA-001',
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
      shiftId: 'TURNO-QA-001',
      montoInicial: 800.0,
      ventasEfectivo: 0.0,
      ventasTarjeta: 0.0,
      ventasTransferencia: 0.0,
      totalVentas: 0.0,
      totalTickets: 0,
      totalEfectivoEsperado: 800.0,
    );
  }
}

class FakeAlertsControllerQA extends AlertsController {
  @override
  Future<void> loadAlerts({String? tiendaId, bool silent = false}) async {}
}

class FakeSyncWorkerQA extends SyncWorker {
  FakeSyncWorkerQA() : super(apiClient: SyncApiClient(baseUrl: 'http://127.0.0.1:8080'));
  @override
  void start({Duration interval = const Duration(seconds: 15)}) {}
  @override
  Future<void> processPendingQueue() async {}
}

class FakeProductRepositoryQA extends ProductRepository {
  final List<Product> catalog = [
    Product(
      id: 'PROD-01',
      sku: 'KEY-001',
      nombre: 'Llave Hueca Ford 80 Bits',
      descripcion: 'Llave hueca para duplicados Ford',
      precioCompra: 50.0,
      precioVenta: 120.0,
      stockActual: 50.0,
    ),
  ];
  @override
  Future<List<Product>> getAllProducts() async => catalog;
}

class FakeSalesRepositoryQA extends SalesRepository {}

Future<void> pumpMultipleFrames(WidgetTester tester, {int count = 12}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

// =============================================================================
// MAIN TEST SUITE
// =============================================================================

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({
      'negocio_nombre': 'CARprog POS Especializado',
      'negocio_leyenda': 'Cerrajería Automotriz',
    });
  });

  group('🔐 QA: Bloqueo de Sesión, Teclado Numérico y Seguridad de Contraseñas', () {
    late FakeDatabaseHelperQA fakeDbHelper;
    late FakeUserRepositoryQA userRepo;
    late AuthController authCtrl;
    late ShiftController shiftCtrl;
    late CartController cartCtrl;
    late FakePrinterServiceQA printerService;

    const adminUser = UserModel(
      id: 'admin-001',
      nombre: 'Administrador Maestro',
      pinAcceso: '1234',
      rol: 'admin',
      activo: true,
      permisos: UserModel.adminPermissions,
    );

    const cajero1 = UserModel(
      id: 'caja1',
      nombre: 'Caja 1',
      pinAcceso: '5678',
      rol: 'cajero',
      activo: true,
      permisos: {
        'ventas_cobrar': true,
        'ventas_art_comun': true,
        'ventas_precios': false,
        'ventas_cancelar': false,
        'ventas_credito': false,
        'ventas_cotizaciones': true,
        'inv_agregar': false,
        'inv_ajustar': false,
        'inv_departamentos': false,
        'inv_promociones': false,
        'clientes_admin': true,
        'otros_config': true,
        'otros_corte': true,
        'otros_ganancia': false,
      },
    );

    const cajeroLargo = UserModel(
      id: 'caja-largo',
      nombre: 'Cajero Clave 16',
      pinAcceso: 'pass1234567890ab', // 16 caracteres
      rol: 'cajero',
      activo: true,
      permisos: UserModel.defaultCashierPermissions,
    );

    setUp(() async {
      fakeDbHelper = FakeDatabaseHelperQA();
      userRepo = FakeUserRepositoryQA(initialUsers: [adminUser, cajero1, cajeroLargo]);
      authCtrl = AuthController(userRepository: userRepo);
      shiftCtrl = ShiftController(shiftRepository: FakeShiftRepositoryQA());
      await shiftCtrl.checkActiveShift();
      cartCtrl = CartController(salesRepository: FakeSalesRepositoryQA());
      printerService = FakePrinterServiceQA();

      BusinessConfig.current = const BusinessConfig(
        negocioNombre: 'CARprog POS Especializado',
        redondeoHabilitado: false,
      );
    });

    // -------------------------------------------------------------------------
    // 1. FLUJO EXACTO DEL USUARIO: Entrar -> Bloquear -> Teclado Numérico -> Enter -> NO carga infinita -> Nueva sesión
    // -------------------------------------------------------------------------
    testWidgets('1.1. Flujo completo: Entrar -> Bloquear -> Escribir PIN con Numpad -> Enter -> Cambio limpio sin carga infinita', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // 1. Iniciar sesión como Admin
      final loginOk = await authCtrl.login('1234');
      expect(loginOk, isTrue);
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.currentUser?.nombre, 'Administrador Maestro');

      // 2. Montar PosApp reactivo con ListenableBuilder sobre authCtrl (Arquitectura Real)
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
                key: ValueKey('pos_screen_${authCtrl.currentUser?.id}'),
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

      // Verificar que estamos en PosScreen con el usuario Admin
      expect(find.textContaining('Administrador Maestro'), findsWidgets);
      expect(find.byTooltip('Bloquear Terminal / Salir'), findsOneWidget);

      // 3. Bloquear / Cerrar Sesión
      await tester.tap(find.byTooltip('Bloquear Terminal / Salir'));
      await pumpMultipleFrames(tester);

      // Verificar que volvió a LoginScreen de forma limpia
      expect(authCtrl.isAuthenticated, isFalse);
      expect(find.byKey(const ValueKey('login_screen')), findsOneWidget);
      expect(find.textContaining('Ingrese su clave de acceso'), findsOneWidget);

      // 4. Introducir usuario 'caja1' y contraseña '5678'
      await tester.enterText(find.byKey(const Key('input_username')), 'caja1');
      await tester.enterText(find.byKey(const Key('input_password')), '5678');
      await tester.pump();

      // 5. VERIFICACIÓN CRÍTICA: Al tener el texto no debe haber auto-login prematuro
      // Debe seguir en LoginScreen esperando confirmación de Enter o botón
      expect(find.byKey(const ValueKey('login_screen')), findsOneWidget);
      expect(authCtrl.isAuthenticated, isFalse, reason: 'No debe auto-autenticar sin presionar Enter o botón');

      // 6. Presionar botón Iniciar Sesión [Enter]
      final submitBtn = find.byKey(const Key('btn_submit_login'));
      expect(submitBtn, findsOneWidget);
      await tester.tap(submitBtn);
      await pumpMultipleFrames(tester, count: 15);

      // 7. VERIFICACIÓN DEFINITIVA: NO debe quedarse cargando infinitamente
      // Debe haber completado el cambio de sesión a Caja 1
      expect(find.text('Verificando credenciales...'), findsNothing, reason: 'Carga infinita detectada');
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'Spinner infinito detectado');
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.currentUser?.id, 'caja1');
      expect(find.textContaining('Caja 1'), findsWidgets, reason: 'Debe renderizar la pantalla del nuevo usuario autenticado');
    });

    testWidgets('1.2. Bloqueo y cambio con teclado físico (tecla Enter)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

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

      // Bloquear
      await tester.tap(find.byTooltip('Bloquear Terminal / Salir'));
      await pumpMultipleFrames(tester);

      // Ingresar usuario 'caja1' y clave '5678' con confirmación Enter en el campo
      await tester.enterText(find.byKey(const Key('input_username')), 'caja1');
      await tester.enterText(find.byKey(const Key('input_password')), '5678');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpMultipleFrames(tester, count: 15);

      expect(find.text('Verificando credenciales...'), findsNothing);
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.currentUser?.id, 'caja1');
    });

    // -------------------------------------------------------------------------
    // 2. CONTRASEÑAS DE 4 A 16 CARACTERES
    // -------------------------------------------------------------------------
    testWidgets('2.1. Validación de longitud de contraseña (mínimo 4, máximo 16)', (tester) async {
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

      // Clave menor a 4 caracteres ('123')
      await tester.enterText(find.byKey(const Key('input_username')), 'caja1');
      await tester.enterText(find.byKey(const Key('input_password')), '123');
      await tester.pump();

      await tester.tap(find.byKey(const Key('btn_submit_login')));
      await pumpMultipleFrames(tester);

      expect(find.text('La contraseña debe tener entre 4 y 16 caracteres.'), findsOneWidget);
      expect(authCtrl.isAuthenticated, isFalse);

      // Clave de 16 caracteres exacta: 'pass1234567890ab'
      final ok16 = await authCtrl.login('pass1234567890ab');
      expect(ok16, isTrue);
      expect(authCtrl.currentUser?.id, 'caja-largo');

      // Clave de 17 caracteres (más de 16): rechazada
      final errOver16 = await authCtrl.login('12345678901234567');
      expect(errOver16, isFalse);
      expect(authCtrl.errorMessage, contains('entre 4 y 16 caracteres'));
    });

    // -------------------------------------------------------------------------
    // 3. CAMBIO DE CONTRASEÑA EXIGIENDO LA ANTERIOR
    // -------------------------------------------------------------------------
    test('3.1. Cambio de contraseña exige obligatoriamente la clave anterior correcta', () async {
      // 1. Intento de cambio con clave anterior errónea
      expect(
        () => userRepo.changePassword(
          userId: 'caja1',
          oldPassword: 'clave-incorrecta',
          newPassword: 'nuevaClave123',
          requester: cajero1,
        ),
        throwsA(isA<SecurityException>().having((e) => e.message, 'message', contains('anterior es incorrecta'))),
      );

      // 2. Intento de cambio con nueva clave menor a 4 caracteres
      expect(
        () => userRepo.changePassword(
          userId: 'caja1',
          oldPassword: '5678',
          newPassword: '12',
          requester: cajero1,
        ),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('entre 4 y 16 caracteres'))),
      );

      // 3. Intento de cambio con nueva clave igual a la anterior
      expect(
        () => userRepo.changePassword(
          userId: 'caja1',
          oldPassword: '5678',
          newPassword: '5678',
          requester: cajero1,
        ),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('no puede ser igual'))),
      );

      // 4. Cambio exitoso con clave anterior correcta y nueva clave de 12 caracteres
      await userRepo.changePassword(
        userId: 'caja1',
        oldPassword: '5678',
        newPassword: 'nuevaClave12',
        requester: cajero1,
      );

      // Verificar que la clave anterior ya no autentica y la nueva sí
      final failOld = await authCtrl.login('5678');
      expect(failOld, isFalse);

      final successNew = await authCtrl.login('nuevaClave12');
      expect(successNew, isTrue);
      expect(authCtrl.currentUser?.id, 'caja1');
    });

    testWidgets('3.2. Diálogo interactivo de cambio de contraseña en SettingsScreen', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      authCtrl.setCurrentUserForTesting(cajero1);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            printerService: printerService,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4,
          ),
        ),
      );
      await pumpMultipleFrames(tester, count: 20);

      // Asegurar navegación a Pestaña 5: Cajeros y Permisos
      await tester.tap(find.text('5. Cajeros y Permisos'));
      await pumpMultipleFrames(tester);

      // Encontrar botón "Cambiar Mi Contraseña"
      final btnChange = find.byKey(const Key('btn_change_my_password'));
      await tester.ensureVisible(btnChange);
      await tester.pump(const Duration(milliseconds: 100));
      expect(btnChange, findsOneWidget);
      await tester.tap(btnChange);
      await pumpMultipleFrames(tester);

      expect(find.textContaining('Cambiar Contraseña - Caja 1'), findsOneWidget);
      expect(find.text('Contraseña Actual (Obligatoria)'), findsOneWidget);

      // Intentar actualizar vacío
      await tester.tap(find.text('Actualizar Contraseña'));
      await pumpMultipleFrames(tester);
      expect(find.text('Debe ingresar la contraseña actual obligatoriamente.'), findsOneWidget);

      // Cancelar diálogo
      await tester.tap(find.text('Cancelar'));
      await pumpMultipleFrames(tester);
      expect(find.textContaining('Cambiar Contraseña - Caja 1'), findsNothing);
    });

    // -------------------------------------------------------------------------
    // 4. RESTRICCIÓN DE ACCESO EXCLUSIVO DEL ADMIN A OTRAS CUENTAS
    // -------------------------------------------------------------------------
    test('4.1. Un cajero solo puede consultarse a sí mismo y tiene denegada la gestión de otros', () async {
      // 1. Consulta como cajero: solo se ve a sí mismo
      final usersAsCajero = await userRepo.getAllUsers(requester: cajero1);
      expect(usersAsCajero.length, 1);
      expect(usersAsCajero.first.id, 'caja1');

      // 2. Consulta como admin: ve a todos los usuarios del catálogo
      final usersAsAdmin = await userRepo.getAllUsers(requester: adminUser);
      expect(usersAsAdmin.length, greaterThanOrEqualTo(3));

      // 3. Intento de crear cajero siendo cajero: bloqueado con SecurityException
      const nuevoIntento = UserModel(
        id: 'cajero-hack',
        nombre: 'Hacker',
        pinAcceso: '9999',
        rol: 'cajero',
        activo: true,
      );
      expect(
        () => userRepo.saveUser(nuevoIntento, requester: cajero1),
        throwsA(isA<SecurityException>()),
      );

      // 4. Intento de dar de baja a otro usuario siendo cajero: bloqueado
      expect(
        () => userRepo.deleteUser('admin-001', requester: cajero1),
        throwsA(isA<SecurityException>()),
      );

      // 5. Intento de cambiar contraseña de otro usuario siendo cajero: bloqueado
      expect(
        () => userRepo.changePassword(
          userId: 'admin-001',
          oldPassword: '1234',
          newPassword: 'hackPassword',
          requester: cajero1,
        ),
        throwsA(isA<SecurityException>()),
      );
    });

    testWidgets('4.2. SettingsScreen oculta a los demás usuarios cuando quien consulta es un Cajero', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      authCtrl.setCurrentUserForTesting(cajero1);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            printerService: printerService,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4,
          ),
        ),
      );
      await pumpMultipleFrames(tester, count: 20);

      // Un cajero ve 'MI CUENTA' y no ve botón 'Nuevo Cajero'
      expect(find.text('MI CUENTA'), findsOneWidget);
      expect(find.text('Nuevo Cajero'), findsNothing);
      expect(find.text('Dar de baja'), findsNothing);
      // Solo ve su nombre en la lista, no ve al Administrador Maestro en la lista
      expect(find.text('Administrador Maestro'), findsNothing);
    });

    testWidgets('4.3. SettingsScreen muestra catálogo completo y Nuevo Cajero cuando quien consulta es el Admin', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      authCtrl.setCurrentUserForTesting(adminUser);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: authCtrl,
            userRepository: userRepo,
            printerService: printerService,
            dbHelper: fakeDbHelper,
            initialTabIndex: 4,
          ),
        ),
      );
      await pumpMultipleFrames(tester, count: 20);

      expect(find.text('CAJEROS'), findsOneWidget);
      expect(find.text('Nuevo Cajero'), findsOneWidget);
      expect(find.text('Administrador Maestro'), findsWidgets);
    });
  });
}

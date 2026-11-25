import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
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
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/settings_screen.dart';

// Helper Fake para DatabaseHelper determinista sobre SQLite FFI en memoria
class FakeDatabaseHelper extends DatabaseHelper {
  final Database _db;
  FakeDatabaseHelper(this._db) : super.internal();

  @override
  Future<Database> get database async => _db;
}

class FakePrinterService extends PrinterService {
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

class FakeUserRepositoryUI extends UserRepository {
  final List<UserModel> _users = [
    const UserModel(
      id: 'admin-001',
      nombre: 'Administrador de la Tienda',
      pinAcceso: '1234',
      rol: 'admin',
      permisos: UserModel.adminPermissions,
      activo: true,
    ),
    const UserModel(
      id: 'cajero-001',
      nombre: 'caja1',
      pinAcceso: '5678',
      rol: 'cajero',
      permisos: {
        'ventas_cobrar': true,
        'ventas_art_comun': true,
        'ventas_precios': false,
        'otros_config': false,
        'otros_corte': true,
      },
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
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      return _users.where((u) => u.id == requester.id).toList();
    }
    final q = query.trim().toLowerCase();
    return _users.where((u) {
      if (q.isEmpty) return true;
      return u.nombre.toLowerCase().contains(q) || u.id.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Future<void> saveUser(UserModel user, {UserModel? requester}) async {
    if (requester != null && !requester.isAdmin) {
      throw const SecurityException('Acceso denegado: solo un Administrador puede crear o modificar usuarios');
    }
    final idx = _users.indexWhere((u) => u.id == user.id);
    if (idx != -1) {
      _users[idx] = user;
    } else {
      _users.add(user);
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
    _users.removeWhere((u) => u.id == userId);
  }
}

class FakeShiftRepositoryUI extends ShiftRepository {
  final ShiftRecord _shift = ShiftRecord(
    id: 'TURNO-TEST-001',
    usuarioId: 'cajero-001',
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
}

class FakeSalesRepositoryUI extends SalesRepository {}

Future<void> pumpFrames(WidgetTester tester, {int count = 12, Duration duration = const Duration(milliseconds: 50)}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(duration);
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({
      'negocio_nombre': 'CARprog POS',
      'negocio_leyenda': 'Cerrajería y Seguridad',
    });
  });

  group('🔴 SPRINT 1 - Datos y Controladores RBAC (SQLite FFI)', () {
    late Database db;
    late FakeDatabaseHelper fakeDbHelper;
    late UserRepository userRepo;
    late AuthController authCtrl;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      fakeDbHelper = FakeDatabaseHelper(db);

      // Crear tablas SQLite requeridas para autenticación y usuarios
      await db.execute('''
        CREATE TABLE usuarios (
          id TEXT PRIMARY KEY NOT NULL,
          nombre TEXT NOT NULL,
          pin_acceso TEXT NOT NULL,
          rol TEXT NOT NULL CHECK (rol IN ('admin', 'cajero')),
          permisos TEXT,
          activo INTEGER NOT NULL DEFAULT 1 CHECK (activo IN (0, 1))
        );
      ''');

      await db.execute('''
        CREATE TABLE configuracion_negocio (
          key TEXT PRIMARY KEY NOT NULL,
          value TEXT,
          updated_at TEXT
        );
      ''');

      // Insertar usuarios seed estándar: Admin y Caja 1
      await db.insert('usuarios', {
        'id': 'admin-001',
        'nombre': 'Administrador de la Tienda',
        'pin_acceso': '1234',
        'rol': 'admin',
        'permisos': jsonEncode(UserModel.adminPermissions),
        'activo': 1,
      });

      await db.insert('usuarios', {
        'id': 'cajero-001',
        'nombre': 'caja1',
        'pin_acceso': '5678',
        'rol': 'cajero',
        'permisos': jsonEncode({
          'ventas_cobrar': true,
          'ventas_art_comun': true,
          'ventas_entradas': true,
          'ventas_salidas': false,
          'ventas_precios': false,
          'ventas_historial': true,
          'ventas_credito': false,
          'prod_crear': false,
          'prod_modificar': false,
          'prod_eliminar': false,
          'prod_reporte': false,
          'prod_departamentos': false,
          'inv_agregar': false,
          'inv_existencias': true,
          'inv_ajustar': false,
          'inv_movimientos': false,
          'cli_credito': false,
          'cli_gestionar': false,
          'otros_config': false,
          'otros_corte': true,
          'otros_ganancia': false,
        }),
        'activo': 1,
      });

      userRepo = UserRepository(dbHelper: fakeDbHelper);
      authCtrl = AuthController(userRepository: userRepo);
    });

    tearDown(() async {
      await db.close();
    });

    group('Grupo 1: Capa de Datos y Repositorio (Seguridad RBAC)', () {
    test('1.1. Inviolabilidad del Administrador: posee permisos globales irrevocables inalterables', () async {
      final admin = await userRepo.getUserById('admin-001');
      expect(admin, isNotNull);
      expect(admin!.isAdmin, isTrue);

      // Verificación de que hasPermission retorna true para cualquier permiso arbitrario
      expect(admin.hasPermission('otros_config'), isTrue);
      expect(admin.hasPermission('otros_ganancia'), isTrue);
      expect(admin.hasPermission('prod_eliminar'), isTrue);
      expect(admin.hasPermission('cualquier_permiso_futuro'), isTrue);
    });

    test('1.2. Restricciones estrictas para cajero: bloqueo de acceso a funciones no autorizadas', () async {
      final cajero = await userRepo.getUserById('cajero-001');
      expect(cajero, isNotNull);
      expect(cajero!.isAdmin, isFalse);

      // Permisos autorizados por defecto
      expect(cajero.hasPermission('ventas_cobrar'), isTrue);
      expect(cajero.hasPermission('ventas_historial'), isTrue);

      // Permisos denegados por defecto
      expect(cajero.hasPermission('otros_config'), isFalse);
      expect(cajero.hasPermission('otros_ganancia'), isFalse);
      expect(cajero.hasPermission('ventas_salidas'), isFalse);
      expect(cajero.hasPermission('prod_eliminar'), isFalse);
    });

    test('1.3. Bloqueo en capa de datos: un cajero no puede crear nuevos cajeros ni modificar permisos', () async {
      final cajero = (await userRepo.getUserById('cajero-001'))!;

      const nuevoCajero = UserModel(
        id: 'cajero-hack',
        nombre: 'Cajero No Autorizado',
        pinAcceso: '9999',
        rol: 'cajero',
        activo: true,
      );

      // El cajero intenta guardar a través del repositorio
      expect(
        () async => await userRepo.saveUser(nuevoCajero, requester: cajero),
        throwsA(isA<SecurityException>()),
        reason: 'Debe lanzar SecurityException cuando un no-admin intenta crear usuarios',
      );
    });

    test('1.4. Bloqueo en capa de datos: un cajero no puede dar de baja a ningún usuario', () async {
      final cajero = (await userRepo.getUserById('cajero-001'))!;

      expect(
        () async => await userRepo.deleteUser('cajero-001', requester: cajero),
        throwsA(isA<SecurityException>()),
      );

      expect(
        () async => await userRepo.deleteUser('admin-001', requester: cajero),
        throwsA(isA<SecurityException>()),
      );
    });

    test('1.5. Inviolabilidad del Admin: ni siquiera el Admin puede darse de baja a sí mismo', () async {
      final admin = (await userRepo.getUserById('admin-001'))!;

      expect(
        () async => await userRepo.deleteUser('admin-001', requester: admin),
        throwsA(isA<SecurityException>()),
        reason: 'El Administrador posee permisos irrevocables y no puede ser eliminado',
      );
    });

    test('1.6. Soporte para usuarios que comparten contraseña sin colisión (Usuario + Contraseña)', () async {
      final admin = (await userRepo.getUserById('admin-001'))!;

      const cajeroConMismaPass = UserModel(
        id: 'cajero-nuevo',
        nombre: 'Cajero Con PIN de Admin',
        pinAcceso: '1234', // Comparte contraseña con admin
        rol: 'cajero',
        activo: true,
      );

      // Con el estándar de autenticación por Usuario + Contraseña, no hay colisión y se guarda exitosamente
      await userRepo.saveUser(cajeroConMismaPass, requester: admin);

      final authAdmin = await userRepo.authenticateUser(usernameOrId: 'admin-001', password: '1234');
      final authCajero = await userRepo.authenticateUser(usernameOrId: 'cajero-nuevo', password: '1234');

      expect(authAdmin?.id, 'admin-001');
      expect(authCajero?.id, 'cajero-nuevo');
    });

    test('1.7. Gestión autorizada por Administrador: crear, listar y dar de baja lógica a un cajero', () async {
      final admin = (await userRepo.getUserById('admin-001'))!;

      // 1. Admin crea exitosamente a "Caja 2"
      const caja2 = UserModel(
        id: 'cajero-002',
        nombre: 'Caja 2 Turno Vespertino',
        pinAcceso: '2468',
        rol: 'cajero',
        activo: true,
        permisos: {
          'ventas_cobrar': true,
          'ventas_art_comun': true,
          'ventas_precios': true,
          'otros_corte': true,
        },
      );

      await userRepo.saveUser(caja2, requester: admin);

      // Verificar que se listan 3 usuarios
      final todos = await userRepo.getAllUsers();
      expect(todos.length, 3);
      expect(todos.any((u) => u.id == 'cajero-002'), isTrue);

      // Verificar que Caja 2 puede autenticarse
      final authResult = await userRepo.authenticateWithPin('2468');
      expect(authResult, isNotNull);
      expect(authResult!.nombre, 'Caja 2 Turno Vespertino');
      expect(authResult.hasPermission('ventas_precios'), isTrue);
      expect(authResult.hasPermission('otros_config'), isFalse);

      // 2. Admin da de baja lógica a Caja 2
      await userRepo.deleteUser('cajero-002', requester: admin);

      // Caja 2 ya no puede iniciar sesión
      final loginPostBaja = await userRepo.authenticateWithPin('2468');
      expect(loginPostBaja, isNull, reason: 'Usuario dado de baja no debe poder autenticarse');
    });
  });

  group('🔴 SPRINT 1 - Grupo 2: Capa de Controladores (AuthController & Guardias)', () {
    test('2.1. Sesión como Admin habilita privilegios totales de gestión', () async {
      final ok = await authCtrl.login('1234');
      expect(ok, isTrue);
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.isAdmin, isTrue);
      expect(authCtrl.canManageUsers, isTrue);
      expect(authCtrl.canAccessSettings, isTrue);
      expect(authCtrl.canViewGlobalProfits, isTrue);
      expect(authCtrl.canExecuteZCut, isTrue);

      // No lanza excepción al invocar guardia de admin
      expect(() => authCtrl.checkAdminAccess(), returnsNormally);
    });

    test('2.2. Sesión como Cajero bloquea privilegios de gestión y configuración', () async {
      final ok = await authCtrl.login('5678');
      expect(ok, isTrue);
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.isAdmin, isFalse);
      expect(authCtrl.canManageUsers, isFalse);
      expect(authCtrl.canAccessSettings, isFalse);
      expect(authCtrl.canViewGlobalProfits, isFalse);

      // Lanza SecurityException al intentar validar guardia de admin
      expect(
        () => authCtrl.checkAdminAccess(),
        throwsA(isA<SecurityException>()),
      );

      expect(
        () => authCtrl.checkPermission('otros_config'),
        throwsA(isA<SecurityException>()),
      );
    });
  });
});

  group('🔴 SPRINT 1 - Grupo 3: Interfaz de Usuario y Restricciones Visuales', () {
    late FakeUserRepositoryUI uiUserRepo;
    late FakeDatabaseHelperUI uiDbHelper;
    late AuthController uiAuthCtrl;

    setUp(() {
      uiUserRepo = FakeUserRepositoryUI();
      uiDbHelper = FakeDatabaseHelperUI();
      uiAuthCtrl = AuthController(userRepository: uiUserRepo);
    });

    testWidgets('3.1. SettingsScreen bloquea visualmente el acceso a cajero sin permiso otros_config', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Iniciar sesión como caja1
      await uiAuthCtrl.login('5678');
      expect(uiAuthCtrl.canAccessSettings, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: uiAuthCtrl,
            userRepository: uiUserRepo,
            dbHelper: uiDbHelper,
            showAppBar: true,
          ),
        ),
      );
      await pumpFrames(tester);

      // Debe mostrar la vista de Acceso Denegado / Protegido
      expect(find.text('Acceso Denegado a Configuración'), findsOneWidget);
      expect(find.byIcon(Icons.lock_person), findsOneWidget);
      expect(find.text('1. Negocio y Marca'), findsNothing, reason: 'Las pestañas de configuración deben estar ocultas');
      expect(find.text('5. Cajeros y Permisos'), findsNothing);
    });

    testWidgets('3.2. SettingsScreen permite acceso total a Administrador y muestra gestión de cajeros', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Iniciar sesión como admin
      await uiAuthCtrl.login('1234');
      expect(uiAuthCtrl.canAccessSettings, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            authController: uiAuthCtrl,
            userRepository: uiUserRepo,
            dbHelper: uiDbHelper,
            showAppBar: true,
          ),
        ),
      );
      await pumpFrames(tester);

      // Debe mostrar el panel de configuración completo con sus 6 pestañas
      expect(find.text('Configuración del Sistema'), findsOneWidget);
      expect(find.text('1. Negocio y Marca'), findsOneWidget);
      expect(find.text('5. Cajeros y Permisos'), findsOneWidget);

      // Navegar a Pestaña 5: Cajeros y Permisos
      await tester.tap(find.text('5. Cajeros y Permisos'));
      await pumpFrames(tester);

      // Verificar elementos de Cajeros.png
      expect(find.text('CAJEROS'), findsOneWidget);
      expect(find.text('Nuevo Cajero'), findsOneWidget);
      expect(find.text('Dar de baja'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'caja1'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Administrador de la Tienda'), findsOneWidget);

      // Al estar seleccionado el Administrador por defecto o seleccionarlo:
      await tester.tap(find.widgetWithText(ListTile, 'Administrador de la Tienda'));
      await pumpFrames(tester);

      expect(
        find.textContaining('El usuario Administrador posee permisos globales irrevocables inalterables'),
        findsOneWidget,
      );

      // Ahora seleccionar a caja1 para editarlo
      await tester.tap(find.widgetWithText(ListTile, 'caja1'));
      await pumpFrames(tester);

      expect(find.text('MODIFICAR CAJERO - caja1'), findsOneWidget);
      expect(find.text('Guardar Cajero'), findsOneWidget);

      // Verificar que los grupos de permisos de Cajeros.png existen
      expect(find.text('Ventas'), findsWidgets);
      expect(find.text('Productos'), findsWidgets);
      expect(find.text('Inventario'), findsWidgets);
      expect(find.text('Clientes'), findsWidgets);
      expect(find.text('Otros'), findsWidgets);
    });

    testWidgets('3.3. PosScreen bloquea acceso a Configuración cuando el usuario activo es Cajero', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await uiAuthCtrl.login('5678'); // caja1 sin permiso otros_config

      final shiftRepo = FakeShiftRepositoryUI();
      final shiftCtrl = ShiftController(shiftRepository: shiftRepo);
      await shiftCtrl.checkActiveShift();

      final cartCtrl = CartController(salesRepository: FakeSalesRepositoryUI());
      final alertsCtrl = FakeAlertsControllerUI();
      final syncWorker = FakeSyncWorkerUI();
      final printerService = FakePrinterService();
      final inventoryApiClient = InventoryApiClient(baseUrl: 'http://127.0.0.1:8080');

      await tester.pumpWidget(
        MaterialApp(
          home: PosScreen(
            cartController: cartCtrl,
            syncWorker: syncWorker,
            alertsController: alertsCtrl,
            shiftController: shiftCtrl,
            inventoryApiClient: inventoryApiClient,
            printerService: printerService,
            authController: uiAuthCtrl,
            usuarioId: 'cajero-001',
            dbHelper: uiDbHelper,
            userRepository: uiUserRepo,
          ),
        ),
      );
      await pumpFrames(tester);

      // Localizar el botón de Configuración en la barra superior
      final configBtn = find.text('Configuración');
      expect(configBtn, findsOneWidget);

      // Intentar hacer clic en Configuración como cajero
      await tester.tap(configBtn);
      await pumpFrames(tester);

      // Debe emitir el SnackBar de bloqueo y no cambiar al módulo de configuración
      expect(find.textContaining('Se requieren permisos de Administrador para acceder a Configuración'), findsOneWidget);
      expect(find.text('1. Negocio y Marca'), findsNothing);
    });
  });
}

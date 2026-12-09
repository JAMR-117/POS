import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/core/config/shift_auto_close_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';

Future<Database> _createShiftAuditDb() async {
  return await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE usuarios (
            id TEXT PRIMARY KEY NOT NULL,
            nombre TEXT NOT NULL,
            pin_acceso TEXT NOT NULL,
            rol TEXT NOT NULL,
            permisos TEXT,
            activo INTEGER NOT NULL DEFAULT 1
          );
        ''');
        await db.execute('''
          INSERT INTO usuarios (id, nombre, pin_acceso, rol, activo)
          VALUES
            ('admin-001', 'Administrador Principal', '1234', 'admin', 1),
            ('cajero-001', 'Caja 1', '5678', 'cajero', 1),
            ('usr-miguel', 'Miguel Cerrajero', '9999', 'cajero', 1);
        ''');
        await db.execute('''
          CREATE TABLE cortes_caja (
            id TEXT PRIMARY KEY NOT NULL,
            folio_corte INTEGER,
            usuario_id TEXT NOT NULL,
            monto_inicial REAL NOT NULL DEFAULT 0.0,
            monto_ventas_efectivo REAL NOT NULL DEFAULT 0.0,
            monto_ventas_tarjeta REAL NOT NULL DEFAULT 0.0,
            monto_ventas_otros REAL NOT NULL DEFAULT 0.0,
            monto_retiros REAL NOT NULL DEFAULT 0.0,
            tipo_corte TEXT NOT NULL CHECK (tipo_corte IN ('X', 'Z')),
            discrepancia REAL DEFAULT 0.0,
            fecha_apertura TEXT NOT NULL,
            fecha_cierre TEXT,
            estado TEXT NOT NULL DEFAULT 'abierto' CHECK (estado IN ('abierto', 'cerrado')),
            cierre_automatico INTEGER NOT NULL DEFAULT 0
          );
        ''');
        await db.execute('''
          CREATE TABLE productos (
            id TEXT PRIMARY KEY NOT NULL,
            nombre TEXT NOT NULL,
            departamento TEXT DEFAULT 'General'
          );
        ''');
        await db.execute('''
          CREATE TABLE ventas (
            id TEXT PRIMARY KEY NOT NULL,
            corte_caja_id TEXT NOT NULL,
            folio_ticket TEXT NOT NULL,
            subtotal REAL NOT NULL DEFAULT 0.0,
            descuento_total REAL NOT NULL DEFAULT 0.0,
            impuestos_total REAL NOT NULL DEFAULT 0.0,
            total REAL NOT NULL DEFAULT 0.0,
            pagos_desglose TEXT NOT NULL,
            fecha_venta TEXT NOT NULL,
            estatus TEXT NOT NULL DEFAULT 'completado'
          );
        ''');
        await db.execute('''
          CREATE TABLE detalles_venta (
            id TEXT PRIMARY KEY NOT NULL,
            venta_id TEXT NOT NULL,
            producto_id TEXT NOT NULL,
            cantidad REAL NOT NULL,
            precio_historico REAL NOT NULL,
            costo_historico REAL NOT NULL,
            total_linea REAL NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE movimientos_caja (
            id TEXT PRIMARY KEY NOT NULL,
            corte_caja_id TEXT NOT NULL,
            tipo TEXT NOT NULL,
            monto REAL NOT NULL,
            concepto TEXT NOT NULL,
            fecha TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE abonos_credito (
            id TEXT PRIMARY KEY NOT NULL,
            cliente_id TEXT NOT NULL,
            corte_caja_id TEXT NOT NULL,
            monto REAL NOT NULL,
            fecha TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE sync_queue (
            id TEXT PRIMARY KEY NOT NULL,
            event_type TEXT NOT NULL,
            payload TEXT NOT NULL,
            sync_status TEXT NOT NULL DEFAULT 'pending',
            retry_count INTEGER NOT NULL DEFAULT 0,
            error_code TEXT,
            created_at TEXT NOT NULL,
            synced_at TEXT
          );
        ''');
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('ShiftRepository / ShiftController concurrencia y deduplicación SQLite', () {
    late Database db;
    late ShiftRepository repo;
    late ShiftController controller;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        ShiftAutoCloseConfigService.keyEnabled: true,
        ShiftAutoCloseConfigService.keyCutoffHour: 0,
      });
      db = await _createShiftAuditDb();
      DatabaseHelper.setTestDatabase(db);
      repo = ShiftRepository(dbHelper: DatabaseHelper.instance);
      controller = ShiftController(shiftRepository: repo);
    });

    tearDown(() async {
      await db.close();
      DatabaseHelper.setTestDatabase(null);
    });

  test('Llamadas concurrentes a closeShiftCorteZ guardan y listan un único Corte Z', () async {
    await controller.openShift(usuarioId: 'admin-001', montoInicial: 500.0);
    expect(controller.hasActiveShift, isTrue);

    // Disparar 3 cierres Z concurrentes (doble/triple clic o carrera)
    await Future.wait([
      controller.closeShiftCorteZ(500.0),
      controller.closeShiftCorteZ(500.0),
      controller.closeShiftCorteZ(500.0),
    ]);

    expect(controller.hasActiveShift, isFalse);

    final history = await controller.getRecentClosedShifts(limit: 20);
    expect(history.length, 1);
    expect(history.first.tipoCorte, 'Z');
    expect(history.first.displayUserName, 'Administrador Principal');

    final syncEvents = await db.query(
      'sync_queue',
      where: "event_type = 'CORTE_CAJA_REGISTRADO'",
    );
    expect(syncEvents.length, 1);
  });

  test('Llamadas concurrentes a checkAndRunAutoCloseIfNeeded y closeShiftCorteZ generan solo 1 Corte Z', () async {
    final yesterdayUtc = DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String();
    await db.insert('cortes_caja', {
      'id': 'SHIFT-AUTO-RACE-1',
      'folio_corte': null,
      'usuario_id': 'usr-miguel',
      'monto_inicial': 300.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'X',
      'discrepancia': 0.0,
      'fecha_apertura': yesterdayUtc,
      'fecha_cierre': null,
      'estado': 'abierto',
      'cierre_automatico': 0,
    });
    await controller.checkActiveShift();
    expect(controller.hasActiveShift, isTrue);

    // Simular disparos simultáneos de initState + resumed + Timer + cierre manual
    final futures = <Future<dynamic>>[
      controller.checkAndRunAutoCloseIfNeeded(enabledOverride: true, cutoffHourOverride: 0),
      controller.checkAndRunAutoCloseIfNeeded(enabledOverride: true, cutoffHourOverride: 0),
      controller.checkAndRunAutoCloseIfNeeded(enabledOverride: true, cutoffHourOverride: 0),
      controller.closeShiftCorteZ(300.0),
    ];
    await Future.wait(futures);

    final history = await controller.getRecentClosedShifts(limit: 20);
    expect(history.length, 1);
    expect(history.first.id, 'SHIFT-AUTO-RACE-1');
    expect(history.first.displayUserName, 'Miguel Cerrajero');

    final syncEvents = await db.query(
      'sync_queue',
      where: "event_type = 'CORTE_CAJA_REGISTRADO'",
    );
    expect(syncEvents.length, 1);
  });

  test('Historial excluye anclas técnicas CORTE-FDB-* y limpia duplicados exactos en \$0.00', () async {
    final ts = DateTime.utc(2026, 12, 9, 16, 30, 0).toIso8601String();
    // 1. Anclas técnicas de migración Firebird (como en DatabaseSeeder)
    await db.insert('cortes_caja', {
      'id': 'CORTE-FDB-CAJA-1',
      'folio_corte': 1,
      'usuario_id': 'admin-001',
      'monto_inicial': 0.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'Z',
      'discrepancia': 0.0,
      'fecha_apertura': ts,
      'fecha_cierre': ts,
      'estado': 'cerrado',
      'cierre_automatico': 0,
    });
    await db.insert('cortes_caja', {
      'id': 'CORTE-FDB-ABONO',
      'folio_corte': 2,
      'usuario_id': 'admin-001',
      'monto_inicial': 0.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'Z',
      'discrepancia': 0.0,
      'fecha_apertura': ts,
      'fecha_cierre': ts,
      'estado': 'cerrado',
      'cierre_automatico': 0,
    });

    // 2. Dos filas duplicadas exactas en $0.00 generadas por bug previo
    for (final dupId in ['DUP-Z-1', 'DUP-Z-2']) {
      await db.insert('cortes_caja', {
        'id': dupId,
        'folio_corte': null,
        'usuario_id': 'admin-001',
        'monto_inicial': 0.0,
        'monto_ventas_efectivo': 0.0,
        'monto_ventas_tarjeta': 0.0,
        'monto_ventas_otros': 0.0,
        'monto_retiros': 0.0,
        'tipo_corte': 'Z',
        'discrepancia': 0.0,
        'fecha_apertura': ts,
        'fecha_cierre': ts,
        'estado': 'cerrado',
        'cierre_automatico': 0,
      });
    }

    final history = await controller.getRecentClosedShifts(limit: 20);
    // Solo debe quedar 1 único registro (DUP-Z-1); CORTE-FDB-* excluidos y DUP-Z-2 limpiado
    expect(history.length, 1);
    expect(history.first.id, 'DUP-Z-1');
    expect(history.first.displayUserName, 'Administrador Principal');

    // Confirmar que las anclas técnicas CORTE-FDB-* siguen intactas en tabla para FK históricas
    final fdbRows = await db.query('cortes_caja', where: "id LIKE 'CORTE-FDB-%'");
    expect(fdbRows.length, 2);
  });
  });

  group('ShiftCutDialog UI', () {
  testWidgets('ShiftCutDialog muestra nombre real del usuario en encabezado e Historial de Cortes', (tester) async {
    final ts = DateTime.utc(2026, 12, 9, 16, 30, 0);
    final activeShift = ShiftRecord(
      id: 'ACTIVE-SHIFT-1234',
      usuarioId: 'cajero-principal',
      montoInicial: 500.0,
      montoVentasEfectivo: 0.0,
      montoVentasTarjeta: 0.0,
      montoVentasOtros: 0.0,
      montoRetiros: 0.0,
      tipoCorte: 'X',
      discrepancia: 0.0,
      fechaApertura: ts,
      estado: 'abierto',
    );
    final closedShift = ShiftRecord(
      id: 'HIST-Z-1',
      folioCorte: 10,
      usuarioId: 'admin-001',
      usuarioNombre: 'Administrador Principal',
      montoInicial: 500.0,
      montoVentasEfectivo: 120.0,
      montoVentasTarjeta: 0.0,
      montoVentasOtros: 0.0,
      montoRetiros: 0.0,
      tipoCorte: 'Z',
      discrepancia: 0.0,
      fechaApertura: ts,
      fechaCierre: ts,
      estado: 'cerrado',
    );

    final uiController = ShiftController(
      shiftRepository: _FakeShiftDisplayRepo(activeShift: activeShift, closedShifts: [closedShift]),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShiftCutDialog(
            shiftController: uiController,
            currentUserName: 'Administrador Principal',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Encabezado debe mostrar el nombre real y nunca "cajero-principal"
    expect(find.textContaining('Cajero: Administrador Principal'), findsOneWidget);
    expect(find.textContaining('cajero-principal'), findsNothing);

    // Cambiar a pestaña Historial de Cortes
    await tester.ensureVisible(find.text('Historial de Cortes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historial de Cortes'));
    await tester.pumpAndSettle();

    expect(find.text('Corte Z • Administrador Principal'), findsOneWidget);
    expect(find.textContaining('admin-001'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  });
}

class _FakeShiftDisplayRepo extends ShiftRepository {
  final ShiftRecord? activeShift;
  final List<ShiftRecord> closedShifts;

  _FakeShiftDisplayRepo({required this.activeShift, required this.closedShifts});

  @override
  Future<ShiftRecord?> getActiveShift() async => activeShift;

  @override
  Future<ShiftSummary> generateCorteX(String shiftId) async => ShiftSummary(
        shiftId: shiftId,
        montoInicial: 500.0,
        ventasEfectivo: 0.0,
        ventasTarjeta: 0.0,
        ventasTransferencia: 0.0,
        totalVentas: 0.0,
        totalTickets: 0,
        totalEfectivoEsperado: 500.0,
      );

  @override
  Future<List<ShiftRecord>> getRecentClosedShifts({int limit = 20}) async => closedShifts;
}

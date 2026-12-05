import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/core/config/shift_auto_close_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';

Future<Database> _createInMemoryPosDb() async {
  return await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: (db, _) async {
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

  late Database db;
  late ShiftRepository shiftRepo;
  late ShiftController shiftCtrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      ShiftAutoCloseConfigService.keyEnabled: true,
      ShiftAutoCloseConfigService.keyCutoffHour: 0,
    });
    db = await _createInMemoryPosDb();
    DatabaseHelper.setTestDatabase(db);
    shiftRepo = ShiftRepository(dbHelper: DatabaseHelper.instance);
    shiftCtrl = ShiftController(shiftRepository: shiftRepo);
  });

  tearDown(() async {
    await db.close();
    DatabaseHelper.setTestDatabase(null);
  });

  test('1. Turno abierto de ayer se cierra automáticamente offline con discrepancia 0.0 y encola CORTE_CAJA_REGISTRADO', () async {
    final yesterdayOpen = DateTime(2026, 12, 4, 10, 0);
    final todayMorning = DateTime(2026, 12, 5, 8, 30);

    await db.insert('cortes_caja', {
      'id': 'SHIFT-YESTERDAY-01',
      'folio_corte': 1,
      'usuario_id': 'Cajero Turno',
      'monto_inicial': 500.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'X',
      'discrepancia': 0.0,
      'fecha_apertura': yesterdayOpen.toUtc().toIso8601String(),
      'fecha_cierre': null,
      'estado': 'abierto',
      'cierre_automatico': 0,
    });

    await db.insert('ventas', {
      'id': 'V-01',
      'corte_caja_id': 'SHIFT-YESTERDAY-01',
      'folio_ticket': 'TK-1001',
      'subtotal': 350.0,
      'total': 350.0,
      'pagos_desglose': jsonEncode([
        {'metodo': 'efectivo', 'monto': 350.0},
      ]),
      'fecha_venta': yesterdayOpen.add(const Duration(hours: 2)).toUtc().toIso8601String(),
      'estatus': 'completado',
    });

    final result = await shiftCtrl.checkAndRunAutoCloseIfNeeded(nowOverride: todayMorning);

    expect(result, isNotNull);
    expect(result!.closedShift.id, 'SHIFT-YESTERDAY-01');
    expect(result.closedShift.cierreAutomatico, isTrue);
    expect(result.closedShift.discrepancia, 0.0);
    expect(shiftCtrl.hasActiveShift, isFalse);

    // Verificar estado en SQLite
    final shiftRows = await db.query('cortes_caja', where: 'id = ?', whereArgs: ['SHIFT-YESTERDAY-01']);
    expect(shiftRows.length, 1);
    expect(shiftRows.first['estado'], 'cerrado');
    expect(shiftRows.first['tipo_corte'], 'Z');
    expect((shiftRows.first['discrepancia'] as num).toDouble(), 0.0);
    expect(shiftRows.first['cierre_automatico'], 1);
    expect((shiftRows.first['monto_ventas_efectivo'] as num).toDouble(), 350.0);

    // Verificar evento Outbox en sync_queue
    final queueRows = await db.query('sync_queue', where: "event_type = 'CORTE_CAJA_REGISTRADO'");
    expect(queueRows.length, 1);
    expect(queueRows.first['id'], 'SHIFT-YESTERDAY-01');
    expect(queueRows.first['sync_status'], 'pending');

    final payload = jsonDecode(queueRows.first['payload'] as String) as Map<String, dynamic>;
    expect(payload['cierre_automatico'], isTrue);
    expect(payload['tipo_corte'], 'Z');
    final totales = payload['totales'] as Map<String, dynamic>;
    expect((totales['efectivo_esperado'] as num).toDouble(), 850.0);
    expect((totales['efectivo_declarado'] as num).toDouble(), 850.0);
    expect((totales['discrepancia'] as num).toDouble(), 0.0);
  });

  test('2. Turno abierto del mismo día operativo NO se cierra prematuramente', () async {
    final todayOpen = DateTime(2026, 12, 5, 9, 0);
    final todayNight = DateTime(2026, 12, 5, 23, 55);

    await db.insert('cortes_caja', {
      'id': 'SHIFT-TODAY-01',
      'folio_corte': 2,
      'usuario_id': 'Cajero Hoy',
      'monto_inicial': 300.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'X',
      'discrepancia': 0.0,
      'fecha_apertura': todayOpen.toUtc().toIso8601String(),
      'fecha_cierre': null,
      'estado': 'abierto',
      'cierre_automatico': 0,
    });

    final result = await shiftCtrl.checkAndRunAutoCloseIfNeeded(nowOverride: todayNight);
    expect(result, isNull);

    final shiftRows = await db.query('cortes_caja', where: 'id = ?', whereArgs: ['SHIFT-TODAY-01']);
    expect(shiftRows.first['estado'], 'abierto');
    expect(shiftRows.first['cierre_automatico'], 0);

    final queueRows = await db.query('sync_queue', where: "event_type = 'CORTE_CAJA_REGISTRADO'");
    expect(queueRows, isEmpty);
  });

  test('3. Hora de corte de madrugada (02:00) respeta día operativo antes y después del corte', () async {
    await ShiftAutoCloseConfigService.save(enabled: true, cutoffHour: 2);

    final lateOpen = DateTime(2026, 12, 4, 22, 0);
    await db.insert('cortes_caja', {
      'id': 'SHIFT-LATE-01',
      'folio_corte': 3,
      'usuario_id': 'Turno Nocturno',
      'monto_inicial': 400.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'X',
      'discrepancia': 0.0,
      'fecha_apertura': lateOpen.toUtc().toIso8601String(),
      'fecha_cierre': null,
      'estado': 'abierto',
      'cierre_automatico': 0,
    });

    // A la 01:30 aún es el mismo día operativo (04/12) -> NO debe cerrar
    final beforeCutoff = await shiftCtrl.checkAndRunAutoCloseIfNeeded(
      nowOverride: DateTime(2026, 12, 5, 1, 30),
    );
    expect(beforeCutoff, isNull);

    // A las 02:05 ya cambió el día operativo (05/12) -> DEBE cerrar automáticamente
    final afterCutoff = await shiftCtrl.checkAndRunAutoCloseIfNeeded(
      nowOverride: DateTime(2026, 12, 5, 2, 5),
    );
    expect(afterCutoff, isNotNull);
    expect(afterCutoff!.closedShift.cierreAutomatico, isTrue);
    expect(afterCutoff.closedShift.discrepancia, 0.0);
  });

  test('4. Con autoCloseShiftEnabled = false NO se cierra automáticamente un turno de ayer', () async {
    await ShiftAutoCloseConfigService.save(enabled: false, cutoffHour: 0);

    await db.insert('cortes_caja', {
      'id': 'SHIFT-DISABLED-01',
      'folio_corte': 4,
      'usuario_id': 'Cajero',
      'monto_inicial': 200.0,
      'monto_ventas_efectivo': 0.0,
      'monto_ventas_tarjeta': 0.0,
      'monto_ventas_otros': 0.0,
      'monto_retiros': 0.0,
      'tipo_corte': 'X',
      'discrepancia': 0.0,
      'fecha_apertura': DateTime(2026, 12, 4, 10, 0).toUtc().toIso8601String(),
      'fecha_cierre': null,
      'estado': 'abierto',
      'cierre_automatico': 0,
    });

    final result = await shiftCtrl.checkAndRunAutoCloseIfNeeded(
      nowOverride: DateTime(2026, 12, 5, 10, 0),
    );
    expect(result, isNull);

    final shiftRows = await db.query('cortes_caja', where: 'id = ?', whereArgs: ['SHIFT-DISABLED-01']);
    expect(shiftRows.first['estado'], 'abierto');
  });

  testWidgets('5. ShiftCutDialog muestra etiqueta discreta "Automático" en Historial de Cortes sin overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final fakeHistoryCtrl = ShiftController(
      shiftRepository: _FakeShiftHistoryRepo([
        ShiftRecord(
          id: 'SHIFT-AUTO-UI-1',
          folioCorte: 5,
          usuarioId: 'Cajero Nocturno',
          montoInicial: 500.0,
          montoVentasEfectivo: 300.0,
          montoVentasTarjeta: 0.0,
          montoVentasOtros: 0.0,
          montoRetiros: 0.0,
          tipoCorte: 'Z',
          discrepancia: 0.0,
          fechaApertura: DateTime(2026, 12, 4, 9, 0),
          fechaCierre: DateTime(2026, 12, 5, 0, 1),
          estado: 'cerrado',
          cierreAutomatico: true,
        ),
      ]),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShiftCutDialog(shiftController: fakeHistoryCtrl),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Historial de Cortes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historial de Cortes'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('auto_close_badge_SHIFT-AUTO-UI-1')), findsOneWidget);
    expect(find.text('Automático'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FakeShiftHistoryRepo extends ShiftRepository {
  final List<ShiftRecord> closed;
  _FakeShiftHistoryRepo(this.closed);

  @override
  Future<ShiftRecord?> getActiveShift() async => null;

  @override
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async => const ShiftSummary(
        shiftId: 'DIA-2026-12-05',
        montoInicial: 0,
        ventasEfectivo: 0,
        ventasTarjeta: 0,
        ventasTransferencia: 0,
        totalVentas: 0,
        totalTickets: 0,
        totalEfectivoEsperado: 0,
      );

  @override
  Future<List<ShiftRecord>> getRecentClosedShifts({int limit = 20}) async => closed;
}

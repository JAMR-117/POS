import 'dart:convert';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../../core/config/shift_auto_close_config.dart';
import '../local/database_helper.dart';
import 'sales_repository.dart';

/// Modelo de datos para representar el estado de un turno en SQLite
class ShiftRecord {
  final String id;
  final int? folioCorte;
  final String usuarioId;
  final String? usuarioNombre;
  final double montoInicial;
  final double montoVentasEfectivo;
  final double montoVentasTarjeta;
  final double montoVentasOtros;
  final double montoRetiros;
  final String tipoCorte; // 'X' o 'Z'
  final double discrepancia;
  final DateTime fechaApertura;
  final DateTime? fechaCierre;
  final String estado; // 'abierto' o 'cerrado'
  final bool cierreAutomatico;

  const ShiftRecord({
    required this.id,
    this.folioCorte,
    required this.usuarioId,
    this.usuarioNombre,
    required this.montoInicial,
    required this.montoVentasEfectivo,
    required this.montoVentasTarjeta,
    required this.montoVentasOtros,
    required this.montoRetiros,
    required this.tipoCorte,
    required this.discrepancia,
    required this.fechaApertura,
    this.fechaCierre,
    required this.estado,
    this.cierreAutomatico = false,
  });

  /// Nombre legible del usuario/cajero para UI e historial de cortes.
  String get displayUserName => formatUserDisplayName(usuarioId, resolvedName: usuarioNombre);

  static String formatUserDisplayName(String rawUsuarioId, {String? resolvedName}) {
    final cleanResolved = resolvedName?.trim() ?? '';
    if (cleanResolved.isNotEmpty) return cleanResolved;
    final raw = rawUsuarioId.trim();
    switch (raw.toLowerCase()) {
      case 'admin-001':
        return 'Administrador Principal';
      case 'cajero-001':
        return 'Caja 1';
      case 'cajero-principal':
      case '':
        return 'Cajero Principal';
      default:
        return raw;
    }
  }

  factory ShiftRecord.fromMap(Map<String, dynamic> map) {
    final rawAuto = map['cierre_automatico'];
    final isAuto = rawAuto == 1 || rawAuto == true;
    return ShiftRecord(
      id: map['id'] as String,
      folioCorte: map['folio_corte'] as int?,
      usuarioId: map['usuario_id'] as String,
      usuarioNombre: map['usuario_nombre'] as String?,
      montoInicial: (map['monto_inicial'] as num).toDouble(),
      montoVentasEfectivo: (map['monto_ventas_efectivo'] as num).toDouble(),
      montoVentasTarjeta: (map['monto_ventas_tarjeta'] as num).toDouble(),
      montoVentasOtros: (map['monto_ventas_otros'] as num).toDouble(),
      montoRetiros: (map['monto_retiros'] as num).toDouble(),
      tipoCorte: map['tipo_corte'] as String,
      discrepancia: (map['discrepancia'] as num).toDouble(),
      fechaApertura: DateTime.parse(map['fecha_apertura'] as String),
      fechaCierre: map['fecha_cierre'] != null ? DateTime.parse(map['fecha_cierre'] as String) : null,
      estado: map['estado'] as String,
      cierreAutomatico: isAuto,
    );
  }
}

/// Resultado de un cierre automático de turno por cambio de día operativo.
class AutoCloseShiftResult {
  final ShiftRecord closedShift;
  final ShiftSummary summary;
  final DateTime closedAt;

  const AutoCloseShiftResult({
    required this.closedShift,
    required this.summary,
    required this.closedAt,
  });
}

/// Consolidado analítico de cobros dentro de la ventana de tiempo del turno
class ShiftSummary {
  final String shiftId;
  final double montoInicial;
  final double ventasEfectivo;
  final double ventasTarjeta;
  final double ventasTransferencia;
  final double totalVentas;
  final int totalTickets;
  final double totalEfectivoEsperado; // Fondo inicial + Ventas Efectivo + Entradas - Salidas
  final double entradasEfectivo;
  final double salidasEfectivo;
  final double gananciaEstimada;
  final Map<String, double> ventasPorDepartamento;

  const ShiftSummary({
    required this.shiftId,
    required this.montoInicial,
    required this.ventasEfectivo,
    required this.ventasTarjeta,
    required this.ventasTransferencia,
    required this.totalVentas,
    required this.totalTickets,
    required this.totalEfectivoEsperado,
    this.entradasEfectivo = 0.0,
    this.salidasEfectivo = 0.0,
    this.gananciaEstimada = 0.0,
    this.ventasPorDepartamento = const {},
  });

  bool get isConsolidatedDay => shiftId.startsWith('DIA-');
}

class ShiftRepository {
  final DatabaseHelper _dbHelper;
  bool _isOpeningShift = false;
  bool _isClosingShift = false;
  bool _isCheckingAutoClose = false;

  ShiftRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  /// Carga un mapa seguro de usuario_id -> nombre legible (si la tabla usuarios existe).
  Future<Map<String, String>> _loadUserDisplayNames(Database db) async {
    final Map<String, String> names = {};
    try {
      final rows = await db.query('usuarios', columns: ['id', 'nombre']);
      for (final r in rows) {
        final id = (r['id'] as String?)?.trim() ?? '';
        final nombre = (r['nombre'] as String?)?.trim() ?? '';
        if (id.isNotEmpty && nombre.isNotEmpty) {
          names[id] = nombre;
        }
      }
    } catch (_) {
      // En bases mínimas de pruebas unitarias la tabla usuarios puede no existir.
    }
    return names;
  }

  /// Obtiene el turno activo si existe
  Future<ShiftRecord?> getActiveShift() async {
    final db = await _dbHelper.database;
    final results = await db.query(
      'cortes_caja',
      where: "estado = 'abierto'",
      orderBy: 'fecha_apertura DESC',
      limit: 1,
    );

    if (results.isNotEmpty) {
      final userNames = await _loadUserDisplayNames(db);
      final row = Map<String, dynamic>.from(results.first);
      final uid = row['usuario_id'] as String? ?? '';
      if (userNames.containsKey(uid)) {
        row['usuario_nombre'] = userNames[uid];
      }
      return ShiftRecord.fromMap(row);
    }
    return null;
  }

  /// Registra la apertura de caja e inserta el evento inicial en Outbox
  Future<ShiftRecord> openShift({
    required String usuarioId,
    required double montoInicial,
  }) async {
    if (_isOpeningShift) {
      throw Exception('Ya existe una apertura de turno en proceso.');
    }
    _isOpeningShift = true;
    try {
      final db = await _dbHelper.database;
      final shiftId = _generateUUID();
      final nowIso = DateTime.now().toUtc().toIso8601String();

      final active = await getActiveShift();
      if (active != null) {
        throw Exception('Ya existe un turno abierto (${active.id}). Debe cerrarlo antes de iniciar otro.');
      }

      final userNames = await _loadUserDisplayNames(db);
      final resolvedName = userNames[usuarioId];

      final newShift = ShiftRecord(
        id: shiftId,
        usuarioId: usuarioId,
        usuarioNombre: resolvedName,
        montoInicial: _roundTo2(montoInicial),
        montoVentasEfectivo: 0.0,
        montoVentasTarjeta: 0.0,
        montoVentasOtros: 0.0,
        montoRetiros: 0.0,
        tipoCorte: 'X',
        discrepancia: 0.0,
        fechaApertura: DateTime.parse(nowIso),
        estado: 'abierto',
      );

      await db.transaction((txn) async {
        await txn.insert(
          'cortes_caja',
          {
            'id': newShift.id,
            'folio_corte': null,
            'usuario_id': newShift.usuarioId,
            'monto_inicial': newShift.montoInicial,
            'monto_ventas_efectivo': 0.0,
            'monto_ventas_tarjeta': 0.0,
            'monto_ventas_otros': 0.0,
            'monto_retiros': 0.0,
            'tipo_corte': 'X',
            'discrepancia': 0.0,
            'fecha_apertura': nowIso,
            'fecha_cierre': null,
            'estado': 'abierto',
          },
          conflictAlgorithm: ConflictAlgorithm.abort,
        );

        final outboxPayload = jsonEncode({
          'corte_caja_id': newShift.id,
          'usuario_id': newShift.usuarioId,
          'monto_inicial': newShift.montoInicial,
          'fecha_apertura': nowIso,
        });

        await txn.insert(
          'sync_queue',
          {
            'id': _generateUUID(),
            'event_type': 'TURNO_ABIERTO',
            'payload': outboxPayload,
            'sync_status': 'pending',
            'retry_count': 0,
            'error_code': null,
            'created_at': nowIso,
            'synced_at': null,
          },
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      });

      return newShift;
    } finally {
      _isOpeningShift = false;
    }
  }

  /// Calcula en memoria/SQLite las ventas del turno leyendo pagos_desglose
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    final db = await _dbHelper.database;

    final shiftRows = await db.query(
      'cortes_caja',
      where: 'id = ?',
      whereArgs: [shiftId],
      limit: 1,
    );

    if (shiftRows.isEmpty) {
      throw Exception('El turno $shiftId no fue encontrado.');
    }

    final shift = ShiftRecord.fromMap(shiftRows.first);

    // Consulta de todas las ventas no canceladas del corte
    final salesRows = await db.query(
      'ventas',
      columns: ['total', 'pagos_desglose'],
      where: "corte_caja_id = ? AND estatus != 'cancelado'",
      whereArgs: [shiftId],
    );

    double sumEfectivo = 0.0;
    double sumTarjeta = 0.0;
    double sumTransferencia = 0.0;
    double sumTotal = 0.0;

    for (final row in salesRows) {
      final t = (row['total'] as num?)?.toDouble() ?? 0.0;
      sumTotal += t;
      final rawDesglose = row['pagos_desglose'];

      if (rawDesglose != null && rawDesglose is String && rawDesglose.trim().isNotEmpty) {
        try {
          final List<dynamic> payments = jsonDecode(rawDesglose);
          for (final p in payments) {
            final method = ((p['metodo'] ?? '') as String).toLowerCase();
            final amount = (p['monto'] as num?)?.toDouble() ?? 0.0;

            if (method.contains('efectivo')) {
              sumEfectivo += amount;
            } else if (method.contains('tarjeta')) {
              sumTarjeta += amount;
            } else {
              sumTransferencia += amount;
            }
          }
        } catch (_) {
          sumEfectivo += t;
        }
      } else {
        sumEfectivo += t;
      }
    }

    // Abonos a crédito cobrados durante este turno
    double abonosEfectivo = 0.0;
    try {
      final abonosRows = await db.rawQuery(
        'SELECT COALESCE(SUM(monto), 0.0) as total_abonos FROM abonos_credito WHERE corte_caja_id = ?',
        [shiftId],
      );
      if (abonosRows.isNotEmpty) {
        abonosEfectivo = (abonosRows.first['total_abonos'] as num?)?.toDouble() ?? 0.0;
      }
    } catch (_) {}

    // Movimientos de entrada / salida de caja
    final movRows = await db.query(
      'movimientos_caja',
      where: 'corte_caja_id = ?',
      whereArgs: [shiftId],
    );
    double entradas = 0.0;
    double salidas = 0.0;
    for (final m in movRows) {
      final tipo = m['tipo'] as String;
      final monto = (m['monto'] as num?)?.toDouble() ?? 0.0;
      if (tipo == 'entrada') {
        entradas += monto;
      } else {
        salidas += monto;
      }
    }

    // Desglose de ventas por departamento y cálculo de costo/ganancia con LEFT JOIN
    final deptoRows = await db.rawQuery('''
      SELECT COALESCE(p.departamento, 'General') as depto,
             COALESCE(SUM(dv.total_linea), 0.0) as total_depto,
             COALESCE(SUM(dv.cantidad * dv.costo_historico), 0.0) as costo_depto
      FROM detalles_venta dv
      LEFT JOIN productos p ON dv.producto_id = p.id
      JOIN ventas v ON dv.venta_id = v.id
      WHERE v.corte_caja_id = ? AND v.estatus != 'cancelado'
      GROUP BY COALESCE(p.departamento, 'General')
    ''', [shiftId]);

    final Map<String, double> deptoMap = {};
    double totalCostos = 0.0;
    for (final r in deptoRows) {
      final String d = r['depto'] as String;
      final double totalD = (r['total_depto'] as num?)?.toDouble() ?? 0.0;
      final double costoD = (r['costo_depto'] as num?)?.toDouble() ?? 0.0;
      deptoMap[d] = _roundTo2(totalD);
      totalCostos += costoD;
    }

    final double ganancia = _roundTo2(sumTotal - totalCostos);
    final double retirosTotales = shift.montoRetiros > 0 ? shift.montoRetiros : salidas;
    final double esperadoEnCaja = shift.montoInicial + sumEfectivo + abonosEfectivo + entradas - retirosTotales;

    return ShiftSummary(
      shiftId: shiftId,
      montoInicial: shift.montoInicial,
      ventasEfectivo: _roundTo2(sumEfectivo),
      ventasTarjeta: _roundTo2(sumTarjeta),
      ventasTransferencia: _roundTo2(sumTransferencia),
      totalVentas: _roundTo2(sumTotal),
      totalTickets: salesRows.length,
      totalEfectivoEsperado: _roundTo2(esperadoEnCaja),
      entradasEfectivo: _roundTo2(entradas),
      salidasEfectivo: _roundTo2(retirosTotales),
      gananciaEstimada: ganancia,
      ventasPorDepartamento: deptoMap,
    );
  }

  /// Retorna el reporte acumulado del turno en curso (Corte X) sin cerrar la sesión
  Future<ShiftSummary> generateCorteX(String shiftId) async {
    return await getShiftSummary(shiftId);
  }

  /// Consulta el consolidado global de ventas del dia actual (util para Administradores
  /// o cuando no existe un turno individual de cajero abierto).
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async {
    final db = await _dbHelper.database;
    final now = DateTime.now();
    final todayStr = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final whereClause = usuarioId != null
        ? "(DATE(fecha_venta, 'localtime') = DATE('now', 'localtime') OR fecha_venta LIKE '$todayStr%') AND estatus != 'cancelado' AND usuario_id = ?"
        : "(DATE(fecha_venta, 'localtime') = DATE('now', 'localtime') OR fecha_venta LIKE '$todayStr%') AND estatus != 'cancelado'";
    final whereArgs = usuarioId != null ? [usuarioId] : null;

    final salesRows = await db.query(
      'ventas',
      columns: ['total', 'pagos_desglose'],
      where: whereClause,
      whereArgs: whereArgs,
    );

    double sumEfectivo = 0.0;
    double sumTarjeta = 0.0;
    double sumTransferencia = 0.0;
    double sumTotal = 0.0;

    for (final row in salesRows) {
      final t = (row['total'] as num?)?.toDouble() ?? 0.0;
      sumTotal += t;
      final rawDesglose = row['pagos_desglose'];

      if (rawDesglose != null && rawDesglose is String && rawDesglose.trim().isNotEmpty) {
        try {
          final List<dynamic> payments = jsonDecode(rawDesglose);
          for (final p in payments) {
            final method = ((p['metodo'] ?? '') as String).toLowerCase();
            final amount = (p['monto'] as num?)?.toDouble() ?? 0.0;

            if (method.contains('efectivo')) {
              sumEfectivo += amount;
            } else if (method.contains('tarjeta')) {
              sumTarjeta += amount;
            } else {
              sumTransferencia += amount;
            }
          }
        } catch (_) {
          sumEfectivo += t;
        }
      } else {
        sumEfectivo += t;
      }
    }

    // Abonos del dia
    double abonosEfectivo = 0.0;
    try {
      final abonosRows = await db.rawQuery(
        "SELECT COALESCE(SUM(monto), 0.0) as total_abonos FROM abonos_credito WHERE (DATE(fecha_abono, 'localtime') = DATE('now', 'localtime') OR fecha_abono LIKE '$todayStr%')",
      );
      if (abonosRows.isNotEmpty) {
        abonosEfectivo = (abonosRows.first['total_abonos'] as num?)?.toDouble() ?? 0.0;
      }
    } catch (_) {}

    // Movimientos del dia
    double entradas = 0.0;
    double salidas = 0.0;
    try {
      final movRows = await db.rawQuery(
        "SELECT tipo, COALESCE(SUM(monto), 0.0) as total_monto FROM movimientos_caja WHERE (DATE(fecha_movimiento, 'localtime') = DATE('now', 'localtime') OR fecha_movimiento LIKE '$todayStr%') GROUP BY tipo",
      );
      for (final m in movRows) {
        final tipo = m['tipo'] as String;
        final monto = (m['total_monto'] as num?)?.toDouble() ?? 0.0;
        if (tipo == 'entrada') {
          entradas += monto;
        } else {
          salidas += monto;
        }
      }
    } catch (_) {}

    // Desglose de departamentos del dia
    final deptoRows = await db.rawQuery('''
      SELECT COALESCE(p.departamento, 'General') as depto,
             COALESCE(SUM(dv.total_linea), 0.0) as total_depto,
             COALESCE(SUM(dv.cantidad * dv.costo_historico), 0.0) as costo_depto
      FROM detalles_venta dv
      LEFT JOIN productos p ON dv.producto_id = p.id
      JOIN ventas v ON dv.venta_id = v.id
      WHERE (DATE(v.fecha_venta, 'localtime') = DATE('now', 'localtime') OR v.fecha_venta LIKE '$todayStr%') AND v.estatus != 'cancelado'
      GROUP BY COALESCE(p.departamento, 'General')
    ''');

    final Map<String, double> deptoMap = {};
    double totalCostos = 0.0;
    for (final r in deptoRows) {
      final String d = r['depto'] as String;
      final double totalD = (r['total_depto'] as num?)?.toDouble() ?? 0.0;
      final double costoD = (r['costo_depto'] as num?)?.toDouble() ?? 0.0;
      deptoMap[d] = _roundTo2(totalD);
      totalCostos += costoD;
    }

    final double ganancia = _roundTo2(sumTotal - totalCostos);
    final double retirosTotales = salidas;
    final double esperadoEnCaja = sumEfectivo + abonosEfectivo + entradas - retirosTotales;

    return ShiftSummary(
      shiftId: 'DIA-$todayStr',
      montoInicial: 0.0,
      ventasEfectivo: _roundTo2(sumEfectivo),
      ventasTarjeta: _roundTo2(sumTarjeta),
      ventasTransferencia: _roundTo2(sumTransferencia),
      totalVentas: _roundTo2(sumTotal),
      totalTickets: salesRows.length,
      totalEfectivoEsperado: _roundTo2(esperadoEnCaja),
      entradasEfectivo: _roundTo2(entradas),
      salidasEfectivo: _roundTo2(retirosTotales),
      gananciaEstimada: ganancia,
      ventasPorDepartamento: deptoMap,
    );
  }

  Future<void> _ensureAutoCloseColumn(Database db) async {
    try {
      final cols = await db.rawQuery('PRAGMA table_info(cortes_caja);');
      final names = cols.map((c) => c['name'] as String).toSet();
      if (!names.contains('cierre_automatico')) {
        await db.execute("ALTER TABLE cortes_caja ADD COLUMN cierre_automatico INTEGER NOT NULL DEFAULT 0;");
      }
    } catch (_) {}
  }

  /// Limpia de forma segura filas duplicadas exactas en `cortes_caja` con la misma
  /// fecha_apertura, fecha_cierre, usuario_id y montos en $0.00 (sin tocar anclas
  /// históricas `CORTE-FDB-%` ni cortes referenciados en ventas/movimientos/abonos).
  Future<int> cleanupDuplicateZeroClosedShifts() async {
    final db = await _dbHelper.database;
    return _cleanupDuplicateZeroClosedShifts(db);
  }

  Future<int> _cleanupDuplicateZeroClosedShifts(Database db) async {
    int deleted = 0;
    try {
      final rows = await db.rawQuery('''
        SELECT id, usuario_id, tipo_corte, fecha_apertura, fecha_cierre
        FROM cortes_caja
        WHERE estado = 'cerrado'
          AND id NOT LIKE 'CORTE-FDB-%'
          AND COALESCE(monto_ventas_efectivo, 0.0) = 0.0
          AND COALESCE(monto_ventas_tarjeta, 0.0) = 0.0
          AND COALESCE(monto_ventas_otros, 0.0) = 0.0
          AND COALESCE(discrepancia, 0.0) = 0.0
        ORDER BY rowid ASC
      ''');

      final Set<String> seenKeys = {};
      for (final r in rows) {
        final id = r['id'] as String;
        final key =
            '${r['usuario_id']}|${r['tipo_corte']}|${r['fecha_apertura']}|${r['fecha_cierre'] ?? ''}';
        if (seenKeys.contains(key)) {
          // Verificar que el duplicado no tenga ventas, movimientos ni abonos referenciados (FK RESTRICT)
          final vCount = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM ventas WHERE corte_caja_id = ?',
                [id],
              )) ??
              0;
          final mCount = Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM movimientos_caja WHERE corte_caja_id = ?',
                [id],
              )) ??
              0;
          int aCount = 0;
          try {
            aCount = Sqflite.firstIntValue(await db.rawQuery(
                  'SELECT COUNT(*) FROM abonos_credito WHERE corte_caja_id = ?',
                  [id],
                )) ??
                0;
          } catch (_) {}

          if (vCount == 0 && mCount == 0 && aCount == 0) {
            deleted += await db.delete('cortes_caja', where: 'id = ?', whereArgs: [id]);
          }
        } else {
          seenKeys.add(key);
        }
      }
    } catch (_) {}
    return deleted;
  }

  /// Lista los cortes de caja cerrados más recientes (para historial / detalle de cortes),
  /// excluyendo anclas técnicas de migración (`CORTE-FDB-%`), deduplicando por `id` en SQL
  /// y en memoria, y resolviendo el nombre legible del usuario/cajero.
  Future<List<ShiftRecord>> getRecentClosedShifts({int limit = 20}) async {
    final db = await _dbHelper.database;
    await _ensureAutoCloseColumn(db);
    await _cleanupDuplicateZeroClosedShifts(db);

    final userNames = await _loadUserDisplayNames(db);
    final rows = await db.rawQuery('''
      SELECT DISTINCT c.*
      FROM cortes_caja c
      WHERE c.estado = 'cerrado'
        AND c.id NOT LIKE 'CORTE-FDB-%'
      GROUP BY c.id
      ORDER BY c.fecha_cierre DESC, c.fecha_apertura DESC
      LIMIT ?
    ''', [limit]);

    final Set<String> seenIds = {};
    final List<ShiftRecord> deduped = [];
    for (final raw in rows) {
      final id = raw['id'] as String? ?? '';
      if (id.isEmpty || !seenIds.add(id)) continue;
      final row = Map<String, dynamic>.from(raw);
      final uid = row['usuario_id'] as String? ?? '';
      if (userNames.containsKey(uid)) {
        row['usuario_nombre'] = userNames[uid];
      }
      deduped.add(ShiftRecord.fromMap(row));
    }
    return deduped;
  }

  /// Motor Offline-First de Cierre Automático por cambio de día operativo.
  /// Si existe un turno con estado='abierto' cuya fecha_apertura (en hora local)
  /// pertenece a un día operativo anterior al actual (según la hora de corte configurada),
  /// ejecuta el cierre atómico Corte Z en teórico (discrepancia 0.0) y encola
  /// CORTE_CAJA_REGISTRADO con "cierre_automatico": true en sync_queue.
  Future<AutoCloseShiftResult?> checkAndRunAutoCloseIfNeeded({
    DateTime? nowOverride,
    bool? enabledOverride,
    int? cutoffHourOverride,
  }) async {
    if (_isCheckingAutoClose || _isClosingShift) return null;
    _isCheckingAutoClose = true;
    try {
      final settings = await ShiftAutoCloseConfigService.load();
      final isEnabled = enabledOverride ?? settings.enabled;
      final cutoffHour = (cutoffHourOverride ?? settings.cutoffHour).clamp(0, 23);

      if (!isEnabled) return null;

      final activeShift = await getActiveShift();
      if (activeShift == null) return null;

      final nowLocal = (nowOverride ?? DateTime.now()).toLocal();
      final openLocal = activeShift.fechaApertura.toLocal();

      final openOperationalDay = ShiftAutoCloseConfigService.operationalDayFor(openLocal, cutoffHour);
      final currentOperationalDay = ShiftAutoCloseConfigService.operationalDayFor(nowLocal, cutoffHour);

      if (!openOperationalDay.isBefore(currentOperationalDay)) {
        return null;
      }

      final summary = await getShiftSummary(activeShift.id);
      await _closeShiftCorteZInternal(
        shiftId: activeShift.id,
        efectivoContado: summary.totalEfectivoEsperado,
        cierreAutomatico: true,
        closedAtOverride: nowLocal.toUtc(),
      );

      final closedShift = ShiftRecord(
        id: activeShift.id,
        folioCorte: activeShift.folioCorte,
        usuarioId: activeShift.usuarioId,
        usuarioNombre: activeShift.usuarioNombre,
        montoInicial: activeShift.montoInicial,
        montoVentasEfectivo: summary.ventasEfectivo,
        montoVentasTarjeta: summary.ventasTarjeta,
        montoVentasOtros: summary.ventasTransferencia,
        montoRetiros: activeShift.montoRetiros,
        tipoCorte: 'Z',
        discrepancia: 0.0,
        fechaApertura: activeShift.fechaApertura,
        fechaCierre: nowLocal.toUtc(),
        estado: 'cerrado',
        cierreAutomatico: true,
      );

      return AutoCloseShiftResult(
        closedShift: closedShift,
        summary: summary,
        closedAt: nowLocal,
      );
    } finally {
      _isCheckingAutoClose = false;
    }
  }

  /// Cierre atómico del turno (Corte Z) y generación del evento Outbox
  Future<void> closeShiftCorteZ({
    required String shiftId,
    required double efectivoContado,
  }) async {
    if (_isClosingShift || _isCheckingAutoClose) {
      throw Exception('Ya existe un cierre de turno en proceso.');
    }
    _isClosingShift = true;
    try {
      await _closeShiftCorteZInternal(
        shiftId: shiftId,
        efectivoContado: efectivoContado,
        cierreAutomatico: false,
      );
    } finally {
      _isClosingShift = false;
    }
  }

  Future<void> _closeShiftCorteZInternal({
    required String shiftId,
    required double efectivoContado,
    bool cierreAutomatico = false,
    DateTime? closedAtOverride,
  }) async {
    final db = await _dbHelper.database;
    await _ensureAutoCloseColumn(db);
    final summary = await getShiftSummary(shiftId);
    final nowIso = (closedAtOverride ?? DateTime.now().toUtc()).toUtc().toIso8601String();

    // En cierre automático se declara el teórico exacto para evitar falsos faltantes (discrepancia = 0.0)
    final double efectivoDeclarado = cierreAutomatico
        ? _roundTo2(summary.totalEfectivoEsperado)
        : _roundTo2(efectivoContado);
    final double discrepancia = cierreAutomatico
        ? 0.0
        : _roundTo2(efectivoContado - summary.totalEfectivoEsperado);

    await db.transaction((txn) async {
      // 1. Congelar estado del turno a 'cerrado'
      final updated = await txn.update(
        'cortes_caja',
        {
          'monto_ventas_efectivo': summary.ventasEfectivo,
          'monto_ventas_tarjeta': summary.ventasTarjeta,
          'monto_ventas_otros': summary.ventasTransferencia,
          'tipo_corte': 'Z',
          'discrepancia': discrepancia,
          'fecha_cierre': nowIso,
          'estado': 'cerrado',
          'cierre_automatico': cierreAutomatico ? 1 : 0,
        },
        where: "id = ? AND estado = 'abierto'",
        whereArgs: [shiftId],
      );

      if (updated == 0) {
        throw Exception('El turno ya se encuentra cerrado o no existe.');
      }

      // 2. Empaquetar payload contable
      final outboxPayload = jsonEncode({
        'corte_caja_id': shiftId,
        'tipo_corte': 'Z',
        'cierre_automatico': cierreAutomatico,
        'totales': {
          'monto_inicial': summary.montoInicial,
          'ventas_efectivo': summary.ventasEfectivo,
          'ventas_tarjeta': summary.ventasTarjeta,
          'ventas_otros': summary.ventasTransferencia,
          'total_ventas': summary.totalVentas,
          'total_tickets': summary.totalTickets,
          'efectivo_esperado': summary.totalEfectivoEsperado,
          'efectivo_declarado': efectivoDeclarado,
          'discrepancia': discrepancia,
        },
        'fecha_cierre': nowIso,
      });

      // 3. Encolar evento para el SyncWorker
      await txn.insert(
        'sync_queue',
        {
          'id': shiftId, // Idempotencia amarrada al ID del turno
          'event_type': 'CORTE_CAJA_REGISTRADO',
          'payload': outboxPayload,
          'sync_status': 'pending',
          'retry_count': 0,
          'error_code': null,
          'created_at': nowIso,
          'synced_at': null,
        },
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    });
    SalesRepository.notifyHistoryChanged();
  }

  /// Registra una entrada o salida de efectivo, actualiza el corte y genera el evento Outbox
  Future<void> registerCashMovement({
    required String shiftId,
    required String tipo, // 'entrada' o 'salida'
    required double monto,
    required String concepto,
  }) async {
    final db = await _dbHelper.database;
    final isoNow = DateTime.now().toUtc().toIso8601String();
    final movementId = _generateUUID();

    await db.transaction((txn) async {
      // 0. Validación de Integridad de Caja
      if (monto <= 0) {
        throw Exception('El monto del movimiento debe ser estrictamente mayor a 0.');
      }
      if (concepto.trim().length < 3) {
        throw Exception('El concepto debe contener al menos 3 caracteres reales.');
      }

      if (tipo == 'salida') {
        // Consultar fondo inicial del turno activo
        final shiftRows = await txn.query('cortes_caja', where: 'id = ?', whereArgs: [shiftId]);
        if (shiftRows.isEmpty) throw Exception('No se encontró el turno activo para registrar el movimiento.');
        final double montoInicial = (shiftRows.first['monto_inicial'] as num?)?.toDouble() ?? 0.0;

        // Sumar ventas en efectivo
        final salesRows = await txn.query('ventas', where: "corte_caja_id = ? AND estatus != 'cancelado'", whereArgs: [shiftId]);
        double ventasEfectivo = 0.0;
        for (final s in salesRows) {
          final desglose = s['pagos_desglose'] as String? ?? '{}';
          try {
            final pMap = jsonDecode(desglose) as Map<String, dynamic>;
            ventasEfectivo += (pMap['efectivo'] as num?)?.toDouble() ?? 0.0;
          } catch (_) {}
        }

        // Sumar entradas y salidas previas
        final movRows = await txn.query('movimientos_caja', where: 'corte_caja_id = ?', whereArgs: [shiftId]);
        double entradas = 0.0;
        double salidas = 0.0;
        for (final m in movRows) {
          final t = m['tipo'] as String;
          final amt = (m['monto'] as num).toDouble();
          if (t == 'entrada') {
            entradas += amt;
          } else {
            salidas += amt;
          }
        }

        final double efectivoDisponibleEnCaja = montoInicial + ventasEfectivo + entradas - salidas;
        if (monto > efectivoDisponibleEnCaja + 0.001) {
          throw Exception('Fondos insuficientes en caja: El monto de salida (\$${monto.toStringAsFixed(2)}) no puede exceder el efectivo disponible (\$${efectivoDisponibleEnCaja.toStringAsFixed(2)}).');
        }
      }

      // 1. Insertar el movimiento histórico
      await txn.insert('movimientos_caja', {
        'id': movementId,
        'corte_caja_id': shiftId,
        'tipo': tipo,
        'monto': monto,
        'concepto': concepto,
        'fecha': isoNow,
      });

      // 2. Actualizar el acumulado en cortes_caja
      // Salidas suman a monto_retiros, Entradas restan a monto_retiros.
      final double signo = tipo == 'salida' ? 1.0 : -1.0;
      
      final updated = await txn.rawUpdate('''
        UPDATE cortes_caja 
        SET monto_retiros = monto_retiros + ? 
        WHERE id = ?
      ''', [monto * signo, shiftId]);
      
      if (updated == 0) {
        throw Exception('No se encontró el turno activo para registrar el movimiento.');
      }

      // 3. Patrón Outbox: Generar evento de sincronización
      final payload = jsonEncode({
        'movimiento_id': movementId,
        'corte_caja_id': shiftId,
        'tipo': tipo,
        'monto': monto,
        'concepto': concepto,
        'fecha': isoNow,
      });

      await txn.insert('sync_queue', {
        'id': movementId, // Idempotencia
        'event_type': 'MOVIMIENTO_CAJA',
        'payload': payload,
        'sync_status': 'pending',
        'retry_count': 0,
        'created_at': isoNow,
      });
    });
    SalesRepository.notifyHistoryChanged();
  }

  double _roundTo2(double val) {
    return (val * 100).roundToDouble() / 100;
  }

  String _generateUUID() {
    final random = Random.secure();
    final values = List<int>.generate(16, (i) => random.nextInt(256));
    values[6] = (values[6] & 0x0f) | 0x40;
    values[8] = (values[8] & 0x3f) | 0x80;
    return values.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
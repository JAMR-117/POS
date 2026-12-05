import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';

Future<Database> _openPosFileDb(String dbPath) async {
  return await databaseFactoryFfi.openDatabase(
    dbPath,
    options: OpenDatabaseOptions(
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON;');
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE cortes_caja (
            id TEXT PRIMARY KEY NOT NULL,
            usuario_id TEXT NOT NULL,
            monto_inicial REAL NOT NULL DEFAULT 0.0,
            monto_ventas_efectivo REAL NOT NULL DEFAULT 0.0,
            monto_ventas_tarjeta REAL NOT NULL DEFAULT 0.0,
            monto_ventas_otros REAL NOT NULL DEFAULT 0.0,
            monto_retiros REAL NOT NULL DEFAULT 0.0,
            tipo_corte TEXT NOT NULL DEFAULT 'X',
            discrepancia REAL DEFAULT 0.0,
            fecha_apertura TEXT NOT NULL,
            fecha_cierre TEXT,
            estado TEXT NOT NULL DEFAULT 'abierto',
            cierre_automatico INTEGER NOT NULL DEFAULT 0
          );
        ''');
        await db.execute('''
          CREATE TABLE productos (
            id TEXT PRIMARY KEY NOT NULL,
            codigo_barras TEXT,
            sku TEXT,
            nombre TEXT NOT NULL,
            descripcion TEXT NOT NULL,
            marca TEXT,
            codigo_equivalencia TEXT,
            ubicacion TEXT,
            precio_compra REAL NOT NULL DEFAULT 0.0,
            precio_venta REAL NOT NULL DEFAULT 0.0,
            precio_cerrajero REAL,
            precio_taller REAL,
            porcentaje_impuesto REAL NOT NULL DEFAULT 0.0,
            departamento TEXT DEFAULT 'Residencial',
            departamentos_aplicables TEXT DEFAULT 'Todos',
            stock_actual REAL NOT NULL DEFAULT 0.0,
            stock_minimo REAL NOT NULL DEFAULT 5.0,
            es_a_granel INTEGER NOT NULL DEFAULT 0,
            cantidad_mayoreo REAL,
            precio_mayoreo REAL,
            es_servicio INTEGER NOT NULL DEFAULT 0,
            insumo_vinculado_id TEXT,
            cantidad_insumo REAL NOT NULL DEFAULT 1.0,
            ventas_ultimos_30dias REAL NOT NULL DEFAULT 0.0,
            total_unidades_vendidas REAL NOT NULL DEFAULT 0.0,
            ultima_venta_at TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE clientes (
            id TEXT PRIMARY KEY NOT NULL,
            nombre TEXT NOT NULL,
            telefono TEXT,
            correo TEXT,
            direccion TEXT,
            limite_credito REAL NOT NULL DEFAULT 0.0,
            saldo_deudor REAL NOT NULL DEFAULT 0.0,
            created_at TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE ventas (
            id TEXT PRIMARY KEY NOT NULL,
            corte_caja_id TEXT NOT NULL,
            cliente_id TEXT DEFAULT 'PUBLICO-GRAL',
            cliente_nombre TEXT DEFAULT 'Público en General',
            folio_ticket TEXT NOT NULL,
            subtotal REAL NOT NULL DEFAULT 0.0,
            descuento_total REAL NOT NULL DEFAULT 0.0,
            impuestos_total REAL NOT NULL DEFAULT 0.0,
            total REAL NOT NULL DEFAULT 0.0,
            ajuste_redondeo REAL DEFAULT 0.0,
            notas_ticket TEXT,
            pagos_desglose TEXT NOT NULL,
            fecha_venta TEXT NOT NULL,
            estatus TEXT NOT NULL DEFAULT 'completado',
            cajero TEXT DEFAULT 'Caja'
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
            descuento_linea REAL NOT NULL DEFAULT 0.0,
            total_linea REAL NOT NULL,
            insumo_utilizado_id TEXT,
            insumo_utilizado_sku TEXT,
            insumo_utilizado_nombre TEXT,
            cantidad_insumo_consumida REAL NOT NULL DEFAULT 0.0,
            descripcion_manual TEXT
          );
        ''');
        await db.execute('''
          CREATE TABLE movimientos_inventario (
            id TEXT PRIMARY KEY NOT NULL,
            producto_id TEXT NOT NULL,
            producto_desc TEXT NOT NULL,
            tipo TEXT NOT NULL,
            cantidad REAL NOT NULL,
            stock_anterior REAL NOT NULL,
            stock_nuevo REAL NOT NULL,
            usuario_id TEXT,
            departamento TEXT,
            motivo TEXT,
            fecha TEXT NOT NULL,
            created_at TEXT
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

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pos_persistence_test_');
    dbPath = p.join(tempDir.path, 'pos_test.db');
    final db = await _openPosFileDb(dbPath);
    DatabaseHelper.setTestDatabase(db);

    final isoNow = DateTime.now().toUtc().toIso8601String();
    await db.insert('cortes_caja', {
      'id': 'SHIFT-TEST-01',
      'usuario_id': 'Admin',
      'monto_inicial': 500.0,
      'fecha_apertura': isoNow,
      'estado': 'abierto',
    });
    await db.insert('clientes', {
      'id': 'PUBLICO-GRAL',
      'nombre': 'Público en General',
      'created_at': isoNow,
    });
    await db.insert('productos', {
      'id': 'PROD-LLAVE-01',
      'sku': 'LL-01',
      'nombre': 'Llave Virgen R1',
      'descripcion': 'Llave Virgen R1',
      'precio_compra': 10.0,
      'precio_venta': 45.0,
      'stock_actual': 5.0,
      'created_at': isoNow,
      'updated_at': isoNow,
    });
  });

  tearDown(() async {
    final db = await DatabaseHelper.instance.database;
    if (db.isOpen) {
      await db.close();
    }
    DatabaseHelper.setTestDatabase(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('1. Persistencia real en disco: compra/recepción + venta + stock + sync_queue permanecen tras cerrar y reabrir BD', () async {
    final productRepo = ProductRepository(dbHelper: DatabaseHelper.instance);
    final salesRepo = SalesRepository(dbHelper: DatabaseHelper.instance);

    // 1. Registrar compra / recepción (+10 unidades, costo $25.00)
    await productRepo.recordGoodsReceipt([
      {
        'producto_id': 'PROD-LLAVE-01',
        'cantidad': 10.0,
        'precio_compra': 25.0,
        'precio_venta': 50.0,
      },
    ], usuarioId: 'Admin');

    // 2. Registrar venta (-3 unidades)
    await salesRepo.processSaleTransaction(
      SaleTransactionRequest(
        ventaId: 'VENTA-PERSIST-01',
        corteCajaId: 'SHIFT-TEST-01',
        folioTicket: 'TK-PERSIST-01',
        clienteId: 'PUBLICO-GRAL',
        clienteNombre: 'Público en General',
        subtotal: 150.0,
        descuentoTotal: 0.0,
        impuestosTotal: 0.0,
        total: 150.0,
        pagosDesglose: [PaymentMethodBreakdown(metodo: 'efectivo', monto: 150.0)],
        items: [
          SaleDetailItem(
            id: 'DET-01',
            productoId: 'PROD-LLAVE-01',
            nombre: 'Llave Virgen R1',
            descripcion: 'Llave Virgen R1',
            cantidad: 3.0,
            precioHistorico: 50.0,
            costoHistorico: 25.0,
            totalLinea: 150.0,
          ),
        ],
        fechaVenta: DateTime.now().toUtc(),
      ),
    );

    // 3. Cerrar y reabrir la base de datos física en disco
    final dbBefore = await DatabaseHelper.instance.database;
    await dbBefore.close();
    final dbReopened = await _openPosFileDb(dbPath);
    DatabaseHelper.setTestDatabase(dbReopened);

    // 4. Confirmar persistencia de stock, costo, venta, kardex y sync_queue
    final prodRows = await dbReopened.query('productos', where: 'id = ?', whereArgs: ['PROD-LLAVE-01']);
    expect(prodRows.length, 1);
    expect((prodRows.first['stock_actual'] as num).toDouble(), 12.0); // 5 + 10 - 3
    expect((prodRows.first['precio_compra'] as num).toDouble(), 25.0);
    expect((prodRows.first['precio_venta'] as num).toDouble(), 50.0);

    final sales = await salesRepo.getSalesHistory();
    expect(sales.any((s) => s.id == 'VENTA-PERSIST-01' && s.folioTicket == 'TK-PERSIST-01'), isTrue);

    final invMoves = await salesRepo.getInventoryMovements();
    expect(invMoves.any((m) => m['producto_id'] == 'PROD-LLAVE-01' && m['tipo'] == 'ENTRADA'), isTrue);

    final queueRows = await dbReopened.query('sync_queue', where: "sync_status = 'pending'");
    final eventTypes = queueRows.map((r) => r['event_type'] as String).toSet();
    expect(eventTypes, containsAll(['PRODUCTO_MODIFICADO', 'VENTA_REGISTRADA']));
  });

  test('2. Zona horaria (UTC vs Local): venta hecha a las 22:00 hora local aparece al filtrar por Hoy', () async {
    final salesRepo = SalesRepository(dbHelper: DatabaseHelper.instance);

    // Simular día local actual a las 22:00:00 (en UTC-6 esto cae en el día siguiente 04:00:00Z)
    final nowLocal = DateTime.now();
    final lateNightLocal = DateTime(nowLocal.year, nowLocal.month, nowLocal.day, 22, 0, 0);

    await salesRepo.processSaleTransaction(
      SaleTransactionRequest(
        ventaId: 'VENTA-NOCHE-22H',
        corteCajaId: 'SHIFT-TEST-01',
        folioTicket: 'TK-NOCHE-22H',
        clienteId: 'PUBLICO-GRAL',
        clienteNombre: 'Cliente Nocturno',
        subtotal: 90.0,
        descuentoTotal: 0.0,
        impuestosTotal: 0.0,
        total: 90.0,
        pagosDesglose: [PaymentMethodBreakdown(metodo: 'efectivo', monto: 90.0)],
        items: [
          SaleDetailItem(
            id: 'DET-NOCHE-01',
            productoId: 'PROD-LLAVE-01',
            nombre: 'Llave Virgen R1',
            descripcion: 'Llave Virgen R1',
            cantidad: 2.0,
            precioHistorico: 45.0,
            costoHistorico: 10.0,
            totalLinea: 90.0,
          ),
        ],
        fechaVenta: lateNightLocal.toUtc(),
      ),
    );

    // Rango "Hoy" en hora local (idéntico al usado por SalesHistoryScreen)
    final todayStartLocal = DateTime(nowLocal.year, nowLocal.month, nowLocal.day, 0, 0, 0);
    final todayEndLocal = DateTime(nowLocal.year, nowLocal.month, nowLocal.day, 23, 59, 59, 999);

    final salesToday = await salesRepo.getSalesHistory(
      startDate: todayStartLocal,
      endDate: todayEndLocal,
    );

    expect(
      salesToday.any((s) => s.id == 'VENTA-NOCHE-22H' && s.folioTicket == 'TK-NOCHE-22H'),
      isTrue,
      reason: 'La venta de las 22:00 hora local (guardada en UTC) debe aparecer al filtrar por Hoy',
    );
  });
}

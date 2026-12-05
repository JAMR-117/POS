import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/widgets/insufficient_stock_dialog.dart';

void main() {
  late Database db;
  late SalesRepository salesRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON;');
        },
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE cortes_caja (
              id TEXT PRIMARY KEY NOT NULL,
              folio_corte INTEGER,
              usuario_id TEXT NOT NULL,
              monto_inicial REAL NOT NULL DEFAULT 0.0,
              monto_ventas_efectivo REAL NOT NULL DEFAULT 0.0,
              monto_ventas_tarjeta REAL NOT NULL DEFAULT 0.0,
              monto_ventas_otros REAL NOT NULL DEFAULT 0.0,
              monto_retiros REAL NOT NULL DEFAULT 0.0,
              tipo_corte TEXT NOT NULL,
              discrepancia REAL DEFAULT 0.0,
              fecha_apertura TEXT NOT NULL,
              fecha_cierre TEXT,
              estado TEXT NOT NULL DEFAULT 'abierto'
            );
          ''');
          await database.execute('''
            CREATE TABLE productos (
              id TEXT PRIMARY KEY NOT NULL,
              codigo_barras TEXT UNIQUE,
              sku TEXT UNIQUE,
              nombre TEXT NOT NULL,
              descripcion TEXT NOT NULL,
              marca TEXT,
              codigo_equivalencia TEXT,
              ubicacion TEXT,
              precio_compra REAL NOT NULL DEFAULT 0.0,
              precio_venta REAL NOT NULL,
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
              updated_at TEXT NOT NULL,
              FOREIGN KEY (insumo_vinculado_id) REFERENCES productos(id) ON DELETE SET NULL
            );
          ''');
          await database.execute('''
            CREATE TABLE ventas (
              id TEXT PRIMARY KEY NOT NULL,
              corte_caja_id TEXT NOT NULL,
              cliente_id TEXT DEFAULT 'PUBLICO-GRAL',
              cliente_nombre TEXT DEFAULT 'Público en General',
              folio_ticket TEXT,
              subtotal REAL NOT NULL,
              descuento_total REAL NOT NULL DEFAULT 0.0,
              impuestos_total REAL NOT NULL DEFAULT 0.0,
              total REAL NOT NULL,
              ajuste_redondeo REAL DEFAULT 0.0,
              pagos_desglose TEXT NOT NULL,
              fecha_venta TEXT NOT NULL,
              estatus TEXT NOT NULL DEFAULT 'completado',
              notas_ticket TEXT,
              FOREIGN KEY (corte_caja_id) REFERENCES cortes_caja(id) ON DELETE RESTRICT
            );
          ''');
          await database.execute('''
            CREATE TABLE detalles_venta (
              id TEXT PRIMARY KEY NOT NULL,
              venta_id TEXT NOT NULL,
              producto_id TEXT NOT NULL,
              cantidad REAL NOT NULL,
              precio_historico REAL NOT NULL,
              costo_historico REAL NOT NULL DEFAULT 0.0,
              descuento_linea REAL NOT NULL DEFAULT 0.0,
              total_linea REAL NOT NULL,
              insumo_utilizado_id TEXT,
              cantidad_insumo_consumida REAL NOT NULL DEFAULT 0.0,
              FOREIGN KEY (venta_id) REFERENCES ventas(id) ON DELETE CASCADE,
              FOREIGN KEY (producto_id) REFERENCES productos(id) ON DELETE RESTRICT
            );
          ''');
          await database.execute('''
            CREATE TABLE movimientos_inventario (
              id TEXT PRIMARY KEY NOT NULL,
              producto_id TEXT NOT NULL,
              producto_desc TEXT NOT NULL,
              tipo TEXT NOT NULL,
              cantidad REAL NOT NULL,
              stock_anterior REAL NOT NULL,
              stock_nuevo REAL NOT NULL,
              usuario_id TEXT NOT NULL,
              departamento TEXT,
              motivo TEXT,
              fecha TEXT NOT NULL,
              created_at TEXT NOT NULL
            );
          ''');
          await database.execute('''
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

    DatabaseHelper.setTestDatabase(db);
    salesRepo = SalesRepository(dbHelper: DatabaseHelper.instance);
  });

  tearDown(() async {
    await db.close();
    DatabaseHelper.setTestDatabase(null);
  });

  test('1. Cobrar servicio temporal (SRV-TEMP) con insumo por SKU (R1) + ART-COMUN sin error FK 787', () async {
    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('cortes_caja', {
      'id': 'CORTE-LOCAL-1',
      'usuario_id': 'cajero-1',
      'monto_inicial': 500.0,
      'tipo_corte': 'X',
      'fecha_apertura': now,
      'estado': 'abierto',
    });

    // Insumo físico cuyo id real es distinto al SKU 'R1'
    await db.insert('productos', {
      'id': 'PROD-UUID-R1',
      'codigo_barras': '75000001',
      'sku': 'R1',
      'nombre': 'Llave Virgen R1',
      'descripcion': 'Llave residencial R1',
      'marca': 'Alba',
      'departamento': 'Residencial',
      'precio_compra': 6.0,
      'precio_venta': 25.0,
      'stock_actual': 10.0,
      'stock_minimo': 3.0,
      'created_at': now,
      'updated_at': now,
    });

    final sale = SaleTransactionRequest(
      ventaId: 'VENTA-LOCAL-1',
      corteCajaId: 'CORTE-LOCAL-1',
      folioTicket: 'TK-1001',
      subtotal: 120.0,
      descuentoTotal: 0.0,
      impuestosTotal: 0.0,
      total: 120.0,
      pagosDesglose: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 120.0)],
      items: [
        SaleDetailItem(
          id: 'DET-1',
          productoId: 'SRV-TEMP-1733160000',
          sku: 'SRV-TEMP',
          nombre: 'Duplicado Especial R1',
          descripcion: 'Duplicado especial en mostrador',
          cantidad: 2.0,
          precioHistorico: 35.0,
          costoHistorico: 0.0,
          totalLinea: 70.0,
          insumoUtilizadoId: 'R1', // SKU en lugar de PROD-UUID-R1
          insumoUtilizadoNombre: 'Llave Virgen R1',
          insumoUtilizadoSku: 'R1',
          cantidadInsumoConsumida: 2.0,
        ),
        SaleDetailItem(
          id: 'DET-2',
          productoId: 'ART-COMUN',
          nombre: 'Llavero metálico vario',
          descripcion: 'Artículo común',
          cantidad: 1.0,
          precioHistorico: 50.0,
          costoHistorico: 0.0,
          totalLinea: 50.0,
        ),
      ],
    );

    await salesRepo.processSaleTransaction(sale);

    // Verificar detalles guardados y resolución de insumo_utilizado_id al ID real
    final detRows = await db.query('detalles_venta', where: 'venta_id = ?', whereArgs: ['VENTA-LOCAL-1']);
    expect(detRows.length, 2);
    final srvDet = detRows.firstWhere((r) => r['id'] == 'DET-1');
    expect(srvDet['producto_id'], 'SRV-TEMP-1733160000');
    expect(srvDet['insumo_utilizado_id'], 'PROD-UUID-R1');

    // Verificar descuento de inventario del insumo físico (10 - 2 = 8)
    final prodRows = await db.query('productos', where: 'id = ?', whereArgs: ['PROD-UUID-R1']);
    expect((prodRows.first['stock_actual'] as num).toDouble(), 8.0);
  });

  testWidgets('2. InsufficientStockDialog en móvil (390x844) ofrece doble elección sin overflows ni atajos', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    InsufficientStockDecision? decision;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                decision = await InsufficientStockDialog.show(
                  context: ctx,
                  productName: 'Llave Virgen R1',
                  currentStock: 2,
                  requestedQuantity: 3,
                  location: 'RE-14',
                );
              },
              child: const Text('Probar Stock'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Probar Stock'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ajustar (2 pzs)'), findsOneWidget);
    expect(find.text('Continuar (en negativo)'), findsOneWidget);

    await tester.tap(find.text('Continuar (en negativo)'));
    await tester.pumpAndSettle();
    expect(decision, InsufficientStockDecision.allowNegative);
  });

  test('3. Ticket Final (80mm y 58mm) incluye Clave/SKU, Descripción, Cantidad, P.U. y Total', () {
    final ticketData = TicketPrintData.fromBusinessConfig(
      folio: 'TK-2001',
      fecha: DateTime(2026, 12, 2, 15, 45),
      cajero: 'Miguel',
      turnoId: 'T1',
      items: [
        SaleDetailItem(
          id: 'i1',
          productoId: 'PROD-UUID-R1',
          sku: 'R1',
          nombre: 'Llave Virgen R1',
          descripcion: 'Llave Virgen R1',
          cantidad: 2,
          precioHistorico: 35.0,
          costoHistorico: 6.0,
          totalLinea: 70.0,
        ),
      ],
      subtotal: 70.0,
      total: 70.0,
      pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 100.0)],
      cambio: 30.0,
    );

    final text80 = EscPosTicketBuilder(paperSize: PaperSize.mm80).buildPlainText(ticketData);
    expect(text80, contains('[R1] Llave Virgen R1'));
    expect(text80, contains('2 x \$35.00'));
    expect(text80, contains('\$70.00'));
    for (final line in text80.split('\n')) {
      expect(line.length <= PaperSize.mm80.maxChars, isTrue);
    }

    final text58 = EscPosTicketBuilder(paperSize: PaperSize.mm58).buildPlainText(ticketData);
    expect(text58, contains('[R1] Llave Virgen R1'));
    expect(text58, contains('2 x \$35.00'));
    expect(text58, contains('\$70.00'));
    for (final line in text58.split('\n')) {
      expect(line.length <= PaperSize.mm58.maxChars, isTrue);
    }
  });
}

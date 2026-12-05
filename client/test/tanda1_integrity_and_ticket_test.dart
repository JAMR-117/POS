import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/product_repository.dart';

void main() {
  late Database db;
  late ProductRepository productRepo;
  late ClientRepository clientRepo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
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
            CREATE TABLE departamentos (
              id TEXT PRIMARY KEY NOT NULL,
              nombre TEXT NOT NULL UNIQUE,
              created_at TEXT NOT NULL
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
            CREATE TABLE clientes (
              id TEXT PRIMARY KEY NOT NULL,
              nombre TEXT NOT NULL,
              rfc_o_dni TEXT,
              regimen_fiscal TEXT,
              uso_cfdi TEXT,
              codigo_postal TEXT,
              correo TEXT,
              telefono TEXT,
              direccion TEXT,
              limite_credito REAL NOT NULL DEFAULT 0.0,
              saldo_deudor REAL NOT NULL DEFAULT 0.0,
              tarifa_preferencial TEXT NOT NULL DEFAULT 'Público',
              activo INTEGER NOT NULL DEFAULT 1,
              created_at TEXT NOT NULL
            );
          ''');
          await database.execute('''
            CREATE TABLE abonos_credito (
              id TEXT PRIMARY KEY NOT NULL,
              cliente_id TEXT NOT NULL,
              corte_caja_id TEXT NOT NULL,
              monto REAL NOT NULL,
              fecha TEXT NOT NULL,
              FOREIGN KEY (cliente_id) REFERENCES clientes(id) ON DELETE RESTRICT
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
          await database.execute('''
            CREATE TABLE configuracion_negocio (
              key TEXT PRIMARY KEY NOT NULL,
              value TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );
          ''');
        },
      ),
    );

    DatabaseHelper.setTestDatabase(db);
    productRepo = ProductRepository(dbHelper: DatabaseHelper.instance);
    clientRepo = ClientRepository(dbHelper: DatabaseHelper.instance);
  });

  tearDown(() async {
    await db.close();
    DatabaseHelper.setTestDatabase(null);
  });

  test('1. Editar departamento y precios de un producto con ventas previas NO dispara FOREIGN KEY constraint failed (1811)', () async {
    final now = DateTime.now().toUtc().toIso8601String();

    // 1. Crear producto físico
    final productoOriginal = Product(
      id: 'PROD-FK-001',
      codigoBarras: '750100000001',
      sku: 'LLV-VW-01',
      nombre: 'Llave Hueca VW Jetta',
      descripcion: 'Llave hueca para programación',
      marca: 'JMA',
      departamento: 'Residencial',
      precioCompra: 45.0,
      precioVenta: 120.0,
      precioCerrajero: 90.0,
      precioTaller: 100.0,
      stockActual: 20.0,
      stockMinimo: 5.0,
    );
    await productRepo.saveProduct(productoOriginal, isUpdate: false);

    // 2. Crear un servicio vinculado a este insumo (FK ON DELETE SET NULL)
    final servicioVinculado = Product(
      id: 'SRV-FK-001',
      codigoBarras: 'SRV-001',
      sku: 'SRV-PROG-VW',
      nombre: 'Programación Llave VW',
      descripcion: 'Servicio de programación',
      departamento: 'Automotriz',
      precioCompra: 0.0,
      precioVenta: 650.0,
      stockActual: 0.0,
      esServicio: true,
      insumoVinculadoId: 'PROD-FK-001',
      cantidadInsumo: 1.0,
    );
    await productRepo.saveProduct(servicioVinculado, isUpdate: false);

    // 3. Registrar corte de caja y venta que referencia a PROD-FK-001 (FK ON DELETE RESTRICT)
    await db.insert('cortes_caja', {
      'id': 'CORTE-TEST-1',
      'usuario_id': 'admin-001',
      'monto_inicial': 500.0,
      'tipo_corte': 'X',
      'fecha_apertura': now,
      'estado': 'abierto',
    });
    await db.insert('ventas', {
      'id': 'VENTA-TEST-1',
      'corte_caja_id': 'CORTE-TEST-1',
      'folio_ticket': 'TK-0001',
      'subtotal': 120.0,
      'total': 120.0,
      'pagos_desglose': '[{"metodo":"Efectivo","monto":120.0}]',
      'fecha_venta': now,
      'estatus': 'completado',
    });
    await db.insert('detalles_venta', {
      'id': 'DET-TEST-1',
      'venta_id': 'VENTA-TEST-1',
      'producto_id': 'PROD-FK-001',
      'cantidad': 1.0,
      'precio_historico': 120.0,
      'costo_historico': 45.0,
      'total_linea': 120.0,
    });

    // 4. Editar departamento y precios del producto ya vendido
    final productoEditado = Product(
      id: 'PROD-FK-001',
      codigoBarras: '750100000001',
      sku: 'LLV-VW-01',
      nombre: 'Llave Hueca VW Jetta',
      descripcion: 'Llave hueca para programación',
      marca: 'JMA',
      departamento: 'Automotriz',
      precioCompra: 50.0,
      precioVenta: 150.0,
      precioCerrajero: 110.0,
      precioTaller: 125.0,
      stockActual: 19.0,
      stockMinimo: 5.0,
    );

    await productRepo.saveProduct(productoEditado, isUpdate: true);

    // 5. Verificar que se guardó correctamente y que no se rompió ninguna FK
    final rows = await db.query('productos', where: 'id = ?', whereArgs: ['PROD-FK-001']);
    expect(rows.length, 1);
    expect(rows.first['departamento'], 'Automotriz');
    expect((rows.first['precio_venta'] as num).toDouble(), 150.0);
    expect((rows.first['precio_cerrajero'] as num).toDouble(), 110.0);
    expect((rows.first['precio_taller'] as num).toDouble(), 125.0);

    // Verificar que el servicio vinculado CONSERVA su insumo_vinculado_id (no fue borrado por REPLACE)
    final srvRows = await db.query('productos', where: 'id = ?', whereArgs: ['SRV-FK-001']);
    expect(srvRows.first['insumo_vinculado_id'], 'PROD-FK-001');

    // Verificar que detalles_venta sigue intacto
    final detRows = await db.query('detalles_venta', where: 'producto_id = ?', whereArgs: ['PROD-FK-001']);
    expect(detRows.length, 1);
  });

  test('2. Editar un cliente con abonos a crédito registrados NO dispara FOREIGN KEY constraint failed', () async {
    final now = DateTime.now().toUtc().toIso8601String();
    final clienteOriginal = Cliente(
      id: 'CLI-FK-001',
      nombre: 'Taller Automotriz El Rayo',
      telefono: '555-0001',
      limiteCredito: 5000.0,
      saldoDeudor: 1200.0,
    );
    await clientRepo.saveClient(clienteOriginal);

    await db.insert('abonos_credito', {
      'id': 'ABONO-TEST-1',
      'cliente_id': 'CLI-FK-001',
      'corte_caja_id': 'CORTE-TEST-1',
      'monto': 300.0,
      'fecha': now,
    });

    final clienteEditado = Cliente(
      id: 'CLI-FK-001',
      nombre: 'Taller Automotriz El Rayo S.A.',
      telefono: '555-9999',
      limiteCredito: 8000.0,
      saldoDeudor: 900.0,
    );
    await clientRepo.saveClient(clienteEditado);

    final rows = await db.query('clientes', where: 'id = ?', whereArgs: ['CLI-FK-001']);
    expect(rows.length, 1);
    expect(rows.first['nombre'], 'Taller Automotriz El Rayo S.A.');
    expect(rows.first['telefono'], '555-9999');
  });

  test('3. BusinessConfig actúa como Fuente Única de Verdad para Ticket Térmico tras recarga', () async {
    const customConfig = BusinessConfig(
      negocioNombre: 'CERRAJERÍA MIGUEL PRO',
      negocioLeyenda: 'Llaves y Controles 24/7',
      negocioRfc: 'MIGP900101ABC',
      negocioTelefono: '442-888-7766',
      negocioDireccion: 'Blvd. Bernardo Quintana #999, Qro.',
      ticketHeader: 'BIENVENIDO A MIGUEL PRO',
      ticketFooter: 'Conserve su ticket para aclaraciones.',
      ticketGarantia: 'Garantía real de 60 días.',
      ticketAnchoPapel: '80mm',
    );
    await customConfig.save(dbHelper: DatabaseHelper.instance);

    // Simular reinicio de app en memoria
    BusinessConfig.current = const BusinessConfig();

    // Recargar desde SQLite (como hace main.dart al iniciar)
    final reloaded = await BusinessConfig.load(dbHelper: DatabaseHelper.instance);
    expect(reloaded.negocioNombre, 'CERRAJERÍA MIGUEL PRO');
    expect(reloaded.negocioRfc, 'MIGP900101ABC');

    final ticketData = TicketPrintData.fromBusinessConfig(
      config: BusinessConfig.current,
      folio: 'TK-9001',
      fecha: DateTime(2026, 12, 2, 12, 30),
      cajero: 'Miguel',
      turnoId: 'TURNO-1',
      items: [
        SaleDetailItem(
          id: 'i1',
          productoId: 'p1',
          nombre: 'Duplicado Llave Chip',
          descripcion: 'Duplicado Llave Chip',
          cantidad: 1,
          precioHistorico: 350.0,
          costoHistorico: 120.0,
          totalLinea: 350.0,
        ),
      ],
      subtotal: 350.0,
      total: 350.0,
      pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 400.0)],
      cambio: 50.0,
    );

    final plainText = EscPosTicketBuilder(paperSize: PaperSize.mm80).buildPlainText(ticketData);

    expect(plainText, contains('CERRAJERÍA MIGUEL PRO'));
    expect(plainText, contains('Llaves y Controles 24/7'));
    expect(plainText, contains('MIGP900101ABC'));
    expect(plainText, contains('442-888-7766'));
    expect(plainText, contains('Blvd. Bernardo Quintana #999, Qro.'));
    expect(plainText, contains('BIENVENIDO A MIGUEL PRO'));
    expect(plainText, contains('Garantía real de 60 días.'));
    expect(plainText, contains('Conserve su ticket para aclaraciones.'));
    expect(plainText, isNot(contains('555-123-4567')));
    expect(plainText, isNot(contains('Av. Tecnológico #405')));
  });

  test('4. PrinterService retorna aviso sutil "Impresora desconectada" sin mensaje intrusivo de iniciar_servidor.bat', () async {
    final printer = PrinterService(
      config: const PrinterConfig(
        type: PrinterConnectionType.windowsSpooler,
        backendUrl: 'http://127.0.0.1:1', // Puerto cerrado para simular desconexión
      ),
    );

    final ticketData = TicketPrintData.fromBusinessConfig(
      folio: 'TK-OFFLINE',
      fecha: DateTime(2026, 12, 2, 12, 30),
      cajero: 'Cajero',
      turnoId: 'T1',
      items: const [],
      subtotal: 0,
      total: 0,
      pagos: const [],
      cambio: 0,
    );

    final res = await printer.printSaleTicketAsync(ticketData);
    expect(res.success, isFalse);
    expect(res.message, 'Impresora desconectada');
    expect(res.message, isNot(contains('iniciar_servidor.bat')));
    expect(res.plainTextTicket, isNotNull);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
import 'package:client/presentation/screens/inventory_screen.dart';
import 'package:client/presentation/screens/pos_screen.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';
import 'package:client/presentation/widgets/cash_movement_dialog.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/open_shift_dialog.dart';
import 'package:client/presentation/widgets/quote_dialog.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';

class _ViewportCase {
  final String label;
  final Size size;
  final EdgeInsets viewInsets;
  final bool expectCompact;

  const _ViewportCase({
    required this.label,
    required this.size,
    this.viewInsets = EdgeInsets.zero,
    required this.expectCompact,
  });
}

const List<_ViewportCase> _viewports = [
  _ViewportCase(
    label: 'Celular Vertical (390x844)',
    size: Size(390, 844),
    expectCompact: true,
  ),
  _ViewportCase(
    label: 'Celular Vertical con Teclado (390x844, bottom=300)',
    size: Size(390, 844),
    viewInsets: EdgeInsets.only(bottom: 300),
    expectCompact: true,
  ),
  _ViewportCase(
    label: 'Celular Horizontal (844x390)',
    size: Size(844, 390),
    expectCompact: true,
  ),
  _ViewportCase(
    label: 'Escritorio (1440x900)',
    size: Size(1440, 900),
    expectCompact: false,
  ),
];

class _FakeShiftRepository extends ShiftRepository {
  _FakeShiftRepository() : super(dbHelper: DatabaseHelper.instance);

  @override
  Future<ShiftRecord?> getActiveShift() async => ShiftRecord(
        id: 'SHIFT-AUDIT-1',
        usuarioId: 'admin-001',
        montoInicial: 500.0,
        montoVentasEfectivo: 1250.0,
        montoVentasTarjeta: 600.0,
        montoVentasOtros: 300.0,
        montoRetiros: 50.0,
        tipoCorte: 'X',
        discrepancia: 0.0,
        fechaApertura: DateTime(2026, 12, 2, 9, 0),
        estado: 'abierto',
      );

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async => ShiftSummary(
        shiftId: shiftId,
        montoInicial: 500.0,
        ventasEfectivo: 1250.0,
        ventasTarjeta: 600.0,
        ventasTransferencia: 300.0,
        entradasEfectivo: 100.0,
        salidasEfectivo: 50.0,
        totalVentas: 2150.0,
        totalEfectivoEsperado: 1800.0,
        totalTickets: 8,
      );
}

void main() {
  late String sampleThermalPlainText;
  late List<SaleDetailItem> sampleItems;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});

    sampleItems = [
      SaleDetailItem(
        id: 'd1',
        productoId: 'p1',
        sku: 'VW-01',
        nombre: 'Duplicado Llave con Chip VW Jetta',
        descripcion: 'Duplicado Llave con Chip VW Jetta',
        cantidad: 1,
        precioHistorico: 850.0,
        costoHistorico: 200.0,
        totalLinea: 850.0,
      ),
      SaleDetailItem(
        id: 'd2',
        productoId: 'p2',
        sku: 'R-52',
        nombre: 'Llave Residencial Phillips 52',
        descripcion: 'Llave Residencial Phillips 52',
        cantidad: 2,
        precioHistorico: 25.0,
        costoHistorico: 5.0,
        totalLinea: 50.0,
      ),
    ];

    final ticketData = TicketPrintData.fromBusinessConfig(
      config: const BusinessConfig(
        negocioNombre: 'CERRAJERÍA CARPROG PRO',
        negocioLeyenda: 'Especialistas en Llaves con Chip y Controles',
        negocioRfc: 'CARP900101XYZ',
        negocioTelefono: '442-555-8899',
        negocioDireccion: 'Av. Tecnológico #405, Col. Centro, Querétaro',
        ticketHeader: '¡GRACIAS POR SU PREFERENCIA!',
        ticketFooter: 'La nota original se entregará junto con la mercancía al cliente.',
        ticketGarantia: 'Garantía de duplicados y programación: 30 días presentando este comprobante.',
      ),
      folio: 'TK-2026-0042',
      fecha: DateTime(2026, 12, 2, 14, 15),
      cajero: 'Miguel Admin',
      turnoId: 'SHIFT-01',
      items: sampleItems,
      subtotal: 900.0,
      total: 900.0,
      pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 1000.0)],
      cambio: 100.0,
    );

    sampleThermalPlainText = EscPosTicketBuilder(paperSize: PaperSize.mm80).buildPlainText(ticketData);
  });

  test('1. EscPosTicketBuilder envuelve correctamente líneas largas dentro de maxChars (80mm)', () {
    final lines = sampleThermalPlainText.split('\n');
    for (final line in lines) {
      expect(
        line.length <= PaperSize.mm80.maxChars,
        isTrue,
        reason: 'Línea excede 48 caracteres (${line.length}): "$line"',
      );
    }
  });

  for (final vp in _viewports) {
    group('Auditoría Multi-Orientación — ${vp.label}', () {
      testWidgets('Vista Previa de Ticket Térmico: 0 overflows y sin redundancia de botones', (tester) async {
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: vp.size, viewInsets: vp.viewInsets),
              child: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => PrinterService.showThermalPreviewDialog(
                      ctx,
                      sampleThermalPlainText,
                    ),
                    child: const Text('Abrir Ticket'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir Ticket'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Vista Previa de Ticket Térmico'), findsOneWidget);
        if (vp.expectCompact) {
          expect(find.text('Cerrar'), findsNothing);
        } else {
          expect(find.text('Cerrar'), findsOneWidget);
        }
      });

      testWidgets('QuoteDialog: 0 overflows y sin botón Cerrar redundante en modo compacto', (tester) async {
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: vp.size, viewInsets: vp.viewInsets),
              child: Scaffold(
                body: QuoteDialog(
                  items: sampleItems,
                  subtotal: 900.0,
                  descuentoTotal: 0.0,
                  total: 900.0,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        if (vp.expectCompact) {
          expect(find.text('Cerrar'), findsNothing);
        } else {
          expect(find.text('Cerrar'), findsOneWidget);
        }
      });

      testWidgets('OpenShiftDialog, ShiftCutDialog y CashMovementDialog: 0 overflows', (tester) async {
        tester.view.physicalSize = vp.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final shiftCtrl = ShiftController(shiftRepository: _FakeShiftRepository());
        await shiftCtrl.checkActiveShift();

        // OpenShiftDialog
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: vp.size, viewInsets: vp.viewInsets),
              child: Scaffold(body: OpenShiftDialog(shiftController: shiftCtrl, canCancel: true)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // CashMovementDialog
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: vp.size, viewInsets: vp.viewInsets),
              child: Scaffold(body: CashMovementDialog(shiftController: shiftCtrl)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // ShiftCutDialog
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: vp.size, viewInsets: vp.viewInsets),
              child: Scaffold(body: ShiftCutDialog(shiftController: shiftCtrl)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });
  }

  // ---------------------------------------------------------------------------
  // AUDITORÍA V2 — PANTALLAS MÓVILES (432x681 y 390x844)
  // ---------------------------------------------------------------------------
  const v2MobileSizes = <Size>[
    Size(432, 681),
    Size(390, 844),
  ];

  final sampleProducts = <Product>[
    Product(
      id: 'PROD-R1',
      sku: 'R1',
      codigoBarras: '750100000001',
      nombre: 'Llave Virgen Residencial Phillips R1',
      descripcion: 'Llave Virgen Residencial Phillips R1',
      departamento: 'Cerrajería Residencial',
      marca: 'Alba',
      codigoEquivalencia: 'JMA PH-1',
      ubicacion: 'GAV-A1',
      precioCompra: 6.0,
      precioVenta: 35.0,
      stockActual: 42.0,
      stockMinimo: 10.0,
    ),
    Product(
      id: 'PROD-VW01',
      sku: 'VW-01',
      codigoBarras: '750100000002',
      nombre: 'Llave Transponder Volkswagen Jetta HU66',
      descripcion: 'Llave Transponder Volkswagen Jetta HU66',
      departamento: 'Cerrajería Automotriz',
      marca: 'JMA',
      codigoEquivalencia: 'HU66',
      ubicacion: 'GAV-B4',
      precioCompra: 180.0,
      precioVenta: 850.0,
      stockActual: 3.0,
      stockMinimo: 5.0,
    ),
  ];

  final sampleKardex = <InventoryMovementRecord>[
    InventoryMovementRecord(
      id: 'MOV-1',
      productoId: 'PROD-R1',
      productoDesc: 'Llave Virgen Residencial Phillips R1',
      departamento: 'Cerrajería Residencial',
      tipo: 'ENTRADA',
      cantidad: 20,
      stockAnterior: 22,
      stockNuevo: 42,
      usuarioId: 'admin',
      fecha: DateTime(2026, 12, 2, 10, 30),
      motivo: 'Compra proveedor mensual',
    ),
    InventoryMovementRecord(
      id: 'MOV-2',
      productoId: 'PROD-VW01',
      productoDesc: 'Llave Transponder Volkswagen Jetta HU66',
      departamento: 'Cerrajería Automotriz',
      tipo: 'VENTA_SERVICIO',
      cantidad: 1,
      stockAnterior: 4,
      stockNuevo: 3,
      usuarioId: 'miguel',
      fecha: DateTime(2026, 12, 2, 13, 45),
      motivo: 'Duplicado con chip Folio TK-5501',
    ),
  ];

  final sampleSale = SaleRecord(
    id: 'V-AUDIT-1',
    corteCajaId: 'SHIFT-AUDIT-1',
    folioTicket: 'TK-5501',
    clienteNombre: 'Carlos López',
    cajero: 'Miguel',
    subtotal: 70.0,
    descuentoTotal: 0.0,
    total: 70.0,
    ajusteRedondeo: 0.0,
    pagosDesglose: const [{'metodo': 'Efectivo', 'monto': 70.0}],
    fechaVenta: DateTime.now(),
    estatus: 'completado',
    notasTicket: 'Entregado con prueba',
  );

  for (final sz in v2MobileSizes) {
    group('Auditoría V2 Móvil (${sz.width.toInt()}x${sz.height.toInt()})', () {
      testWidgets('InventoryScreen (4 pestañas): 0 overflows y diseño compacto', (tester) async {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final authCtrl = AuthController(userRepository: UserRepository());
        final fakeApi = _FakeInventoryApiClient();
        final fakeRepo = _FakeProductRepository(sampleProducts);
        final fakeDb = _FakeInventoryDbHelper(sampleKardex);

        await tester.pumpWidget(
          MaterialApp(
            home: InventoryScreen(
              apiClient: fakeApi,
              authController: authCtrl,
              productRepository: fakeRepo,
              dbHelper: fakeDb,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tab 1: Catálogo Maestro
        expect(tester.takeException(), isNull);
        expect(find.text('Inventario'), findsOneWidget);
        expect(find.text('R1'), findsOneWidget);
        expect(find.text('Molde: JMA PH-1'), findsOneWidget);

        // Tab 2: Recepción de Mercancía
        final tab2 = find.text('Recepción de Mercancía');
        await tester.ensureVisible(tab2);
        await tester.tap(tab2);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Agregar producto a recepción vía Autocomplete
        await tester.enterText(find.byType(TextField).first, 'R1');
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Llave Virgen Residencial Phillips R1').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Confirmar Entrada'), findsOneWidget);

        // Tab 3: Auditoría por Gaveta
        final tab3 = find.text('Auditoría por Gaveta');
        await tester.ensureVisible(tab3);
        await tester.tap(tab3);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Aplicar Ajustes'), findsOneWidget);

        // Tab 4: Kardex de Movimientos
        final tab4 = find.text('Kardex de Movimientos');
        await tester.ensureVisible(tab4);
        await tester.tap(tab4);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('ENTRADA'), findsOneWidget);
        expect(find.text('VENTA_SERVICIO'), findsOneWidget);
      });

      testWidgets('CheckoutDialog: 0 overflows y sin leyendas [ESC]/[ENTER]', (tester) async {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final cartCtrl = CartController();
        cartCtrl.addProduct(sampleProducts.first, quantity: 2);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CheckoutDialog(
                cartController: cartCtrl,
                corteCajaId: 'SHIFT-AUDIT-1',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.textContaining('[ESC]'), findsNothing);
        expect(find.textContaining('[ENTER]'), findsNothing);
      });

      testWidgets('SalesHistoryScreen: KPIs, modal de ticket y Copiar ticket con 0 overflows', (tester) async {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        String? copied;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final fakeSalesRepo = _FakeSalesRepoAudit([sampleSale], sampleItems);
        final authCtrl = AuthController(userRepository: UserRepository());

        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              salesRepository: fakeSalesRepo,
              authController: authCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Ventas Totales'), findsOneWidget);

        await tester.tap(find.textContaining('TK-5501').first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('TK-5501'), findsWidgets);

        await tester.tap(find.text('Copiar ticket').first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(copied, isNotNull);
        expect(copied, contains('TK-5501'));
      });

      testWidgets('PosScreen: 0 overflows y SKU visible en carrito móvil', (tester) async {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final cartCtrl = CartController();
        cartCtrl.addProduct(sampleProducts.first, quantity: 1);
        final shiftCtrl = ShiftController(shiftRepository: _FakeShiftRepository());
        await shiftCtrl.checkActiveShift();
        final fakeApi = _FakeInventoryApiClient();
        final alertsCtrl = AlertsController(apiClient: fakeApi);
        final syncWorker = SyncWorker(
          apiClient: SyncApiClient(baseUrl: 'http://localhost:0'),
        );
        final printerSvc = PrinterService();
        final authCtrl = AuthController(userRepository: UserRepository());

        await tester.pumpWidget(
          MaterialApp(
            home: PosScreen(
              cartController: cartCtrl,
              syncWorker: syncWorker,
              alertsController: alertsCtrl,
              shiftController: shiftCtrl,
              inventoryApiClient: fakeApi,
              printerService: printerSvc,
              authController: authCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('SKU: R1'), findsOneWidget);
      });
    });
  }
}

class _FakeInventoryApiClient extends InventoryApiClient {
  _FakeInventoryApiClient() : super(baseUrl: 'http://localhost:0');

  @override
  Future<List<VelocityCatalogItem>> fetchVelocityCatalog({
    String sort = 'sales_desc',
    int limit = 50,
    int offset = 0,
    String? tiendaId,
  }) async =>
      const [];

  @override
  Future<List<StockAlertItem>> fetchStockAlerts({
    double runwayDays = 7.0,
    String? tiendaId,
  }) async =>
      const [];
}

class _FakeProductRepository extends ProductRepository {
  final List<Product> items;
  _FakeProductRepository(this.items) : super(dbHelper: DatabaseHelper.instance);

  @override
  Future<List<Product>> getAllProducts({int limit = 1000, int offset = 0}) async => items;

  @override
  Future<List<Product>> searchProducts({
    String? query,
    String? departamento,
    String? marca,
    bool? soloServicios,
    bool? soloFisicos,
    String sortBy = 'nombre_asc',
    int limit = 500,
  }) async {
    if (query == null || query.trim().isEmpty) return items;
    final q = query.trim().toLowerCase();
    return items
        .where((p) =>
            p.nombre.toLowerCase().contains(q) ||
            (p.sku?.toLowerCase().contains(q) ?? false))
        .toList();
  }

  @override
  Future<List<String>> getDistinctLocations() async => ['GAV-A1', 'GAV-B4'];
}

class _FakeInventoryDbHelper extends DatabaseHelper {
  final List<InventoryMovementRecord> movements;
  _FakeInventoryDbHelper(this.movements) : super.internal();

  @override
  Future<String?> getMetadata(String key) async => '2026-12-02T14:00:00Z';

  @override
  Future<void> setMetadata(String key, String value) async {}

  @override
  Future<List<InventoryMovementRecord>> getInventoryMovements({
    String? productoId,
    String? tipo,
    int limit = 150,
  }) async =>
      movements;
}

class _FakeSalesRepoAudit extends SalesRepository {
  final List<SaleRecord> sales;
  final List<SaleDetailItem> details;

  _FakeSalesRepoAudit(this.sales, this.details)
      : super(dbHelper: DatabaseHelper.instance);

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 100,
  }) async =>
      sales;

  @override
  Future<List<SaleDetailItem>> getSaleDetails(String ventaId) async => details;

  @override
  Future<List<Map<String, dynamic>>> getCashMovements({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 200,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getCreditPayments({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 200,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getInventoryMovements({
    DateTime? startDate,
    DateTime? endDate,
    String? query,
    String? tipo,
    int limit = 300,
  }) async =>
      const [];
}

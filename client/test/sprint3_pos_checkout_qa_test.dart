import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/widgets/advanced_product_search_dialog.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/insufficient_stock_dialog.dart';
import 'package:client/presentation/widgets/product_or_service_action_dialog.dart';
import 'package:client/presentation/widgets/quote_dialog.dart';
import 'package:client/presentation/widgets/unified_pricing_dialog.dart';

// =============================================================================
// TEST FAKES DETERMINISTAS PARA SPRINT 3 QA
// =============================================================================

class FakePrinterService extends PrinterService {
  PrinterConfig _cfg = const PrinterConfig(
    type: PrinterConnectionType.windowsSpooler,
    printerName: 'POS-80-Thermal',
    paperSize: PaperSize.mm80,
  );

  final List<TicketPrintData> printedTickets = [];

  @override
  PrinterConfig get config => _cfg;

  @override
  Future<void> saveConfig(PrinterConfig newConfig) async {
    _cfg = newConfig;
  }

  @override
  Future<List<String>> fetchInstalledPrinters() async {
    return ['POS-80-Thermal', 'EPSON TM-T20', 'Microsoft Print to PDF'];
  }

  @override
  Future<PrintResult> printSaleTicketAsync(TicketPrintData data, {bool openCashDrawer = true}) async {
    printedTickets.add(data);
    return const PrintResult(success: true, message: 'Ticket impreso correctamente');
  }

  @override
  Future<PrintResult> printTestPage() async {
    return const PrintResult(success: true, message: 'Ticket de prueba enviado con éxito.');
  }
}

class FakeSalesRepository extends SalesRepository {
  final List<Product> _catalog = [];
  SaleTransactionRequest? lastTransactionRequest;
  final List<Product> savedCustomServices = [];

  FakeSalesRepository([List<Product>? initialProducts]) {
    if (initialProducts != null) {
      _catalog.addAll(initialProducts);
    }
  }

  void addProductToCatalog(Product p) {
    _catalog.removeWhere((item) => item.id == p.id);
    _catalog.add(p);
  }

  @override
  Future<Product?> findProductById(String id) async {
    try {
      return _catalog.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Product?> findProductByBarcodeOrSku(String code) async {
    final clean = code.trim().toLowerCase();
    try {
      return _catalog.firstWhere(
        (p) =>
            (p.codigoBarras != null && p.codigoBarras!.toLowerCase() == clean) ||
            (p.sku != null && p.sku!.toLowerCase() == clean) ||
            p.id.toLowerCase() == clean,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Product>> searchProductsAdvanced(String query, {int limit = 50}) async {
    final clean = query.trim();
    if (clean.toLowerCase().startsWith('molde:')) {
      final moldTerm = clean.substring(6).trim().toUpperCase();
      if (moldTerm.isEmpty) return [];
      return _catalog
          .where((p) => (p.codigoEquivalencia ?? '').toUpperCase() == moldTerm)
          .take(limit)
          .toList();
    }

    if (clean.isEmpty || clean == '%') {
      return _catalog.take(limit).toList();
    }

    final lower = clean.toLowerCase();
    return _catalog
        .where((p) =>
            p.nombre.toLowerCase().contains(lower) ||
            p.descripcion.toLowerCase().contains(lower) ||
            (p.sku != null && p.sku!.toLowerCase().contains(lower)) ||
            (p.codigoBarras != null && p.codigoBarras!.toLowerCase().contains(lower)) ||
            (p.marca != null && p.marca!.toLowerCase().contains(lower)) ||
            (p.codigoEquivalencia != null && p.codigoEquivalencia!.toLowerCase().contains(lower)))
        .take(limit)
        .toList();
  }

  @override
  Future<List<Product>> getApplicableServicesForDepartment(String departamento) async {
    final cleanDepto = departamento.trim().toLowerCase();
    return _catalog
        .where((p) => p.esServicio && p.appliesToDepartment(cleanDepto))
        .toList();
  }

  @override
  Future<void> saveCustomService(Product service) async {
    savedCustomServices.add(service);
    addProductToCatalog(service);
  }

  @override
  Future<void> processSaleTransaction(SaleTransactionRequest request) async {
    lastTransactionRequest = request;
    // Simular descuento de stock
    for (final it in request.items) {
      final prodIndex = _catalog.indexWhere((p) => p.id == it.productoId);
      if (prodIndex != -1) {
        final current = _catalog[prodIndex];
        if (!current.esServicio) {
          _catalog[prodIndex] = current.copyWith(stockActual: current.stockActual - it.cantidad);
        }
      }
      if (it.hasDynamicInsumo && it.insumoUtilizadoId != null) {
        final insumoIndex = _catalog.indexWhere((p) => p.id == it.insumoUtilizadoId);
        if (insumoIndex != -1) {
          final insumo = _catalog[insumoIndex];
          _catalog[insumoIndex] = insumo.copyWith(stockActual: insumo.stockActual - it.cantidadInsumoConsumida);
        }
      }
    }
  }
}

class FakeClientRepository extends ClientRepository {
  final List<Cliente> _clients = [];

  FakeClientRepository([List<Cliente>? initialClients]) {
    if (initialClients != null) {
      _clients.addAll(initialClients);
    }
  }

  @override
  Future<List<Cliente>> getClients([String query = '']) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return List.unmodifiable(_clients);
    return _clients
        .where((c) =>
            c.nombre.toLowerCase().contains(clean) ||
            (c.telefono != null && c.telefono!.contains(clean)) ||
            (c.rfcODni != null && c.rfcODni!.toLowerCase().contains(clean)))
        .toList();
  }

  @override
  Future<void> saveClient(Cliente client) async {
    _clients.removeWhere((c) => c.id == client.id);
    _clients.add(client);
  }
}

// =============================================================================
// MAIN TEST SUITE
// =============================================================================

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSalesRepository fakeSalesRepo;
  late FakeClientRepository fakeClientRepo;
  late FakePrinterService fakePrinterService;
  late CartController cartController;

  // Catálogo base para pruebas de cerrajería
  late Product llaveAlbaR52;
  late Product llaveJmaPhi52;
  late Product llaveIlco1145;
  late Product servicioDuplicado;
  late Product cerraduraPhillips;
  late Product pilaCr2032;
  late Cliente clienteCerrajero;
  late Cliente clienteTaller;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'mayoreo_automatico_habilitado': 'true',
      'mayoreo_umbral_global': '5.0',
      'credito_clientes_habilitado': 'true',
      'regla_estricta_redondeo': 'true',
    });

    BusinessConfig.current = const BusinessConfig(
      creditoClientesHabilitado: true,
      mayoreoAutoEnabled: true,
      mayoreoUmbralGlobal: 5.0,
    );
    BusinessConfig.notifier.value = BusinessConfig.current;

    llaveAlbaR52 = Product(
      id: 'prod-alba-r52',
      sku: 'R-52',
      codigoBarras: '750100010052',
      nombre: 'Llave Virgen Alba R52',
      descripcion: 'Llave forja latón compatible Phillips',
      marca: 'Alba',
      ubicacion: 'Gaveta A-12',
      departamento: 'Residencial',
      codigoEquivalencia: 'R52',
      precioCompra: 4.00,
      precioVenta: 15.00,
      precioCerrajero: 10.00,
      precioTaller: 12.00,
      precioMayoreo: 8.00,
      cantidadMayoreo: 5.0,
      stockActual: 20.0,
      stockMinimo: 5.0,
    );

    llaveJmaPhi52 = Product(
      id: 'prod-jma-phi52',
      sku: 'PHI-52',
      codigoBarras: '8420000052',
      nombre: 'Llave JMA PHI-52',
      descripcion: 'Llave forja acero compatible Phillips',
      marca: 'JMA',
      ubicacion: 'Gaveta A-14',
      departamento: 'Residencial',
      codigoEquivalencia: 'R52',
      precioCompra: 6.00,
      precioVenta: 18.00,
      precioCerrajero: 12.00,
      precioTaller: 14.00,
      precioMayoreo: 10.00,
      cantidadMayoreo: 5.0,
      stockActual: 15.0,
      stockMinimo: 3.0,
    );

    llaveIlco1145 = Product(
      id: 'prod-ilco-1145',
      sku: '1145',
      codigoBarras: '0364481145',
      nombre: 'Llave Ilco 1145',
      descripcion: 'Llave americana compatible Phillips',
      marca: 'Ilco',
      ubicacion: 'Gaveta A-15',
      departamento: 'Residencial',
      codigoEquivalencia: 'R52',
      precioCompra: 7.00,
      precioVenta: 20.00,
      precioCerrajero: 14.00,
      precioTaller: 16.00,
      precioMayoreo: 11.00,
      cantidadMayoreo: 5.0,
      stockActual: 8.0,
      stockMinimo: 2.0,
    );

    servicioDuplicado = Product(
      id: 'serv-dup-residencial',
      sku: 'SRV-DUP-RES',
      nombre: 'Duplicado Llave Residencial',
      descripcion: 'Corte y duplicado tradicional en máquina de disco',
      marca: 'Servicio Propio',
      departamento: 'Servicios',
      departamentosAplicables: 'Residencial,Candados',
      precioCompra: 0.0,
      precioVenta: 25.00,
      precioCerrajero: 18.00,
      precioTaller: 20.00,
      precioMayoreo: 15.00,
      stockActual: 9999.0,
      esServicio: true,
    );

    cerraduraPhillips = Product(
      id: 'prod-cerr-phil-x500',
      sku: 'X500',
      codigoBarras: '750100099500',
      nombre: 'Cerradura Phillips Sobreponer X-500',
      descripcion: 'Cerradura de alta seguridad con cilindro latón',
      marca: 'Phillips',
      ubicacion: 'Estante B-03',
      departamento: 'Cerraduras',
      precioCompra: 220.00,
      precioVenta: 450.00,
      precioCerrajero: 380.00,
      precioTaller: 400.00,
      precioMayoreo: 340.00,
      cantidadMayoreo: 3.0,
      stockActual: 6.0,
      stockMinimo: 2.0,
    );

    pilaCr2032 = Product(
      id: 'prod-pila-cr2032',
      sku: 'CR2032',
      codigoBarras: '041333420320',
      nombre: 'Pila de Litio Energizer CR-2032',
      descripcion: 'Pila botón de 3V para control automotriz',
      marca: 'Energizer',
      ubicacion: 'Mostrador Vitrina C',
      departamento: 'Pilas y Controles',
      precioCompra: 12.00,
      precioVenta: 35.00,
      precioCerrajero: 25.00,
      precioTaller: 28.00,
      precioMayoreo: 20.00,
      stockActual: 3.0,
      stockMinimo: 5.0,
    );

    clienteCerrajero = Cliente(
      id: 'CLI-CER-001',
      nombre: 'Cerrajería El Maestro Juan',
      telefono: '5512345678',
      tarifaPreferencial: 'Cerrajero',
      limiteCredito: 2000.0,
      saldoDeudor: 500.0,
      activo: true,
    );

    clienteTaller = Cliente(
      id: 'CLI-TAL-002',
      nombre: 'Taller Mecánico Automotriz San Pedro',
      telefono: '5587654321',
      tarifaPreferencial: 'Taller',
      limiteCredito: 1000.0,
      saldoDeudor: 900.0,
      activo: true,
    );

    fakeSalesRepo = FakeSalesRepository([
      llaveAlbaR52,
      llaveJmaPhi52,
      llaveIlco1145,
      servicioDuplicado,
      cerraduraPhillips,
      pilaCr2032,
    ]);

    fakeClientRepo = FakeClientRepository([
      clienteCerrajero,
      clienteTaller,
    ]);

    fakePrinterService = FakePrinterService();
    cartController = CartController(salesRepository: fakeSalesRepo);
  });

  // ===========================================================================
  // TEST SUITE 1: REGLAS EXACTAS DE REDONDEO EN EFECTIVO VS COBRO ELECTRÓNICO
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 1: Redondeo Comercial de Centavos y Liquidación Checkout', () {
    test('1.1. Verificación matemática exacta de los 3 rangos comerciales en efectivo', () {
      // 1. Entero exacto (.00)
      expect(calcularRedondeoEfectivo(10.00), 10.00);
      expect(calcularAjusteRedondeo(10.00), 0.00);

      // 2. Rango inferior (<= .10): baja a la cantidad cerrada entera
      expect(calcularRedondeoEfectivo(10.05), 10.00);
      expect(calcularAjusteRedondeo(10.05), -0.05);

      expect(calcularRedondeoEfectivo(10.08), 10.00);
      expect(calcularAjusteRedondeo(10.08), -0.08);

      expect(calcularRedondeoEfectivo(10.10), 10.00);
      expect(calcularAjusteRedondeo(10.10), -0.10);

      // 3. Rango medio (> .10 && <= .60): se cierra en 50 centavos (.50)
      expect(calcularRedondeoEfectivo(10.11), 10.50);
      expect(calcularAjusteRedondeo(10.11), 0.39);

      expect(calcularRedondeoEfectivo(10.40), 10.50);
      expect(calcularAjusteRedondeo(10.40), 0.10);

      expect(calcularRedondeoEfectivo(10.50), 10.50);
      expect(calcularAjusteRedondeo(10.50), 0.00);

      expect(calcularRedondeoEfectivo(10.60), 10.50);
      expect(calcularAjusteRedondeo(10.60), -0.10);

      // 4. Rango superior (> .60): sube a la cantidad cerrada entera superior
      expect(calcularRedondeoEfectivo(10.61), 11.00);
      expect(calcularAjusteRedondeo(10.61), 0.39);

      expect(calcularRedondeoEfectivo(10.85), 11.00);
      expect(calcularAjusteRedondeo(10.85), 0.15);

      expect(calcularRedondeoEfectivo(10.99), 11.00);
      expect(calcularAjusteRedondeo(10.99), 0.01);
    });

    testWidgets('1.2. CheckoutDialog: Pago exclusivo en efectivo aplica ajuste de redondeo y notas de ticket', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Crear venta con total de $18.08 (debe redondear a $18.00 con ajuste -$0.08)
      cartController.addCommonArticle(18.08, description: 'Copia Especial');
      expect(cartController.total, 18.08);

      CheckoutResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await showDialog<CheckoutResult>(
                    context: ctx,
                    builder: (_) => CheckoutDialog(
                      cartController: cartController,
                      corteCajaId: 'CORTE-TEST-001',
                      clientRepository: fakeClientRepo,
                    ),
                  );
                },
                child: const Text('Abrir Cobro'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Cobro'));
      await tester.pumpAndSettle();

      // Verificar que el diálogo abrió con el total redondeado sugerido ($18.00)
      expect(find.text('LIQUIDACIÓN DE TICKET'), findsOneWidget);
      expect(find.text('Redondeo en efectivo (.10 / .50 / .60)'), findsOneWidget);
      expect(find.text(r'$18.00'), findsWidgets);

      // Ingresar nota de ticket
      final notesFinder = find.widgetWithText(TextField, '📝 Notas / Observaciones en el Ticket (Opcional):');
      await tester.enterText(notesFinder, 'Cliente solicita entrega en 2 horas');
      await tester.pumpAndSettle();

      // Pagar con billete de $20.00
      final cashFinder = find.widgetWithText(TextField, 'Efectivo');
      await tester.enterText(cashFinder, '20.00');
      await tester.pumpAndSettle();

      // Cambio esperado: $20.00 - $18.00 = $2.00
      expect(find.text('Cambio a Entregar:'), findsOneWidget);
      expect(find.text(r'$2.00'), findsOneWidget);

      // Presionar botón Registrar Cobro
      final payBtn = find.widgetWithText(ElevatedButton, 'COBRAR [ENTER]');
      await tester.tap(payBtn);
      await tester.pumpAndSettle();

      // Validar resultado de CheckoutResult
      expect(result, isNotNull);
      expect(result!.totalFinal, 18.00);
      expect(result!.ajusteRedondeo, -0.08);
      expect(result!.cambio, 2.00);
      expect(result!.notasTicket, 'Cliente solicita entrega en 2 horas');
      expect(cartController.isEmpty, true);

      // Validar request procesada en SalesRepository
      expect(fakeSalesRepo.lastTransactionRequest, isNotNull);
      expect(fakeSalesRepo.lastTransactionRequest!.total, 18.00);
      expect(fakeSalesRepo.lastTransactionRequest!.ajusteRedondeo, -0.08);
      expect(fakeSalesRepo.lastTransactionRequest!.notasTicket, 'Cliente solicita entrega en 2 horas');
    });

    testWidgets('1.3. CheckoutDialog: Pago con tarjeta o transferencia desactiva redondeo (cobro exacto de centavos)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      cartController.addCommonArticle(18.08, description: 'Copia Electrónica');
      expect(cartController.total, 18.08);

      CheckoutResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await showDialog<CheckoutResult>(
                    context: ctx,
                    builder: (_) => CheckoutDialog(
                      cartController: cartController,
                      corteCajaId: 'CORTE-TEST-001',
                      clientRepository: fakeClientRepo,
                    ),
                  );
                },
                child: const Text('Abrir Cobro'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Cobro'));
      await tester.pumpAndSettle();

      // Limpiar efectivo y pagar con tarjeta
      final cashFinder = find.widgetWithText(TextField, 'Efectivo');
      await tester.enterText(cashFinder, '0.00');
      await tester.pumpAndSettle();

      final cardFinder = find.widgetWithText(TextField, 'Tarjeta Débito/Crédito');
      await tester.enterText(cardFinder, '18.08');
      await tester.pumpAndSettle();

      // Al no ser efectivo exclusivo, el total a pagar es el exacto ($18.08), sin ajuste
      expect(find.text(r'$18.08'), findsWidgets);

      final payBtn = find.widgetWithText(ElevatedButton, 'COBRAR [ENTER]');
      await tester.tap(payBtn);
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.totalFinal, 18.08);
      expect(result!.ajusteRedondeo, 0.00);
      expect(result!.cambio, 0.00);
      expect(result!.pagos.first.metodo, 'tarjeta');
      expect(result!.pagos.first.monto, 18.08);
    });

    testWidgets('1.4. CheckoutDialog: Blindaje de sobrepago electrónico y límites de crédito', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      cartController.addCommonArticle(100.00, description: 'Reparación Especial');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog(
                  context: ctx,
                  builder: (_) => CheckoutDialog(
                    cartController: cartController,
                    corteCajaId: 'CORTE-TEST-001',
                    clientRepository: fakeClientRepo,
                  ),
                ),
                child: const Text('Abrir Cobro'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Cobro'));
      await tester.pumpAndSettle();

      // 1. Prohibir cambio en efectivo sobre pagos con tarjeta
      final cashFinder = find.widgetWithText(TextField, 'Efectivo');
      await tester.enterText(cashFinder, '0.00');
      final cardFinder = find.widgetWithText(TextField, 'Tarjeta Débito/Crédito');
      await tester.enterText(cardFinder, '150.00'); // Intenta sobrepagar $150 sobre $100
      await tester.pumpAndSettle();

      expect(find.textContaining('excede el total a pagar'), findsOneWidget);
      final payBtn = find.widgetWithText(ElevatedButton, 'COBRAR [ENTER]');
      expect(tester.widget<ElevatedButton>(payBtn).enabled, false);

      // 2. Prohibir crédito a "Público en General" (campo deshabilitado)
      expect(find.textContaining('Deshabilitado: Público General'), findsOneWidget);
    });
  });

  // ===========================================================================
  // TEST SUITE 2: SINCRONIZACIÓN DE 4 NIVELES DE PRECIO, MAYOREO Y DESCUENTOS (%)
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 2: Sincronización de Precios, Mayoreo Automático y Descuentos', () {
    test('2.1. 4 Niveles de precio en línea individual (Público, Cerrajero, Taller, Mayoreo)', () {
      cartController.addProduct(cerraduraPhillips, quantity: 1.0);
      final item = cartController.items.first;

      // Público: $450
      expect(item.precioHistorico, 450.00);
      expect(item.etiquetaPrecio, 'Público');

      // Cerrajero: $380
      cartController.changeItemPriceTier(item.id, 380.00, 'Cerrajero');
      expect(cartController.items.first.precioHistorico, 380.00);
      expect(cartController.items.first.etiquetaPrecio, 'Cerrajero');

      // Taller: $400
      cartController.changeItemPriceTier(item.id, 400.00, 'Taller');
      expect(cartController.items.first.precioHistorico, 400.00);
      expect(cartController.items.first.etiquetaPrecio, 'Taller');

      // Mayoreo: $340
      cartController.changeItemPriceTier(item.id, 340.00, 'Mayoreo');
      expect(cartController.items.first.precioHistorico, 340.00);
      expect(cartController.items.first.etiquetaPrecio, 'Mayoreo');
    });

    test('2.2. Disparo de Mayoreo Automático al alcanzar umbral por volumen', () {
      cartController.setMayoreoConfig(autoEnabled: true, umbral: 5.0);

      // Llave Alba tiene cantidadMayoreo = 5.0 y precioMayoreo = 8.00 (Público = 15.00)
      cartController.addProduct(llaveAlbaR52, quantity: 2.0);
      expect(cartController.items.first.precioHistorico, 15.00);
      expect(cartController.items.first.etiquetaPrecio, 'Público');

      // Incrementar a 5 piezas -> dispara Mayoreo automático
      cartController.updateQuantity(cartController.items.first.id, 5.0);
      expect(cartController.items.first.precioHistorico, 8.00);
      expect(cartController.items.first.etiquetaPrecio, 'Mayoreo');
      expect(cartController.items.first.totalLinea, 40.00); // 5 x $8.00

      // Conmutar interruptor rápido de mayoreo lo desactiva y vuelve a menudeo
      cartController.toggleMayoreoAuto();
      expect(cartController.items.first.precioHistorico, 15.00);
      expect(cartController.items.first.etiquetaPrecio, 'Público');
      expect(cartController.items.first.totalLinea, 75.00); // 5 x $15.00
    });

    test('2.3. Aplicación de Precio Manual y Porcentajes de Descuento (%) por partida', () {
      cartController.addProduct(llaveAlbaR52, quantity: 2.0);
      final item = cartController.items.first;

      // Aplicar precio manual $12.00 con 10% de descuento
      // Base: 2 x $12.00 = $24.00; Descuento 10%: $2.40; Total: $21.60
      cartController.applyItemPriceAndDiscount(
        detailItemId: item.id,
        newUnitPrice: 12.00,
        tierLabel: 'Manual',
        discountPercent: 10.0,
      );

      final updated = cartController.items.first;
      expect(updated.precioHistorico, 12.00);
      expect(updated.descuentoLinea, 2.40);
      expect(updated.totalLinea, 21.60);
      expect(updated.etiquetaPrecio, 'Manual -10%');
      expect(cartController.total, 21.60);
    });

    testWidgets('2.4. UnifiedPricingDialog: Modal unificado aplica masivamente a todo el ticket', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      cartController.addProduct(llaveAlbaR52, quantity: 2.0); // Público $15, Cerrajero $10
      cartController.addProduct(cerraduraPhillips, quantity: 1.0); // Público $450, Cerrajero $380

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => UnifiedPricingDialog.show(
                  context: ctx,
                  cartController: cartController,
                  isGlobal: true,
                ),
                child: const Text('Abrir Precios Globales'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Precios Globales'));
      await tester.pumpAndSettle();

      expect(find.text('Precios y Descuento Masivo'), findsOneWidget);

      // Seleccionar nivel Cerrajero
      final cerrajeroChip = find.text('Colega Cerrajero');
      await tester.tap(cerrajeroChip);
      await tester.pumpAndSettle();

      // Seleccionar descuento de -10%
      final descChip = find.text('-10%');
      await tester.tap(descChip);
      await tester.pumpAndSettle();

      // Presionar APLICAR CAMBIOS
      final applyBtn = find.text('Aplicar a Todo el Ticket [Enter]');
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      // Validar partidas:
      // Item 1 (Llave Alba): 2 pzas x $10.00 = $20.00; -10% = $2.00; Total = $18.00
      expect(cartController.items[0].precioHistorico, 10.00);
      expect(cartController.items[0].descuentoLinea, 2.00);
      expect(cartController.items[0].totalLinea, 18.00);
      expect(cartController.items[0].etiquetaPrecio, 'Cerrajero -10%');

      // Item 2 (Cerradura): 1 pza x $380.00 = $380.00; -10% = $38.00; Total = $342.00
      expect(cartController.items[1].precioHistorico, 380.00);
      expect(cartController.items[1].descuentoLinea, 38.00);
      expect(cartController.items[1].totalLinea, 342.00);
      expect(cartController.items[1].etiquetaPrecio, 'Cerrajero -10%');

      // Total general: $18.00 + $342.00 = $360.00
      expect(cartController.total, 360.00);
    });
  });

  // ===========================================================================
  // TEST SUITE 3: VINCULACIÓN DINÁMICA DE SERVICIOS Y EDICIÓN EN VIVO
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 3: Servicios Dinámicos, Creación al Vuelo y Edición en Vivo', () {
    test('3.1. addDynamicServiceItem calcula costo real del insumo y oculta datos sensibles', () {
      cartController.addDynamicServiceItem(
        service: servicioDuplicado,
        insumo: llaveAlbaR52,
        precioCobrado: 30.00,
        etiquetaPrecio: 'Público',
        cantidadInsumoConsumida: 1.0,
      );

      final item = cartController.items.first;
      expect(item.esServicio, true);
      expect(item.hasDynamicInsumo, true);
      expect(item.insumoUtilizadoId, llaveAlbaR52.id);
      expect(item.cantidadInsumoConsumida, 1.0);
      expect(item.precioHistorico, 30.00);

      // Costo histórico real del insumo ($4.00 de la llave Alba) para margen de utilidad
      expect(item.costoHistorico, 4.00);

      // Título comercial limpio
      expect(item.nombre, contains('Duplicado Llave Residencial'));
      expect(item.nombre, contains('Llave Virgen Alba R52'));
      // No debe contener la palabra Gaveta ni el costo
      expect(item.nombre.contains('Gaveta'), false);
    });

    test('3.2. updateServiceLine actualiza precio, piezas de insumo y recalibra costo real', () {
      cartController.addDynamicServiceItem(
        service: servicioDuplicado,
        insumo: llaveAlbaR52,
        precioCobrado: 30.00,
        etiquetaPrecio: 'Público',
        cantidadInsumoConsumida: 1.0,
      );

      final item = cartController.items.first;

      // El cerrajero ajusta la partida en vivo a 2 servicios con 2 llaves a $28.00 c/u
      cartController.updateServiceLine(
        detailItemId: item.id,
        newUnitPrice: 28.00,
        newQuantity: 2.0,
        newCantidadInsumoConsumida: 2.0,
        newTierLabel: 'Cerrajero',
      );

      final updated = cartController.items.first;
      expect(updated.cantidad, 2.0);
      expect(updated.precioHistorico, 28.00);
      expect(updated.cantidadInsumoConsumida, 2.0);
      expect(updated.totalLinea, 56.00);
      expect(updated.etiquetaPrecio, 'Cerrajero');
      // Costo unitario real = (4.00 * 2.0) / 2.0 = 4.00
      expect(updated.costoHistorico, 4.00);
    });

    testWidgets('3.3. ProductOrServiceActionDialog: Creación de servicio personalizado al momento', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      ProductOrServiceResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await ProductOrServiceActionDialog.show(
                    context: ctx,
                    product: llaveAlbaR52,
                    salesRepository: fakeSalesRepo,
                  );
                },
                child: const Text('Abrir Acción'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Acción'));
      await tester.pumpAndSettle();

      // Modal abre en paso 1: Seleccionar "🛠️ Aplicar Servicio"
      final servicioOption = find.text('🛠️ Aplicar Servicio');
      await tester.tap(servicioOption);
      await tester.pumpAndSettle();

      // Botón para crear servicio personalizado
      final customSrvBtn = find.textContaining('Personalizado');
      await tester.tap(customSrvBtn);
      await tester.pumpAndSettle();

      // Formulario de servicio personalizado
      expect(find.textContaining('Servicio Exprés con insumo'), findsOneWidget);

      final nameFinder = find.widgetWithText(TextField, 'Nombre del Servicio *');
      await tester.enterText(nameFinder, 'Copia Especial Con Desgaste');

      final priceFinder = find.widgetWithText(TextField, 'Precio Público *');
      await tester.enterText(priceFinder, '60.00');

      // Marcar como persistente para que guarde en el catálogo de SQLite
      final persistSegmentFinder = find.text('💾 Guardar servicio');
      await tester.tap(persistSegmentFinder);
      await tester.pumpAndSettle();

      // Confirmar y agregar al ticket
      final confirmBtn = find.text('Agregar al Ticket [Enter]');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.isService, true);
      expect(result!.servicePrice, 60.00);
      expect(result!.selectedService!.nombre, 'Copia Especial Con Desgaste');
      // Debe haberse persistido en el repositorio
      expect(fakeSalesRepo.savedCustomServices.length, 1);
      expect(fakeSalesRepo.savedCustomServices.first.nombre, 'Copia Especial Con Desgaste');
    });
  });

  // ===========================================================================
  // TEST SUITE 4: ALERTA SOFT-STOP DE INVENTARIO INSUFICIENTE
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 4: Soft-Stop de Inventario Insuficiente', () {
    testWidgets('4.1. InsufficientStockDialog: Opción Ajustar al Límite vs Vender en Negativo', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      InsufficientStockDecision? decision;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  decision = await InsufficientStockDialog.show(
                    context: ctx,
                    productName: pilaCr2032.nombre,
                    currentStock: 3.0,
                    requestedQuantity: 5.0,
                    location: pilaCr2032.ubicacion,
                  );
                },
                child: const Text('Mostrar Alerta Stock'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Mostrar Alerta Stock'));
      await tester.pumpAndSettle();

      expect(find.text('Inventario Insuficiente'), findsOneWidget);
      expect(find.text('Existencia actual en sistema:'), findsOneWidget);
      expect(find.text('3 pzs'), findsWidgets);
      expect(find.text('Cantidad solicitada:'), findsOneWidget);
      expect(find.text('5 pzs'), findsWidgets);
      expect(find.textContaining('Mostrador Vitrina C'), findsOneWidget);

      // 1. Probar botón "No continuar / Ajustar"
      final adjustBtn = find.textContaining('No continuar / Ajustar');
      await tester.tap(adjustBtn);
      await tester.pumpAndSettle();

      expect(decision, InsufficientStockDecision.adjustToLimit);
    });

    test('4.2. getReservedQuantityInCart consolida stock reservado de ventas directas y servicios', () {
      // 1. Venta directa de 2 llaves
      cartController.addProduct(llaveAlbaR52, quantity: 2.0);
      expect(cartController.getReservedQuantityInCart(llaveAlbaR52.id), 2.0);

      // 2. Servicio que consume 3 llaves Alba adicionales
      cartController.addDynamicServiceItem(
        service: servicioDuplicado,
        insumo: llaveAlbaR52,
        precioCobrado: 25.00,
        etiquetaPrecio: 'Público',
        cantidadInsumoConsumida: 3.0,
      );

      // Total reservado = 2 + 3 = 5 llaves
      expect(cartController.getReservedQuantityInCart(llaveAlbaR52.id), 5.0);
    });
  });

  // ===========================================================================
  // TEST SUITE 5: BÚSQUEDA AVANZADA [F1] Y FILTRO CLICKEABLE DE MOLDE
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 5: Búsqueda Avanzada [F1] y Filtro de Molde 🔗', () {
    test('5.1. Repositorio filtra por Molde (Cross-Reference) con prefijo molde:', () async {
      final results = await fakeSalesRepo.searchProductsAdvanced('molde:R52');
      // Debe encontrar todas las llaves equivalentes del molde R52 (Alba R52, JMA PHI-52, Ilco 1145)
      expect(results.length, 3);
      expect(results.any((p) => p.sku == 'R-52'), true);
      expect(results.any((p) => p.sku == 'PHI-52'), true);
      expect(results.any((p) => p.sku == '1145'), true);
    });

    testWidgets('5.2. AdvancedProductSearchDialog: Click en Chip de Molde filtra alternativas de molde', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      Product? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  selected = await AdvancedProductSearchDialog.show(
                    context: ctx,
                    salesRepository: fakeSalesRepo,
                    initialQuery: 'Alba',
                  );
                },
                child: const Text('Abrir Búsqueda F1'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Búsqueda F1'));
      await tester.pumpAndSettle();

      // Debe mostrar la Llave Alba con su chip de molde
      expect(find.text('Molde: R52'), findsOneWidget);

      // Hacer tap sobre el chip de molde
      final moldChipFinder = find.byKey(const Key('mold_R52'));
      await tester.tap(moldChipFinder);
      await tester.pumpAndSettle();

      // El campo de texto de búsqueda se actualizó a molde:R52
      final searchInput = find.byType(TextField);
      expect(tester.widget<TextField>(searchInput).controller!.text, 'molde:R52');

      // Ahora la tabla muestra los 3 modelos equivalentes
      expect(find.text('Llave Virgen Alba R52'), findsOneWidget);
      expect(find.text('Llave JMA PHI-52'), findsOneWidget);
      expect(find.text('Llave Ilco 1145'), findsOneWidget);

      // Doble tap en la fila de JMA PHI-52 para seleccionarlo
      await tester.tap(find.text('Llave JMA PHI-52'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Llave JMA PHI-52'));
      await tester.pumpAndSettle();

      expect(selected, isNotNull);
      expect(selected!.sku, 'PHI-52');
    });
  });

  // ===========================================================================
  // TEST SUITE 6: COTIZACIÓN PROFORMA [F8] (QuoteDialog)
  // ===========================================================================
  group('QA SPRINT 3 - Módulo 6: Cotización Proforma [F8] y Ocultamiento de Costos', () {
    testWidgets('6.1. QuoteDialog: Vista formal proforma, ocultamiento estricto de costos e impresión', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      cartController.addProduct(cerraduraPhillips, quantity: 1.0);
      cartController.addDynamicServiceItem(
        service: servicioDuplicado,
        insumo: llaveAlbaR52,
        precioCobrado: 30.00,
        etiquetaPrecio: 'Público',
        cantidadInsumoConsumida: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => QuoteDialog.show(
                  ctx,
                  items: cartController.items,
                  subtotal: cartController.subtotal,
                  descuentoTotal: cartController.descuentoTotal,
                  total: cartController.total,
                  nombreNegocio: 'CARprog Cerrajería',
                  clienteNombre: 'Cerrajería El Maestro Juan',
                  printerService: fakePrinterService,
                ),
                child: const Text('Abrir Cotización'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Cotización'));
      await tester.pumpAndSettle();

      // Verificar presentación comercial
      expect(find.text('Ticket Digital de Cotización'), findsOneWidget);
      expect(find.text('CARprog Cerrajería'), findsOneWidget);
      expect(find.text('Cerradura Phillips Sobreponer X-500'), findsOneWidget);
      expect(find.textContaining('Duplicado Llave Residencial'), findsOneWidget);

      // Verificación estricta de seguridad comercial: NO exponer costo ni gaveta en la cotización
      expect(find.textContaining('Gaveta A-12'), findsNothing);
      expect(find.textContaining('Costo:'), findsNothing);
      expect(find.textContaining(r'$220.00'), findsNothing); // Costo de compra de la cerradura

      // Verificar total con número a letras
      expect(find.text(r'$480.00'), findsWidgets); // 450 + 30 = 480
      expect(find.textContaining('CUATROCIENTOS OCHENTA PESOS'), findsOneWidget);

      // Enviar a imprimir ticket térmico de cotización
      final printBtn = find.text('🖨️ Imprimir');
      await tester.tap(printBtn);
      await tester.pumpAndSettle();

      expect(fakePrinterService.printedTickets.length, 1);
      final printed = fakePrinterService.printedTickets.first;
      expect(printed.mensajeSuperior, contains('COTIZACIÓN INFORMATIVA'));
      expect(printed.clienteNombre, 'Cerrajería El Maestro Juan');
      expect(printed.total, 480.00);
    });
  });
}

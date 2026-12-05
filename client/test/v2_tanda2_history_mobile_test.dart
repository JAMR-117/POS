import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';

class _FakeSalesRepoForHistory extends SalesRepository {
  final List<SaleRecord> sales;
  final List<SaleDetailItem> details;

  _FakeSalesRepoForHistory(this.sales, this.details)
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

void main() {
  String? copiedClipboardText;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() {
    copiedClipboardText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copiedClipboardText = args['text'] as String?;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  final sampleSale = SaleRecord(
    id: 'V-HIST-1',
    corteCajaId: 'CORTE-1',
    folioTicket: 'TK-5501',
    clienteNombre: 'Juan Pérez',
    cajero: 'Miguel',
    subtotal: 70.0,
    descuentoTotal: 0.0,
    total: 70.0,
    ajusteRedondeo: 0.0,
    pagosDesglose: const [
      {'metodo': 'Efectivo', 'monto': 70.0},
    ],
    fechaVenta: DateTime.now(),
    estatus: 'completado',
    notasTicket: 'Llave entregada probada',
  );

  final sampleDetails = [
    SaleDetailItem(
      id: 'D-1',
      productoId: 'PROD-R1',
      sku: 'R1',
      nombre: 'Llave Virgen R1',
      descripcion: 'Llave Virgen R1',
      cantidad: 2,
      precioHistorico: 35.0,
      costoHistorico: 6.0,
      totalLinea: 70.0,
    ),
  ];

  testWidgets('1. SalesHistoryScreen en móvil (390x844): KPIs 2x2 visibles, modal detalle y Copiar ticket', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final auth = AuthController(userRepository: UserRepository(dbHelper: DatabaseHelper.instance));
    final repo = _FakeSalesRepoForHistory([sampleSale], sampleDetails);

    await tester.pumpWidget(
      MaterialApp(
        home: SalesHistoryScreen(
          authController: auth,
          salesRepository: repo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // Verificar KPIs móviles visibles
    expect(find.text('Ventas Totales'), findsOneWidget);
    expect(find.text('Entradas'), findsOneWidget);
    expect(find.text('Salidas'), findsOneWidget);
    expect(find.text('Balance'), findsOneWidget);

    // Cambiar a pestaña Ventas y Tickets (asegurando visibilidad en TabBar desplazable) y tocar el ticket
    await tester.ensureVisible(find.textContaining('Ventas y Tickets'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Ventas y Tickets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TK-5501'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('SKU: R1'), findsOneWidget);
    expect(find.textContaining('P.U. \$35.00'), findsOneWidget);
    expect(find.byKey(const Key('mobile_ticket_actions_menu')), findsOneWidget);

    // Abrir menú desplegable y verificar opciones + pulsar Copiar ticket
    await tester.tap(find.byKey(const Key('mobile_ticket_actions_menu')));
    await tester.pumpAndSettle();
    expect(find.text('Reimprimir ticket'), findsOneWidget);
    expect(find.text('Copiar ticket'), findsWidgets);
    expect(find.text('Devolución / Cambio'), findsOneWidget);
    expect(find.text('Cancelar venta'), findsOneWidget);

    await tester.tap(find.text('Copiar ticket').last);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));

    expect(tester.takeException(), isNull);
    expect(find.text('Ticket copiado'), findsOneWidget);
    expect(copiedClipboardText, isNotNull);
    expect(copiedClipboardText, contains('TK-5501'));
    expect(copiedClipboardText, contains('[R1] Llave Virgen R1'));
    expect(copiedClipboardText, contains('2 x \$35.00'));
  });

  testWidgets('2. SalesHistoryScreen en escritorio (1440x900): conserva KPIs 4 columnas y botón Copiar ticket', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final auth = AuthController(userRepository: UserRepository(dbHelper: DatabaseHelper.instance));
    final repo = _FakeSalesRepoForHistory([sampleSale], sampleDetails);

    await tester.pumpWidget(
      MaterialApp(
        home: SalesHistoryScreen(
          authController: auth,
          salesRepository: repo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ventas Netas Totales'), findsOneWidget);
    expect(find.text('Balance Neto en Caja'), findsOneWidget);

    await tester.tap(find.textContaining('Ventas y Tickets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TK-5501'));
    await tester.pumpAndSettle();

    expect(find.text('Copiar ticket'), findsOneWidget);
    expect(find.text('Reimprimir'), findsOneWidget);
  });
}

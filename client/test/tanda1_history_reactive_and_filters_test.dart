import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';

class _FakeReactiveSalesRepository extends SalesRepository {
  final List<SaleRecord> sales = [];
  final List<Map<String, dynamic>> cashMovements = [];
  int loadCalls = 0;

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async {
    loadCalls++;
    return sales.where((s) {
      if (startDate != null && s.fechaVentaLocal.isBefore(startDate)) return false;
      if (endDate != null && s.fechaVentaLocal.isAfter(endDate)) return false;
      if (estatus != null && estatus != 'todos' && s.estatus != estatus) return false;
      if (query.isNotEmpty &&
          !s.folioTicket.toLowerCase().contains(query.toLowerCase()) &&
          !s.clienteNombre.toLowerCase().contains(query.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getInventoryMovements({
    DateTime? startDate,
    DateTime? endDate,
    String? query,
    int limit = 300,
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getCashMovements({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => List<Map<String, dynamic>>.from(cashMovements);

  @override
  Future<List<Map<String, dynamic>>> getCreditPayments({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => [];
}

class _FakeUserRepo extends UserRepository {
  @override
  Future<UserModel?> authenticateWithPin(String pin) async => const UserModel(
        id: 'admin-1',
        nombre: 'Administrador',
        pinAcceso: '1234',
        rol: 'admin',
        permisos: UserModel.adminPermissions,
        activo: true,
      );
}

class _FakePrinterService extends PrinterService {
  @override
  PrinterConfig get config => const PrinterConfig();
}

SaleRecord _makeSale({
  required String id,
  required String folio,
  required DateTime fecha,
  required double total,
  String estatus = 'completado',
  String cliente = 'Público en General',
}) {
  return SaleRecord(
    id: id,
    folioTicket: folio,
    total: total,
    fechaVenta: fecha,
    estatus: estatus,
    pagosDesglose: [
      {'metodo': 'efectivo', 'monto': total},
    ],
    clienteNombre: cliente,
    cajero: 'Admin',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthController authCtrl;
  late _FakeReactiveSalesRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessConfig.current = const BusinessConfig();
    authCtrl = AuthController(userRepository: _FakeUserRepo());
    await authCtrl.login('1234');
    repo = _FakeReactiveSalesRepository();
  });

  testWidgets(
    '1. Auto-refresco inmediato al volver a Historial en IndexedStack y por notificación global sin tocar filtros',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      repo.sales.add(_makeSale(id: 's1', folio: 'TK-INIT-01', fecha: now, total: 100.0));

      int activeTab = 1; // 0 = Ventas, 1 = Historial
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Scaffold(
                body: IndexedStack(
                  index: activeTab,
                  children: [
                    const Center(child: Text('Pantalla Ventas')),
                    SalesHistoryScreen(
                      authController: authCtrl,
                      salesRepository: repo,
                      printerService: _FakePrinterService(),
                      isActive: activeTab == 1,
                      showAppBar: false,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inicialmente aparece solo TK-INIT-01 y KPI $100.00
      expect(find.textContaining('TK-INIT-01'), findsWidgets);
      expect(find.text('\$100.00'), findsWidgets);

      // Cambiar a Ventas (Historial queda montado en IndexedStack con isActive: false)
      setHostState(() => activeTab = 0);
      await tester.pumpAndSettle();

      // Se concreta una nueva venta en el repositorio mientras estamos en Ventas
      repo.sales.add(_makeSale(id: 's2', folio: 'TK-NEW-02', fecha: DateTime.now(), total: 250.0));

      // Regresar a Historial SIN tocar ningún filtro
      setHostState(() => activeTab = 1);
      await tester.pumpAndSettle();

      // La nueva venta aparece inmediatamente y el KPI se actualiza a $350.00
      expect(find.textContaining('TK-NEW-02'), findsWidgets);
      expect(find.text('\$350.00'), findsWidgets);

      // También si ocurre una venta/movimiento estando ya en Historial y se notifica
      repo.sales.add(_makeSale(id: 's3', folio: 'TK-LIVE-03', fecha: DateTime.now(), total: 150.0));
      SalesRepository.notifyHistoryChanged();
      await tester.pumpAndSettle();

      expect(find.textContaining('TK-LIVE-03'), findsWidgets);
      expect(find.text('\$500.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  for (final viewport in [
    ('Móvil 390x844', const Size(390, 844)),
    ('Escritorio 1440x900', const Size(1440, 900)),
  ]) {
    testWidgets(
      '2. Barra fija 50/50, menús verticales y color semántico (Azul/Verde/Rojo) sin overflow en ${viewport.$1}',
      (tester) async {
        tester.view.physicalSize = viewport.$2;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now();
        final earlierInMonth = now.day > 1
            ? DateTime(now.year, now.month, 1, 10, 0)
            : DateTime(now.year, now.month, now.day, 9, 0);

        repo.sales.addAll([
          _makeSale(id: 's-ok', folio: 'TK-OK-100', fecha: now, total: 200.0, estatus: 'completado'),
          _makeSale(id: 's-can', folio: 'TK-CAN-200', fecha: now, total: 75.0, estatus: 'cancelado'),
          _makeSale(id: 's-old', folio: 'TK-MES-300', fecha: earlierInMonth, total: 500.0, estatus: 'completado'),
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              authController: authCtrl,
              salesRepository: repo,
              printerService: _FakePrinterService(),
              showAppBar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Verificar que los dos botones fijos ocupan exactamente 50% / 50%
        final periodRect = tester.getRect(find.byKey(const Key('history_period_filter_container')));
        final statusRect = tester.getRect(find.byKey(const Key('history_status_filter_container')));
        expect((periodRect.width - statusRect.width).abs(), lessThanOrEqualTo(1.5));

        Color currentStatusBg() {
          final container = tester.widget<Container>(find.byKey(const Key('history_status_filter_container')));
          final deco = container.decoration! as BoxDecoration;
          return deco.color!;
        }

        // Estado inicial: Todos (Azul #1F4E79)
        expect(currentStatusBg(), const Color(0xFF1F4E79));
        expect(find.textContaining('TK-OK-100'), findsWidgets);
        expect(find.textContaining('TK-CAN-200'), findsWidgets);

        // Abrir menú vertical de Periodo y verificar opciones
        await tester.tap(find.byKey(const Key('history_period_filter_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('period_option_today')), findsOneWidget);
        expect(find.byKey(const Key('period_option_yesterday')), findsOneWidget);
        expect(find.byKey(const Key('period_option_last7Days')), findsOneWidget);
        expect(find.byKey(const Key('period_option_thisMonth')), findsOneWidget);
        expect(find.byKey(const Key('period_option_all')), findsOneWidget);
        expect(find.byKey(const Key('period_option_custom')), findsOneWidget);

        // Seleccionar "Todo el historial"
        await tester.tap(find.byKey(const Key('period_option_all')));
        await tester.pumpAndSettle();
        expect(find.text('Periodo: Todo'), findsOneWidget);
        expect(find.textContaining('TK-MES-300'), findsWidgets);

        // Abrir menú vertical de Estatus y seleccionar Completados (Verde #2E7D32)
        await tester.tap(find.byKey(const Key('history_status_filter_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('status_option_todos')), findsOneWidget);
        expect(find.byKey(const Key('status_option_completado')), findsOneWidget);
        expect(find.byKey(const Key('status_option_cancelado')), findsOneWidget);

        await tester.tap(find.byKey(const Key('status_option_completado')));
        await tester.pumpAndSettle();
        expect(currentStatusBg(), const Color(0xFF2E7D32));
        expect(find.textContaining('TK-OK-100'), findsWidgets);
        expect(find.textContaining('TK-CAN-200'), findsNothing);

        // Cambiar a Cancelados (Rojo #D32F2F)
        await tester.tap(find.byKey(const Key('history_status_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('status_option_cancelado')));
        await tester.pumpAndSettle();
        expect(currentStatusBg(), const Color(0xFFD32F2F));
        expect(find.textContaining('TK-CAN-200'), findsWidgets);
        expect(find.textContaining('TK-OK-100'), findsNothing);

        // Volver a Todos (Azul #1F4E79)
        await tester.tap(find.byKey(const Key('history_status_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('status_option_todos')));
        await tester.pumpAndSettle();
        expect(currentStatusBg(), const Color(0xFF1F4E79));
        expect(find.textContaining('TK-OK-100'), findsWidgets);
        expect(find.textContaining('TK-CAN-200'), findsWidgets);

        expect(tester.takeException(), isNull);
      },
    );
  }
}

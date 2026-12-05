import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';

// Fake Repository para aislar pruebas sin SQLite
class FakeSalesRepositorySprint4 extends SalesRepository {
  final List<SaleRecord> mockSales = [];
  DateTime? lastStartDate;
  DateTime? lastEndDate;
  String? lastQuery;
  String? lastEstatus;

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async {
    lastStartDate = startDate;
    lastEndDate = endDate;
    lastQuery = query;
    lastEstatus = estatus;

    return mockSales.where((s) {
      if (startDate != null && s.fechaVenta.isBefore(startDate)) return false;
      if (endDate != null && s.fechaVenta.isAfter(endDate)) return false;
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
  }) async => [];

  @override
  Future<List<Map<String, dynamic>>> getCreditPayments({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => [];
}

class FakeUserRepositorySprint4 extends UserRepository {
  @override
  Future<UserModel?> authenticateWithPin(String pin) async => const UserModel(
        id: 'admin',
        nombre: 'Administrador',
        pinAcceso: '1234',
        rol: 'admin',
        permisos: UserModel.adminPermissions,
        activo: true,
      );
}

class FakePrinterServiceSprint4 extends PrinterService {
  @override
  PrinterConfig get config => const PrinterConfig();
}

SaleRecord _createMockSale({
  required String id,
  required String folio,
  required DateTime fecha,
  required double total,
  String cliente = 'Cliente Test',
  String estatus = 'completado',
}) {
  return SaleRecord(
    id: id,
    folioTicket: folio,
    total: total,
    fechaVenta: fecha,
    estatus: estatus,
    pagosDesglose: [
      {'metodo': 'efectivo', 'monto': total}
    ],
    clienteNombre: cliente,
  );
}

Future<void> pumpFrames(WidgetTester tester, {int count = 6, Duration duration = const Duration(milliseconds: 50)}) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(duration);
  }
}

Widget _buildTestApp({
  required FakeSalesRepositorySprint4 salesRepo,
  required AuthController authCtrl,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SalesHistoryScreen(
        authController: authCtrl,
        salesRepository: salesRepo,
        printerService: FakePrinterServiceSprint4(),
        showAppBar: false,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('🟢 SPRINT 4 - Certificación QA: Simplificación del Calendario y Filtros en Historial', () {
    late FakeSalesRepositorySprint4 fakeSalesRepo;
    late AuthController authCtrl;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      BusinessConfig.current = const BusinessConfig();

      final userRepo = FakeUserRepositorySprint4();
      authCtrl = AuthController(userRepository: userRepo);
      await authCtrl.login('1234');

      fakeSalesRepo = FakeSalesRepositorySprint4();
    });

    testWidgets('4.1. Filtro de Periodo inicializa en Hoy y muestra los tickets de Hoy', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      fakeSalesRepo.mockSales.add(
        _createMockSale(id: 'TK-TODAY', folio: 'TK-001', fecha: now, total: 350.0),
      );
      fakeSalesRepo.mockSales.add(
        _createMockSale(
          id: 'TK-OLD',
          folio: 'TK-002',
          fecha: now.subtract(const Duration(days: 10)),
          total: 800.0,
        ),
      );

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      // Comprobar presencia de los botones fijos 50/50 de Periodo y Estatus
      expect(find.byKey(const Key('history_period_filter_button')), findsOneWidget);
      expect(find.byKey(const Key('history_status_filter_button')), findsOneWidget);
      expect(find.text('Periodo: Hoy'), findsOneWidget);

      // Comprobar que solo el ticket de hoy está visible en la lista
      expect(find.textContaining('TK-001'), findsOneWidget);
      expect(find.textContaining('TK-002'), findsNothing);

      // Comprobar que los límites enviados al repositorio corresponden al día de hoy
      expect(fakeSalesRepo.lastStartDate?.day, now.day);
      expect(fakeSalesRepo.lastStartDate?.month, now.month);
      expect(fakeSalesRepo.lastStartDate?.year, now.year);
    });

    testWidgets('4.2. Selección de "Este Mes" consulta el mes completo del 1 al último día', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      fakeSalesRepo.mockSales.add(
        _createMockSale(id: 'TK-M1', folio: 'TK-M1', fecha: DateTime(now.year, now.month, 2, 10, 0), total: 100.0),
      );
      fakeSalesRepo.mockSales.add(
        _createMockSale(id: 'TK-M2', folio: 'TK-M2', fecha: DateTime(now.year, now.month, 20, 12, 0), total: 200.0),
      );

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      // Cambiar a "Este Mes" mediante el menú vertical de Periodo
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_thisMonth')));
      await tester.pumpAndSettle();

      // Límites abarcan desde el día 1 hasta fin de mes
      expect(fakeSalesRepo.lastStartDate?.day, 1);
      final lastDayExpected = DateUtils.getDaysInMonth(now.year, now.month);
      expect(fakeSalesRepo.lastEndDate?.day, lastDayExpected);

      // Ambos tickets deben aparecer
      expect(find.textContaining('TK-M1'), findsOneWidget);
      expect(find.textContaining('TK-M2'), findsOneWidget);
    });

    testWidgets('4.3. Opciones verticales de Periodo (Ayer, Últimos 7 días, Este Mes, Todo, Hoy) actualizan consulta', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));

      // 1. "Ayer"
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_yesterday')));
      await tester.pumpAndSettle();
      expect(fakeSalesRepo.lastStartDate?.day, yesterday.day);

      // 2. "Últimos 7 días"
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_last7Days')));
      await tester.pumpAndSettle();
      final expected7Start = now.subtract(const Duration(days: 6));
      expect(fakeSalesRepo.lastStartDate?.day, expected7Start.day);

      // 3. "Este Mes"
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_thisMonth')));
      await tester.pumpAndSettle();
      expect(fakeSalesRepo.lastStartDate?.day, 1);

      // 4. "Todo el historial"
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_all')));
      await tester.pumpAndSettle();
      expect(fakeSalesRepo.lastStartDate, isNull);
      expect(fakeSalesRepo.lastEndDate, isNull);

      // 5. "Hoy"
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_today')));
      await tester.pumpAndSettle();
      expect(fakeSalesRepo.lastStartDate?.day, now.day);
    });

    testWidgets('4.4. Responsividad: Barra fija 50/50 sin RenderFlex overflow en 1280x800', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('history_period_filter_button')), findsOneWidget);
      expect(find.byKey(const Key('history_status_filter_button')), findsOneWidget);
    });
  });
}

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

    testWidgets('4.1. Menús desplegables inicializan con la fecha actual y muestran los tickets de Hoy', (tester) async {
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

      // Comprobar presencia de los menús desplegables Día, Mes y Año
      expect(find.byKey(const Key('dropdown_day_filter')), findsOneWidget);
      expect(find.byKey(const Key('dropdown_month_filter')), findsOneWidget);
      expect(find.byKey(const Key('dropdown_year_filter')), findsOneWidget);

      // Comprobar que solo el ticket de hoy está visible en la lista
      expect(find.textContaining('TK-001'), findsOneWidget);
      expect(find.textContaining('TK-002'), findsNothing);

      // Comprobar que los límites enviados al repositorio corresponden al día de hoy
      expect(fakeSalesRepo.lastStartDate?.day, now.day);
      expect(fakeSalesRepo.lastStartDate?.month, now.month);
      expect(fakeSalesRepo.lastStartDate?.year, now.year);
    });

    testWidgets('4.2. Filtrado por Día específico actualiza la consulta y lista el ticket correspondiente', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      // Ticket en día 5 del mes actual
      const targetDay = 5;
      final dateDay5 = DateTime(now.year, now.month, targetDay, 14, 30);
      fakeSalesRepo.mockSales.add(
        _createMockSale(id: 'TK-DAY5', folio: 'TK-005', fecha: dateDay5, total: 420.0),
      );

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      // Cambiar día mediante el Dropdown
      final dayDropdown = tester.widget<DropdownButton<int?>>(find.byKey(const Key('dropdown_day_filter')));
      dayDropdown.onChanged!(5);
      await pumpFrames(tester);

      // Comprobar que se consultó con fecha del día 5
      expect(fakeSalesRepo.lastStartDate?.day, 5);
      expect(fakeSalesRepo.lastEndDate?.day, 5);
      expect(find.textContaining('TK-005'), findsOneWidget);
    });

    testWidgets('4.3. Selección de "Todo el mes" consulta el mes completo del 1 al último día', (tester) async {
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

      // Cambiar a "Todo el mes" (null) mediante el Dropdown
      final dayDropdown = tester.widget<DropdownButton<int?>>(find.byKey(const Key('dropdown_day_filter')));
      dayDropdown.onChanged!(null);
      await pumpFrames(tester);

      // Límites abarcan desde el día 1 hasta fin de mes
      expect(fakeSalesRepo.lastStartDate?.day, 1);
      final lastDayExpected = DateUtils.getDaysInMonth(now.year, now.month);
      expect(fakeSalesRepo.lastEndDate?.day, lastDayExpected);

      // Ambos tickets deben aparecer
      expect(find.textContaining('TK-M1'), findsOneWidget);
      expect(find.textContaining('TK-M2'), findsOneWidget);
    });

    testWidgets('4.4. Flechas de navegación rápida entre periodos (< y >) avanzan y retroceden días', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final now = DateTime.now();
      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      final initialDay = fakeSalesRepo.lastStartDate!.day;

      // Clic en Flecha Anterior (<)
      await tester.tap(find.byKey(const Key('btn_prev_period')));
      await pumpFrames(tester);

      // Debe haber retrocedido un día
      final expectedPrev = DateTime(now.year, now.month, initialDay).subtract(const Duration(days: 1));
      expect(fakeSalesRepo.lastStartDate?.day, expectedPrev.day);
      expect(fakeSalesRepo.lastStartDate?.month, expectedPrev.month);

      // Clic en Flecha Siguiente (>) dos veces
      await tester.tap(find.byKey(const Key('btn_next_period')));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const Key('btn_next_period')));
      await pumpFrames(tester);

      // Debe haber avanzado un día respecto al día inicial
      final expectedNext = DateTime(now.year, now.month, initialDay).add(const Duration(days: 1));
      expect(fakeSalesRepo.lastStartDate?.day, expectedNext.day);
    });

    testWidgets('4.5. Atajos rápidos (Ayer, Este Mes, Todo el Historial, Hoy) funcionan con 1 clic', (tester) async {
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

      // 1. Clic en "Ayer"
      await tester.tap(find.byKey(const Key('btn_yesterday_filter')));
      await pumpFrames(tester);
      expect(fakeSalesRepo.lastStartDate?.day, yesterday.day);

      // 2. Clic en "Este Mes"
      await tester.tap(find.byKey(const Key('btn_this_month_filter')));
      await pumpFrames(tester);
      expect(fakeSalesRepo.lastStartDate?.day, 1);

      // 3. Clic en "Todo" (sin límites de fecha)
      await tester.tap(find.byKey(const Key('btn_all_history_filter')));
      await pumpFrames(tester);
      expect(fakeSalesRepo.lastStartDate, isNull);
      expect(fakeSalesRepo.lastEndDate, isNull);

      // 4. Clic en "Hoy" (restablece)
      await tester.tap(find.byKey(const Key('btn_today_filter')));
      await pumpFrames(tester);
      expect(fakeSalesRepo.lastStartDate?.day, now.day);
    });

    testWidgets('4.6. Entrada manual de fecha: acepta fecha válida y rechaza fecha inválida sin crasheo', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      // 1. Escribir fecha válida: 15/05/2025
      final manualInput = find.byKey(const Key('input_manual_date'));
      expect(manualInput, findsOneWidget);

      await tester.enterText(manualInput, '15/05/2025');
      await pumpFrames(tester);

      await tester.tap(find.byKey(const Key('btn_apply_manual_date')));
      await pumpFrames(tester);

      // Validar que se actualizó el período
      expect(fakeSalesRepo.lastStartDate?.year, 2025);
      expect(fakeSalesRepo.lastStartDate?.month, 5);
      expect(fakeSalesRepo.lastStartDate?.day, 15);

      // 2. Escribir fecha inválida (31 de febrero de 2025 no existe)
      await tester.enterText(manualInput, '31/02/2025');
      await pumpFrames(tester);

      await tester.tap(find.byKey(const Key('btn_apply_manual_date')));
      await pumpFrames(tester);

      // El sistema debe rechazar la fecha y no cambiar el estado
      expect(find.textContaining('Fecha no válida'), findsOneWidget);
      expect(fakeSalesRepo.lastStartDate?.year, 2025);
      expect(fakeSalesRepo.lastStartDate?.month, 5); // Sigue en mayo, no cambió a febrero inválido
    });

    testWidgets('4.7. Responsividad: Barra de filtros y navegación de fecha sin RenderFlex overflow en 1280x800', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(_buildTestApp(salesRepo: fakeSalesRepo, authCtrl: authCtrl));
      await pumpFrames(tester);

      // Verificar que los controles existen y están renderizados
      expect(find.byKey(const Key('dropdown_day_filter')), findsOneWidget);
      expect(find.byKey(const Key('dropdown_month_filter')), findsOneWidget);
      expect(find.byKey(const Key('dropdown_year_filter')), findsOneWidget);
      expect(find.byKey(const Key('btn_prev_period')), findsOneWidget);
      expect(find.byKey(const Key('btn_next_period')), findsOneWidget);
      expect(find.byKey(const Key('btn_today_filter')), findsOneWidget);
    });
  });
}

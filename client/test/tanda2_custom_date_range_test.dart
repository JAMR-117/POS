import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';

class _FakeCustomRangeSalesRepo extends SalesRepository {
  final List<SaleRecord> sales;
  DateTime? lastStart;
  DateTime? lastEnd;
  String? lastEstatus;

  _FakeCustomRangeSalesRepo(this.sales);

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async {
    lastStart = startDate;
    lastEnd = endDate;
    lastEstatus = estatus;

    final startUtc = startDate?.toUtc();
    final endUtc = endDate?.toUtc();

    return sales.where((s) {
      final saleUtc = s.fechaVenta.toUtc();
      if (startUtc != null && saleUtc.isBefore(startUtc)) return false;
      if (endUtc != null && saleUtc.isAfter(endUtc)) return false;
      if (estatus != null && estatus != 'todos' && s.estatus != estatus) return false;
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

class _FakePrinter extends PrinterService {
  @override
  PrinterConfig get config => const PrinterConfig();
}

SaleRecord _sale({
  required String id,
  required String folio,
  required DateTime fechaLocal,
  required double total,
  String estatus = 'completado',
}) {
  return SaleRecord(
    id: id,
    folioTicket: folio,
    total: total,
    fechaVenta: fechaLocal.toUtc(),
    estatus: estatus,
    pagosDesglose: [
      {'metodo': 'efectivo', 'monto': total},
    ],
    clienteNombre: 'Cliente Test',
    cajero: 'Admin',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthController authCtrl;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessConfig.current = const BusinessConfig();
    authCtrl = AuthController(userRepository: _FakeUserRepo());
    await authCtrl.login('1234');
  });

  for (final vp in [
    ('Móvil 390x844', const Size(390, 844), true),
    ('Escritorio 1440x900', const Size(1440, 900), false),
  ]) {
    testWidgets(
      'Periodo Personalizado (Fecha Inicio y Fin) filtra tickets, actualiza etiqueta y KPIs sin overflow en ${vp.$1}',
      (tester) async {
        tester.view.physicalSize = vp.$2;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final startExpected = today.subtract(const Duration(days: 6));

        final inRangeOkDate = DateTime(
          today.subtract(const Duration(days: 3)).year,
          today.subtract(const Duration(days: 3)).month,
          today.subtract(const Duration(days: 3)).day,
          22, // 22:00 hora local para probar también zona horaria
          0,
        );
        final inRangeCanDate = DateTime(
          today.subtract(const Duration(days: 2)).year,
          today.subtract(const Duration(days: 2)).month,
          today.subtract(const Duration(days: 2)).day,
          14,
          0,
        );
        final outOfRangeDate = today.subtract(const Duration(days: 20));

        final repo = _FakeCustomRangeSalesRepo([
          _sale(id: 's1', folio: 'TK-RANGO-OK', fechaLocal: inRangeOkDate, total: 300.0, estatus: 'completado'),
          _sale(id: 's2', folio: 'TK-RANGO-CAN', fechaLocal: inRangeCanDate, total: 120.0, estatus: 'cancelado'),
          _sale(id: 's3', folio: 'TK-FUERA-20D', fechaLocal: outOfRangeDate, total: 999.0, estatus: 'completado'),
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              authController: authCtrl,
              salesRepository: repo,
              printerService: _FakePrinter(),
              showAppBar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Inicialmente en Hoy: ninguno de hace 2-3 días aparece
        expect(find.textContaining('TK-RANGO-OK'), findsNothing);
        expect(find.textContaining('TK-FUERA-20D'), findsNothing);

        // Abrir menú vertical de Periodo y elegir "Personalizado (Elegir fechas)"
        await tester.tap(find.byKey(const Key('history_period_filter_button')));
        await tester.pumpAndSettle();
        expect(find.text('Personalizado (Elegir fechas)'), findsOneWidget);

        await tester.tap(find.byKey(const Key('period_option_custom')));
        await tester.pumpAndSettle();

        // Confirmar rango en showDateRangePicker (botón "Aplicar")
        expect(find.text('Aplicar'), findsOneWidget);
        await tester.tap(find.text('Aplicar'));
        await tester.pumpAndSettle();

        // Verificar límites exactos (00:00:00 a 23:59:59.999 local)
        expect(repo.lastStart?.year, startExpected.year);
        expect(repo.lastStart?.month, startExpected.month);
        expect(repo.lastStart?.day, startExpected.day);
        expect(repo.lastStart?.hour, 0);
        expect(repo.lastEnd?.year, today.year);
        expect(repo.lastEnd?.month, today.month);
        expect(repo.lastEnd?.day, today.day);
        expect(repo.lastEnd?.hour, 23);
        expect(repo.lastEnd?.minute, 59);

        // Verificar etiqueta compacta en móvil vs completa en escritorio
        final sd = startExpected.day.toString().padLeft(2, '0');
        final sm = startExpected.month.toString().padLeft(2, '0');
        final ed = today.day.toString().padLeft(2, '0');
        final em = today.month.toString().padLeft(2, '0');
        final expectedLabel = vp.$3
            ? '$sd/$sm - $ed/$em'
            : '$sd/$sm/${startExpected.year} - $ed/$em/${today.year}';
        expect(find.text(expectedLabel), findsOneWidget);

        // Verificar tickets dentro del rango vs fuera del rango y KPI $300.00
        expect(find.textContaining('TK-RANGO-OK'), findsWidgets);
        expect(find.textContaining('TK-RANGO-CAN'), findsWidgets);
        expect(find.textContaining('TK-FUERA-20D'), findsNothing);
        expect(find.text('\$300.00'), findsWidgets);

        // Combinar con filtro de Estatus = Completados
        await tester.tap(find.byKey(const Key('history_status_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('status_option_completado')));
        await tester.pumpAndSettle();

        expect(find.textContaining('TK-RANGO-OK'), findsWidgets);
        expect(find.textContaining('TK-RANGO-CAN'), findsNothing);

        // Verificar que al volver a tocar "Personalizado (Elegir fechas)" se reabre el selector
        await tester.tap(find.byKey(const Key('history_period_filter_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('period_option_custom')));
        await tester.pumpAndSettle();
        expect(find.text('Aplicar'), findsOneWidget);

        // Cerrar selector con Cancelar (o botón cerrar)
        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  }
}

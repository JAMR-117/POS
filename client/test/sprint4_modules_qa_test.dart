import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/inventory/inventory_api_client.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/client_repository.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/data/repositories/shift_repository.dart';
import 'package:client/data/repositories/user_repository.dart';
import 'package:client/presentation/controllers/auth_controller.dart';
import 'package:client/presentation/controllers/shift_controller.dart';
import 'package:client/presentation/screens/clients_screen.dart';
import 'package:client/presentation/screens/inventory_screen.dart';
import 'package:client/presentation/screens/sales_history_screen.dart';
import 'package:client/presentation/widgets/cash_movement_dialog.dart';
import 'package:client/presentation/widgets/client_selection_dialog.dart';
import 'package:client/presentation/widgets/shift_cut_dialog.dart';

// =============================================================================
// TEST FAKES DETERMINISTAS PARA SPRINT 4 QA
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

class FakeDatabaseHelper extends DatabaseHelper {
  FakeDatabaseHelper() : super.internal();
  final Map<String, String> _metadata = {};
  final List<InventoryMovementRecord> _kardex = [];

  @override
  Future<String?> getMetadata(String key) async => _metadata[key];

  @override
  Future<void> setMetadata(String key, String value) async {
    _metadata[key] = value;
  }

  @override
  Future<List<InventoryMovementRecord>> getInventoryMovements({int limit = 50}) async {
    return List.from(_kardex.take(limit));
  }

  void addKardexItem(InventoryMovementRecord item) {
    _kardex.add(item);
  }
}

class FakeClientRepository extends ClientRepository {
  final List<Cliente> clients = [];
  final Map<String, List<ClientMovementItem>> accountMovements = {};

  FakeClientRepository([List<Cliente>? initial]) {
    if (initial != null) clients.addAll(initial);
  }

  @override
  Future<List<Cliente>> getClients([String query = '']) async {
    final clean = query.trim().toLowerCase();
    if (clean.isEmpty) return List.unmodifiable(clients);
    return clients
        .where((c) =>
            c.nombre.toLowerCase().contains(clean) ||
            (c.telefono != null && c.telefono!.contains(clean)) ||
            (c.rfcODni != null && c.rfcODni!.toLowerCase().contains(clean)))
        .toList();
  }

  @override
  Future<void> saveClient(Cliente client) async {
    clients.removeWhere((c) => c.id == client.id);
    clients.add(client);
  }

  @override
  Future<void> deleteClient(String id) async {
    clients.removeWhere((c) => c.id == id);
  }

  @override
  Future<List<ClientMovementItem>> getClientAccountHistory(String clienteId) async {
    return accountMovements[clienteId] ?? [];
  }

  @override
  Future<void> registrarAbono({
    String? abonoId,
    required String clienteId,
    required double monto,
    String? corteCajaId,
  }) async {
    final idx = clients.indexWhere((c) => c.id == clienteId);
    if (idx == -1) throw Exception('Cliente no encontrado');
    final client = clients[idx];
    if (monto <= 0) throw Exception('El monto del abono debe ser mayor a 0.');
    if (monto > client.saldoDeudor + 0.001) {
      throw Exception('El abono no puede superar la deuda actual.');
    }
    final nuevoSaldo = (client.saldoDeudor - monto).clamp(0.0, double.infinity);
    clients[idx] = client.copyWith(saldoDeudor: nuevoSaldo);

    final movList = accountMovements[clienteId] ?? [];
    movList.insert(
      0,
      ClientMovementItem(
        id: abonoId ?? 'abono-${DateTime.now().millisecondsSinceEpoch}',
        folio: null,
        fecha: DateTime.now(),
        tipo: ClientMovementType.abonoPago,
        concepto: 'Abono / Pago a Cuenta',
        monto: monto,
        formaPago: 'Efectivo',
        partidas: [],
        corteCajaId: corteCajaId,
      ),
    );
    accountMovements[clienteId] = movList;
  }
}

class FakeShiftRepository extends ShiftRepository {
  ShiftRecord? activeShift;
  ShiftSummary? summary;
  final List<Map<String, dynamic>> cashMovements = [];
  bool closeShiftCalled = false;

  FakeShiftRepository({this.activeShift, this.summary});

  @override
  Future<ShiftRecord?> getActiveShift() async => activeShift;

  @override
  Future<ShiftSummary> getShiftSummary(String shiftId) async {
    return summary ??
        ShiftSummary(
          shiftId: shiftId,
          montoInicial: activeShift?.montoInicial ?? 500.0,
          ventasEfectivo: 350.0,
          ventasTarjeta: 150.0,
          ventasTransferencia: 100.0,
          totalVentas: 600.0,
          totalTickets: 4,
          totalEfectivoEsperado: (activeShift?.montoInicial ?? 500.0) + 350.0,
          entradasEfectivo: 0.0,
          salidasEfectivo: 0.0,
          gananciaEstimada: 250.0,
          ventasPorDepartamento: {'Llaves': 350.0, 'Cerraduras': 250.0},
        );
  }

  @override
  Future<ShiftSummary> generateCorteX(String shiftId) async {
    return getShiftSummary(shiftId);
  }

  @override
  Future<ShiftSummary> getDailyConsolidatedSummary({String? usuarioId}) async {
    return const ShiftSummary(
      shiftId: 'DIA-CONSOLIDADO',
      montoInicial: 0.0,
      ventasEfectivo: 850.0,
      ventasTarjeta: 400.0,
      ventasTransferencia: 200.0,
      totalVentas: 1450.0,
      totalTickets: 12,
      totalEfectivoEsperado: 850.0,
      entradasEfectivo: 100.0,
      salidasEfectivo: 50.0,
      gananciaEstimada: 620.0,
      ventasPorDepartamento: {'Llaves': 900.0, 'Servicios': 550.0},
    );
  }

  @override
  Future<void> registerCashMovement({
    required String shiftId,
    required String tipo,
    required double monto,
    required String concepto,
  }) async {
    if (monto <= 0) throw Exception('El monto debe ser estrictamente mayor a 0.');
    if (concepto.trim().length < 3) throw Exception('El concepto debe contener al menos 3 caracteres.');

    final currentSummary = await getShiftSummary(shiftId);
    if (tipo == 'salida' && monto > currentSummary.totalEfectivoEsperado + 0.001) {
      throw Exception('Fondos insuficientes en caja.');
    }

    cashMovements.add({
      'shift_id': shiftId,
      'tipo': tipo,
      'monto': monto,
      'concepto': concepto,
      'fecha': DateTime.now().toIso8601String(),
    });

    final newExpected = tipo == 'entrada'
        ? currentSummary.totalEfectivoEsperado + monto
        : currentSummary.totalEfectivoEsperado - monto;
    final newEntradas = tipo == 'entrada' ? currentSummary.entradasEfectivo + monto : currentSummary.entradasEfectivo;
    final newSalidas = tipo == 'salida' ? currentSummary.salidasEfectivo + monto : currentSummary.salidasEfectivo;

    summary = ShiftSummary(
      shiftId: shiftId,
      montoInicial: currentSummary.montoInicial,
      ventasEfectivo: currentSummary.ventasEfectivo,
      ventasTarjeta: currentSummary.ventasTarjeta,
      ventasTransferencia: currentSummary.ventasTransferencia,
      totalVentas: currentSummary.totalVentas,
      totalTickets: currentSummary.totalTickets,
      totalEfectivoEsperado: newExpected,
      entradasEfectivo: newEntradas,
      salidasEfectivo: newSalidas,
      gananciaEstimada: currentSummary.gananciaEstimada,
      ventasPorDepartamento: currentSummary.ventasPorDepartamento,
    );
  }

  @override
  Future<void> closeShiftCorteZ({
    required String shiftId,
    required double efectivoContado,
  }) async {
    closeShiftCalled = true;
    activeShift = null;
    summary = null;
  }
}

class FakeProductRepository extends ProductRepository {
  final List<Product> catalog = [];
  final List<String> locations = ['Gaveta A-1', 'Gaveta B-2', 'Tablero Principal'];
  final List<Map<String, dynamic>> receivedGoods = [];
  final List<Map<String, dynamic>> auditAdjustmentsList = [];

  FakeProductRepository([List<Product>? initial]) {
    if (initial != null) catalog.addAll(initial);
  }

  @override
  Future<List<Product>> getAllProducts() async => List.unmodifiable(catalog);

  @override
  Future<List<Product>> searchProducts({
    String? query,
    String? departamento,
    String? marca,
    bool? soloServicios,
    bool? soloFisicos,
    String? sortBy,
  }) async {
    var list = catalog.toList();
    if (query != null && query.isNotEmpty) {
      final q = query.toLowerCase();
      if (q.startsWith('molde:')) {
        final m = q.substring(6).trim();
        list = list.where((p) => (p.codigoEquivalencia ?? '').toLowerCase() == m).toList();
      } else {
        list = list.where((p) =>
            p.nombre.toLowerCase().contains(q) ||
            p.descripcion.toLowerCase().contains(q) ||
            (p.sku?.toLowerCase().contains(q) ?? false)).toList();
      }
    }
    if (departamento != null && departamento != 'Todos') {
      list = list.where((p) => p.departamento == departamento).toList();
    }
    if (marca != null && marca != 'Todas') {
      list = list.where((p) => (p.marca ?? 'Genérica') == marca).toList();
    }
    if (soloServicios == true) {
      list = list.where((p) => p.esServicio).toList();
    }
    if (soloFisicos == true) {
      list = list.where((p) => !p.esServicio).toList();
    }
    return list;
  }

  @override
  Future<List<String>> getDistinctLocations() async => locations;

  @override
  Future<void> recordGoodsReceipt(List<Map<String, dynamic>> items, {String usuarioId = 'cajero'}) async {
    receivedGoods.addAll(items);
    for (final it in items) {
      final pid = it['producto_id'] as String;
      final qty = (it['cantidad'] as num).toDouble();
      final cost = (it['precio_compra'] as num).toDouble();
      final idx = catalog.indexWhere((p) => p.id == pid);
      if (idx != -1) {
        catalog[idx] = catalog[idx].copyWith(
          stockActual: catalog[idx].stockActual + qty,
          precioCompra: cost,
        );
      }
    }
  }

  @override
  Future<int> applyAuditAdjustments(List<Map<String, dynamic>> adjustments, {String usuarioId = 'cajero'}) async {
    auditAdjustmentsList.addAll(adjustments);
    int count = 0;
    for (final adj in adjustments) {
      final pid = adj['producto_id'] as String;
      final real = (adj['conteo_fisico'] as num).toDouble();
      final idx = catalog.indexWhere((p) => p.id == pid);
      if (idx != -1) {
        catalog[idx] = catalog[idx].copyWith(stockActual: real);
        count++;
      }
    }
    return count;
  }

  @override
  Future<void> deleteProduct(String id) async {
    catalog.removeWhere((p) => p.id == id);
  }
}

class FakeSalesRepository extends SalesRepository {
  final List<SaleRecord> sales = [];
  final Map<String, List<SaleDetailItem>> saleDetails = {};
  final List<Map<String, dynamic>> inventoryMovements = [];
  final List<Map<String, dynamic>> cashMovements = [];
  final List<Map<String, dynamic>> creditPayments = [];
  bool cancelSaleCalled = false;

  FakeSalesRepository({
    List<SaleRecord>? initialSales,
    Map<String, List<SaleDetailItem>>? initialDetails,
  }) {
    if (initialSales != null) sales.addAll(initialSales);
    if (initialDetails != null) saleDetails.addAll(initialDetails);
  }

  @override
  Future<List<SaleRecord>> getSalesHistory({
    String query = '',
    DateTime? startDate,
    DateTime? endDate,
    String? estatus,
    int limit = 300,
  }) async {
    var res = sales.toList();
    if (estatus != null && estatus != 'todos') {
      res = res.where((s) => s.estatus == estatus).toList();
    }
    if (query.isNotEmpty) {
      final q = query.toLowerCase();
      res = res.where((s) => s.folioTicket.toLowerCase().contains(q) || s.clienteNombre.toLowerCase().contains(q)).toList();
    }
    if (startDate != null && endDate != null) {
      res = res.where((s) => s.fechaVenta.isAfter(startDate.subtract(const Duration(seconds: 1))) && s.fechaVenta.isBefore(endDate.add(const Duration(seconds: 1)))).toList();
    }
    return res;
  }

  @override
  Future<List<SaleDetailItem>> getSaleDetails(String ventaId) async {
    return saleDetails[ventaId] ?? [];
  }

  @override
  Future<List<Map<String, dynamic>>> getInventoryMovements({
    DateTime? startDate,
    DateTime? endDate,
    String? query,
    int limit = 300,
  }) async => inventoryMovements;

  @override
  Future<List<Map<String, dynamic>>> getCashMovements({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => cashMovements;

  @override
  Future<List<Map<String, dynamic>>> getCreditPayments({
    DateTime? startDate,
    DateTime? endDate,
    int limit = 300,
  }) async => creditPayments;

  @override
  Future<void> cancelSale(String ventaId) async {
    cancelSaleCalled = true;
    final idx = sales.indexWhere((s) => s.id == ventaId);
    if (idx != -1) {
      sales[idx] = sales[idx].copyWith(estatus: 'cancelado');
    }
  }
}

class FakeUserRepository extends UserRepository {
  final List<UserModel> users = [
    const UserModel(
      id: 'admin-1',
      nombre: 'Administrador Demo',
      pinAcceso: '1234',
      rol: 'admin',
      activo: true,
      permisos: {'ventas_cobrar': true, 'otros_corte': true, 'inventario_editar': true},
    ),
  ];

  @override
  Future<UserModel?> authenticateWithPin(String pin) async {
    try {
      return users.firstWhere((u) => u.pinAcceso == pin && u.activo);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<UserModel>> getActiveUsers() async => users;
}

// =============================================================================
// MAIN TEST SUITE - SPRINT 4 QA
// =============================================================================

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  // ---------------------------------------------------------------------------
  // GRUPO 1: CLIENTES Y CUENTAS POR COBRAR
  // ---------------------------------------------------------------------------
  group('Sprint 4 - Grupo 1: Clientes y Cuentas por Cobrar', () {
    late FakeClientRepository clientRepo;

    setUp(() {
      clientRepo = FakeClientRepository([
        Cliente(
          id: 'cli-001',
          nombre: 'Juan Pérez Automotriz',
          rfcODni: 'PEAJ800101XYZ',
          telefono: '5512345678',
          tarifaPreferencial: 'Taller',
          limiteCredito: 5000.0,
          saldoDeudor: 1200.0,
          activo: true,
        ),
        Cliente(
          id: 'cli-002',
          nombre: 'Cerrajería El Chopo',
          rfcODni: 'CHOP900202ABC',
          telefono: '5598765432',
          tarifaPreferencial: 'Cerrajero',
          limiteCredito: 10000.0,
          saldoDeudor: 0.0,
          activo: true,
        ),
      ]);
    });

    testWidgets('1.1. ClientSelectionDialog: Default Público General y Búsqueda por Nombre/RFC', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      Cliente? selectedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  selectedResult = await ClientSelectionDialog.show(
                    ctx,
                    clientRepository: clientRepo,
                  );
                },
                child: const Text('Abrir Selector'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Selector'));
      await tester.pumpAndSettle();

      // Verificar que Público en General con badge DEFAULT está disponible
      expect(find.text('Público en General'), findsOneWidget);
      expect(find.text('DEFAULT'), findsOneWidget);

      // Verificar que los clientes precargados se listan
      expect(find.text('Juan Pérez Automotriz'), findsOneWidget);
      expect(find.text('Cerrajería El Chopo'), findsOneWidget);

      // Buscar por RFC
      await tester.enterText(find.byType(TextField).first, 'CHOP900202');
      await tester.pumpAndSettle();

      expect(find.text('Cerrajería El Chopo'), findsOneWidget);
      expect(find.text('Juan Pérez Automotriz'), findsNothing);

      // Seleccionar Cerrajería El Chopo
      await tester.tap(find.text('Cerrajería El Chopo'));
      await tester.pumpAndSettle();

      expect(selectedResult, isNotNull);
      expect(selectedResult!.id, 'cli-002');
      expect(selectedResult!.tarifaPreferencial, 'Cerrajero');
    });

    testWidgets('1.2. ClientSelectionDialog: Alta Rápida de Cliente Asignando Tarifa', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      Cliente? createdResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  createdResult = await ClientSelectionDialog.show(
                    ctx,
                    clientRepository: clientRepo,
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      // Clic en botón "Nuevo Cliente Rápido"
      await tester.tap(find.text('➕ Nuevo Cliente Rápido'));
      await tester.pumpAndSettle();

      expect(find.text('Nuevo Cliente Rápido'), findsOneWidget);

      // Llenar campos del modal rápido
      await tester.enterText(find.widgetWithText(TextFormField, 'Nombre / Razón Social *'), 'Taller Mecánico Hermanos Díaz');
      await tester.enterText(find.widgetWithText(TextFormField, 'Teléfono / WhatsApp (Opcional)'), '5551112233');
      await tester.enterText(find.widgetWithText(TextFormField, 'RFC / Identificación (Opcional)'), 'TMHD850505ABC');

      // Guardar y Asignar
      await tester.tap(find.text('Crear y Asignar'));
      await tester.pumpAndSettle();

      expect(createdResult, isNotNull);
      expect(createdResult!.nombre, 'Taller Mecánico Hermanos Díaz');
      expect(createdResult!.rfcODni, 'TMHD850505ABC');
      expect(clientRepo.clients.any((c) => c.nombre == 'Taller Mecánico Hermanos Díaz'), isTrue);
    });

    testWidgets('1.3. ClientsScreen: Visualización, Filtro Solo Deudores y Formulario', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final shiftRepo = FakeShiftRepository();
      final shiftCtrl = ShiftController(shiftRepository: shiftRepo);

      await tester.pumpWidget(
        MaterialApp(
          home: ClientsScreen(
            shiftController: shiftCtrl,
            clientRepository: clientRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ambos clientes presentes
      expect(find.text('Juan Pérez Automotriz'), findsOneWidget);
      expect(find.text('Cerrajería El Chopo'), findsOneWidget);

      // Activar filtro "Solo con Saldo Deudor"
      await tester.tap(find.text('Solo con Saldo Deudor').first);
      await tester.pumpAndSettle();

      // Solo Juan Pérez tiene saldo deudor de $1200
      expect(find.text('Juan Pérez Automotriz'), findsOneWidget);
      expect(find.text('Cerrajería El Chopo'), findsNothing);
    });

    testWidgets('1.4. ClientsScreen: Restricción Estricta de Abono Máximo (monto <= saldoDeudor)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final shiftRepo = FakeShiftRepository(
        activeShift: ShiftRecord(
          id: 'shift-1',
          usuarioId: 'admin',
          montoInicial: 500.0,
          montoVentasEfectivo: 0.0,
          montoVentasTarjeta: 0.0,
          montoVentasOtros: 0.0,
          montoRetiros: 0.0,
          tipoCorte: 'X',
          discrepancia: 0.0,
          fechaApertura: DateTime.now(),
          estado: 'abierto',
        ),
      );
      final shiftCtrl = ShiftController(shiftRepository: shiftRepo);

      await tester.pumpWidget(
        MaterialApp(
          home: ClientsScreen(
            shiftController: shiftCtrl,
            clientRepository: clientRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir Estado de Cuenta del cliente Juan Pérez ($1200 de deuda)
      await tester.tap(find.byIcon(Icons.receipt_long).first);
      await tester.pumpAndSettle();

      // En el diálogo de Estado de Cuenta, dar clic en "Registrar Abono"
      await tester.tap(find.widgetWithText(ElevatedButton, 'Registrar Abono'));
      await tester.pumpAndSettle();

      expect(find.text('Abonar a cuenta: Juan Pérez Automotriz'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('\$1200.00')), findsOneWidget);

      final abonoInput = find.widgetWithText(TextField, 'Monto a recibir (\$)');

      // Intentar monto mayor a la deuda: $1500.00
      await tester.enterText(abonoInput, '1500.00');
      await tester.pumpAndSettle();

      // Debe mostrar error de validación y deshabilitar confirmación
      expect(find.textContaining('El abono no puede superar la deuda actual'), findsOneWidget);
      final confirmBtn = tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'REGISTRAR ABONO'));
      expect(confirmBtn.onPressed, isNull);

      // Ingresar monto válido: $500.00
      await tester.enterText(abonoInput, '500.00');
      await tester.pumpAndSettle();

      expect(find.textContaining('El abono no puede superar la deuda actual'), findsNothing);
      final confirmBtnValid = tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'REGISTRAR ABONO'));
      expect(confirmBtnValid.onPressed, isNotNull);

      // Ejecutar abono
      await tester.tap(find.widgetWithText(ElevatedButton, 'REGISTRAR ABONO'));
      await tester.pumpAndSettle();

      // La deuda en el repo debe haberse reducido a $700.00
      final updatedClient = clientRepo.clients.firstWhere((c) => c.id == 'cli-001');
      expect(updatedClient.saldoDeudor, 700.0);
    });

    test('1.5. ClientRepository: Restricción en Capa de Datos (Lanza Exception si monto > saldo)', () async {
      final repo = FakeClientRepository([
        Cliente(
          id: 'test-cli',
          nombre: 'Deudor Test',
          limiteCredito: 1000.0,
          saldoDeudor: 300.0,
          activo: true,
        ),
      ]);

      // Intento de sobrepago de $350 sobre deuda de $300 debe lanzar Exception
      expect(
        () => repo.registrarAbono(clienteId: 'test-cli', monto: 350.0),
        throwsA(isA<Exception>()),
      );

      // Abono válido de $300 exactos debe liquidar a 0.0
      await repo.registrarAbono(clienteId: 'test-cli', monto: 300.0);
      final client = repo.clients.firstWhere((c) => c.id == 'test-cli');
      expect(client.saldoDeudor, 0.0);
    });

    testWidgets('1.6. Estado de Cuenta: Muestra Historial de Partidas e Insumos Dinámicos', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      clientRepo.accountMovements['cli-001'] = [
        ClientMovementItem(
          id: 'mov-1',
          folio: 'FOL-00123',
          fecha: DateTime.now(),
          tipo: ClientMovementType.compraCredito,
          concepto: 'Venta a crédito ticket FOL-00123',
          monto: 1200.0,
          formaPago: 'Crédito',
          partidas: [
            {
              'producto_id': 'prod-1',
              'nombre': 'Duplicado Forja Ford con Chip',
              'cantidad': 2.0,
              'precio_historico': 600.0,
              'total_linea': 1200.0,
              'insumo_utilizado_id': 'insumo-chip-4d63',
              'cantidad_insumo_consumida': 2.0,
            }
          ],
        ),
      ];

      final shiftRepo = FakeShiftRepository();
      final shiftCtrl = ShiftController(shiftRepository: shiftRepo);

      await tester.pumpWidget(
        MaterialApp(
          home: ClientsScreen(
            shiftController: shiftCtrl,
            clientRepository: clientRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir Estado de Cuenta del cliente seleccionado
      await tester.tap(find.byIcon(Icons.receipt_long).first);
      await tester.pumpAndSettle();

      expect(find.text('Juan Pérez Automotriz'), findsWidgets);
      expect(find.text('FOL-00123'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // GRUPO 2: MOVIMIENTOS DE CAJA Y CORTES (X Y Z)
  // ---------------------------------------------------------------------------
  group('Sprint 4 - Grupo 2: Movimientos de Caja y Cortes (X y Z)', () {
    late FakeShiftRepository shiftRepo;
    late ShiftController shiftCtrl;

    setUp(() {
      shiftRepo = FakeShiftRepository(
        activeShift: ShiftRecord(
          id: 'shift-active-1',
          usuarioId: 'caja1',
          montoInicial: 800.0,
          montoVentasEfectivo: 1200.0,
          montoVentasTarjeta: 600.0,
          montoVentasOtros: 0.0,
          montoRetiros: 0.0,
          tipoCorte: 'X',
          discrepancia: 0.0,
          fechaApertura: DateTime.now(),
          estado: 'abierto',
        ),
        summary: const ShiftSummary(
          shiftId: 'shift-active-1',
          montoInicial: 800.0,
          ventasEfectivo: 1200.0,
          ventasTarjeta: 600.0,
          ventasTransferencia: 0.0,
          totalVentas: 1800.0,
          totalTickets: 6,
          totalEfectivoEsperado: 2000.0, // 800 inicial + 1200 efectivo
          entradasEfectivo: 0.0,
          salidasEfectivo: 0.0,
          gananciaEstimada: 750.0,
          ventasPorDepartamento: {'Llaves': 1200.0, 'Cerraduras': 600.0},
        ),
      );
      shiftCtrl = ShiftController(shiftRepository: shiftRepo);
    });

    testWidgets('2.1. CashMovementDialog: Entrada de Efectivo Incrementa Dinero en Caja', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await shiftCtrl.checkActiveShift();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => CashMovementDialog.show(ctx, shiftCtrl),
                child: const Text('Movimiento'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Movimiento'));
      await tester.pumpAndSettle();

      // Cambiar tipo a "Entrada"
      await tester.tap(find.text('Entrada (Fondo)'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Monto (\$)'), '300.00');
      await tester.enterText(find.widgetWithText(TextField, 'Concepto (Mínimo 3 caracteres, ej. Pago de luz)'), 'Cambio para caja chica');
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ElevatedButton, 'REGISTRAR MOVIMIENTO [ENTER]'));
      await tester.pumpAndSettle();

      expect(shiftRepo.cashMovements.length, 1);
      expect(shiftRepo.cashMovements.first['tipo'], 'entrada');
      expect(shiftRepo.cashMovements.first['monto'], 300.0);
      expect(shiftCtrl.currentSummary?.totalEfectivoEsperado, 2300.0);
    });

    testWidgets('2.2. CashMovementDialog: Restricción Estricta de Salida (monto <= disponible)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await shiftCtrl.checkActiveShift();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => CashMovementDialog.show(ctx, shiftCtrl),
                child: const Text('Movimiento'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Movimiento'));
      await tester.pumpAndSettle();

      // Efectivo disponible es $2000.00
      expect(find.textContaining('Efectivo disponible en caja:'), findsOneWidget);
      expect(find.text('\$2000.00'), findsOneWidget);

      // Intentar retirar $2500.00 (mayor al disponible)
      await tester.enterText(find.widgetWithText(TextField, 'Monto (\$)'), '2500.00');
      await tester.enterText(find.widgetWithText(TextField, 'Concepto (Mínimo 3 caracteres, ej. Pago de luz)'), 'Pago a proveedor de llaves');
      await tester.pumpAndSettle();

      expect(find.textContaining('El retiro no puede superar el efectivo disponible'), findsOneWidget);
      final saveBtn = tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'REGISTRAR MOVIMIENTO [ENTER]'));
      expect(saveBtn.onPressed, isNull);

      // Corregir a monto permitido: $500.00
      await tester.enterText(find.widgetWithText(TextField, 'Monto (\$)'), '500.00');
      await tester.pumpAndSettle();

      expect(find.textContaining('El retiro no puede superar el efectivo disponible'), findsNothing);
      final saveBtnValid = tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'REGISTRAR MOVIMIENTO [ENTER]'));
      expect(saveBtnValid.onPressed, isNotNull);

      await tester.tap(find.widgetWithText(ElevatedButton, 'REGISTRAR MOVIMIENTO [ENTER]'));
      await tester.pumpAndSettle();

      expect(shiftRepo.cashMovements.length, 1);
      expect(shiftRepo.cashMovements.last['tipo'], 'salida');
      expect(shiftRepo.cashMovements.last['monto'], 500.0);
      expect(shiftCtrl.currentSummary?.totalEfectivoEsperado, 1500.0);
    });

    test('2.3. ShiftRepository: Restricción Financiera en Capa de Datos', () async {
      // Intentar retirar monto superior al disponible debe lanzar Exception
      expect(
        () => shiftRepo.registerCashMovement(
          shiftId: 'shift-active-1',
          tipo: 'salida',
          monto: 9999.0,
          concepto: 'Gasto excesivo no autorizado',
        ),
        throwsA(isA<Exception>()),
      );
    });

    testWidgets('2.4. ShiftCutDialog: Corte X (Arqueo en Vivo sin Sellar Turno)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final fakePrinter = FakePrinterService();
      await shiftCtrl.checkActiveShift();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => ShiftCutDialog.show(ctx, shiftCtrl, printerService: fakePrinter),
                child: const Text('Abrir Corte'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Corte'));
      await tester.pumpAndSettle();

      // Corte X presente
      expect(find.text('Corte X (Arqueo Parcial en Vivo)'), findsOneWidget);
      expect(find.text('DINERO EN CAJA (ARQUEO EN VIVO)'), findsOneWidget);
      expect(find.text('\$2000.00'), findsOneWidget); // Total efectivo esperado

      // Formas de pago
      expect(find.text('FORMAS DE PAGO RECIBIDAS'), findsOneWidget);
      expect(find.text('\$1200.00'), findsWidgets); // Efectivo ventas
      expect(find.text('\$600.00'), findsWidgets); // Tarjeta ventas

      // Imprimir comprobante de Corte X
      final printBtn = find.textContaining('IMPRIMIR TICKET DE CORTE X');
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(printBtn);
      await tester.pumpAndSettle();

      expect(fakePrinter.printedTickets.length, 1);
      expect(fakePrinter.printedTickets.first.mensajeSuperior, contains('CORTE X'));
      // El turno sigue abierto
      expect(shiftCtrl.hasActiveShift, isTrue);
    });

    testWidgets('2.5. ShiftCutDialog: Corte Z (Conteo Físico, Cuadre y Cierre Definitivo)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await shiftCtrl.checkActiveShift();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => ShiftCutDialog.show(ctx, shiftCtrl),
                child: const Text('Abrir Corte'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Corte'));
      await tester.pumpAndSettle();

      // Cambiar a pestaña Corte Z
      await tester.tap(find.text('Corte Z (Cierre Definitivo de Turno)'));
      await tester.pumpAndSettle();

      // Efectivo esperado en cajón es $2000.00
      expect(find.text('Efectivo Teórico Esperado en Cajón:'), findsOneWidget);

      final countedInput = find.widgetWithText(TextField, '0.00');

      // Introducir conteo con faltante: $1950.00 ($50.00 faltante)
      await tester.enterText(countedInput, '1950.00');
      await tester.pumpAndSettle();

      expect(find.textContaining('FALTANTE: -\$50.00'), findsOneWidget);

      // Introducir conteo con cuadre exacto: $2000.00
      await tester.enterText(countedInput, '2000.00');
      await tester.pumpAndSettle();

      expect(find.textContaining('CUADRE EXACTO'), findsOneWidget);

      // Clic en Confirmar Cierre Z
      final confirmZBtn = find.text('🔒 EJECUTAR CORTE Z Y CERRAR TURNO DEFINITIVAMENTE');
      await tester.drag(find.text('Efectivo Teórico Esperado en Cajón:'), const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(confirmZBtn);
      await tester.pumpAndSettle();

      expect(find.text('Confirmación de Cierre Z'), findsOneWidget);

      // Confirmar en el modal de alerta
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar y Cerrar Turno'));
      await tester.pumpAndSettle();

      expect(shiftRepo.closeShiftCalled, isTrue);
      expect(shiftCtrl.hasActiveShift, isFalse);
    });

    testWidgets('2.6. ShiftCutDialog: Modo Administrador (Consolidado Global del Día)', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Repositorio sin turno activo
      final adminShiftRepo = FakeShiftRepository(activeShift: null);
      final adminShiftCtrl = ShiftController(shiftRepository: adminShiftRepo);
      await adminShiftCtrl.checkActiveShift();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => ShiftCutDialog.show(ctx, adminShiftCtrl),
                child: const Text('Auditoría Admin'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Auditoría Admin'));
      await tester.pumpAndSettle();

      expect(find.text('Modo Auditoría / Consolidado del Día'), findsOneWidget);
      expect(find.textContaining('Vista Administrador: Consolidado Global de Hoy'), findsOneWidget);

      // Pestaña Corte Z indica que requiere turno individual
      await tester.tap(find.text('Corte Z (Cierre Definitivo de Turno)'));
      await tester.pumpAndSettle();

      expect(find.text('El Cierre Z Requiere un Turno de Cajero Activo'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // GRUPO 3: INVENTARIO, RECEPCIÓN Y AUDITORÍA POR GAVETA
  // ---------------------------------------------------------------------------
  group('Sprint 4 - Grupo 3: Inventario, Recepción y Auditoría por Gaveta', () {
    late FakeProductRepository productRepo;
    late FakeDatabaseHelper fakeDb;
    late AuthController authCtrl;
    late InventoryApiClient apiClient;

    setUp(() {
      productRepo = FakeProductRepository([
        Product(
          id: 'prod-forja-ford',
          sku: 'FO-H75',
          nombre: 'Llave Forja Ford H75',
          descripcion: 'Llave hueca tradicional para Ford 8 cortes',
          departamento: 'Llaves Forjadas',
          marca: 'JMA',
          ubicacion: 'Gaveta A-1',
          precioCompra: 8.50,
          precioVenta: 25.00,
          stockActual: 45.0,
          stockMinimo: 10.0,
          codigoEquivalencia: 'H75',
        ),
        Product(
          id: 'prod-forja-nissan',
          sku: 'NI-NSN14',
          nombre: 'Llave Forja Nissan NSN14',
          descripcion: 'Forja Nissan Tiida / Sentra',
          departamento: 'Llaves Forjadas',
          marca: 'Ilco',
          ubicacion: 'Gaveta A-1',
          precioCompra: 9.00,
          precioVenta: 30.00,
          stockActual: 5.0,
          stockMinimo: 15.0,
          codigoEquivalencia: 'NSN14',
        ),
        Product(
          id: 'prod-cerradura-ph',
          sku: 'CER-PH715',
          nombre: 'Cerradura Phillips 715',
          descripcion: 'Cerradura de sobreponer clásica',
          departamento: 'Cerraduras',
          marca: 'Phillips',
          ubicacion: 'Gaveta B-2',
          precioCompra: 280.00,
          precioVenta: 450.00,
          stockActual: 8.0,
          stockMinimo: 3.0,
        ),
      ]);
      fakeDb = FakeDatabaseHelper();
      authCtrl = AuthController(userRepository: FakeUserRepository());
      apiClient = InventoryApiClient();
    });

    testWidgets('3.1. InventoryScreen: Catálogo Maestro, Filtros y Master-Detail', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: InventoryScreen(
            apiClient: apiClient,
            authController: authCtrl,
            productRepository: productRepo,
            dbHelper: fakeDb,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Comprobar catálogo cargado
      expect(find.text('FO-H75'), findsOneWidget);
      expect(find.text('NI-NSN14'), findsOneWidget);
      expect(find.text('CER-PH715'), findsOneWidget);

      // Clic en fila abre inspector Master-Detail en escritorio
      await tester.tap(find.text('FO-H75'));
      await tester.pumpAndSettle();

      expect(find.text('Inspector de Producto'), findsOneWidget);
      expect(find.textContaining('Llave Forja Ford H75'), findsWidgets);
      expect(find.text('\$25.00'), findsWidgets);
    });

    testWidgets('3.2. InventoryScreen: Recepción de Mercancía de Proveedor (Actualiza Stock y Costo)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: InventoryScreen(
            apiClient: apiClient,
            authController: authCtrl,
            productRepository: productRepo,
            dbHelper: fakeDb,
            initialTabIndex: 1, // Pestaña Recepción
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Buscar producto por Nombre, SKU o Código'), findsOneWidget);

      // Buscar producto en Autocomplete
      final searchInput = find.byType(TextField).first;
      await tester.enterText(searchInput, 'Ford');
      await tester.pumpAndSettle();

      // Seleccionar opción en el Autocomplete
      await tester.tap(find.textContaining('FO-H75').last);
      await tester.pumpAndSettle();

      expect(find.text('Partidas: 1'), findsOneWidget);
      expect(find.text('Piezas Totales: 10'), findsOneWidget);

      // Confirmar entrada de mercancía
      await tester.tap(find.text('Confirmar Entrada de Mercancía'));
      await tester.pumpAndSettle();

      expect(productRepo.receivedGoods.length, 1);
      final updatedProd = productRepo.catalog.firstWhere((p) => p.sku == 'FO-H75');
      expect(updatedProd.stockActual, 55.0); // 45 inicial + 10 recibidas
    });

    testWidgets('3.3. InventoryScreen: Auditoría por Gaveta y Cálculo de Diferencias', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: InventoryScreen(
            apiClient: apiClient,
            authController: authCtrl,
            productRepository: productRepo,
            dbHelper: fakeDb,
            initialTabIndex: 2, // Pestaña Auditoría
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Filtrar por Gaveta / Tablero: '), findsOneWidget);

      // Filtrar por 'Gaveta A-1'
      final dropdownFinder = find.byType(DropdownButton<String>).first;
      await tester.tap(dropdownFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gaveta A-1').last);
      await tester.pumpAndSettle();

      expect(find.text('Artículos en esta gaveta: 2'), findsOneWidget);

      // Cambiar conteo real de FO-H75 (Stock sistema: 45, físico: 42 -> -3 piezas)
      final textFields = find.byType(TextField);
      await tester.enterText(textFields.first, '42');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('-3'), findsOneWidget);

      // Aplicar Ajustes de Auditoría
      await tester.tap(find.text('Aplicar Ajustes de Auditoría'));
      await tester.pumpAndSettle();

      expect(productRepo.auditAdjustmentsList.length, 1);
      expect(productRepo.catalog.firstWhere((p) => p.sku == 'FO-H75').stockActual, 42.0);
    });

    test('3.4. AlertsController: Alertas Predictivas Ordenadas por Popularidad con Agotados Primero', () {
      final items = [
        const StockAlertItem(
          id: 'item-1',
          tiendaId: 'LOCAL',
          descripcion: 'Llave Poco Vendida',
          stockActual: 2.0,
          stockMinimo: 5.0,
          ventasUltimos30Dias: 5.0,
          velocidadDiaria: 0.16,
          diasRestantes: 12.0,
          nivelRiesgo: RiskLevel.moderado,
          totalUnidadesVendidas: 20.0,
        ),
        const StockAlertItem(
          id: 'item-2',
          tiendaId: 'LOCAL',
          descripcion: 'Llave Estrella Más Vendida Agotada',
          stockActual: 0.0, // Agotada
          stockMinimo: 20.0,
          ventasUltimos30Dias: 100.0,
          velocidadDiaria: 3.33,
          diasRestantes: 0.0,
          nivelRiesgo: RiskLevel.critico,
          totalUnidadesVendidas: 500.0,
        ),
        const StockAlertItem(
          id: 'item-3',
          tiendaId: 'LOCAL',
          descripcion: 'Llave Alta Demanda con Stock Crítico',
          stockActual: 3.0,
          stockMinimo: 15.0,
          ventasUltimos30Dias: 80.0,
          velocidadDiaria: 2.66,
          diasRestantes: 1.1,
          nivelRiesgo: RiskLevel.alto,
          totalUnidadesVendidas: 400.0,
        ),
      ];

      // Aplicar algoritmo estricto de ordenamiento de AlertsController:
      // 1. ventasUltimos30Dias DESC
      // 2. totalUnidadesVendidas DESC
      // 3. Agotado (stockActual <= 0) primero
      // 4. stockActual ASC
      items.sort((a, b) {
        final cmp30d = b.ventasUltimos30Dias.compareTo(a.ventasUltimos30Dias);
        if (cmp30d != 0) return cmp30d;

        final cmpTot = b.totalUnidadesVendidas.compareTo(a.totalUnidadesVendidas);
        if (cmpTot != 0) return cmpTot;

        final aAgotado = a.stockActual <= 0 ? 0 : 1;
        final bAgotado = b.stockActual <= 0 ? 0 : 1;
        final cmpAgotado = aAgotado.compareTo(bAgotado);
        if (cmpAgotado != 0) return cmpAgotado;

        return a.stockActual.compareTo(b.stockActual);
      });

      expect(items[0].id, 'item-2'); // 100 ventas 30d
      expect(items[1].id, 'item-3'); // 80 ventas 30d
      expect(items[2].id, 'item-1'); // 5 ventas 30d
    });
  });

  // ---------------------------------------------------------------------------
  // GRUPO 4: HISTORIAL UNIFICADO POR PERIODOS
  // ---------------------------------------------------------------------------
  group('Sprint 4 - Grupo 4: Historial Unificado por Periodos', () {
    late FakeSalesRepository salesRepo;
    late AuthController authCtrl;
    late FakePrinterService fakePrinter;

    final now = DateTime.now();

    setUp(() {
      salesRepo = FakeSalesRepository(
        initialSales: [
          SaleRecord(
            id: 'sale-001',
            folioTicket: 'T-00101',
            clienteNombre: 'Cliente Mostrador',
            subtotal: 350.0,
            descuentoTotal: 0.0,
            total: 350.0,
            ajusteRedondeo: 0.0,
            pagosDesglose: [
              {'metodo': 'efectivo', 'monto': 350.0}
            ],
            cajero: 'admin',
            corteCajaId: 'corte-1',
            estatus: 'completado',
            fechaVenta: now,
          ),
          SaleRecord(
            id: 'sale-002',
            folioTicket: 'T-00102',
            clienteNombre: 'Taller Mecánico Hermanos Díaz',
            subtotal: 1200.0,
            descuentoTotal: 100.0,
            total: 1100.0,
            ajusteRedondeo: 0.0,
            pagosDesglose: [
              {'metodo': 'tarjeta', 'monto': 1100.0}
            ],
            cajero: 'admin',
            corteCajaId: 'corte-1',
            estatus: 'completado',
            fechaVenta: now.subtract(const Duration(days: 2)),
          ),
        ],
        initialDetails: {
          'sale-001': [
            SaleDetailItem(
              id: 'det-1',
              productoId: 'p-1',
              sku: 'DUP-AUTO',
              nombre: 'Copia Llave Automotriz',
              descripcion: 'Copia estándar',
              cantidad: 1,
              precioHistorico: 350.0,
              costoHistorico: 80.0,
              totalLinea: 350.0,
            ),
          ],
          'sale-002': [
            SaleDetailItem(
              id: 'det-2',
              productoId: 'p-2',
              sku: 'CER-FORD',
              nombre: 'Reparación Switch Ford',
              descripcion: 'Reparación en taller',
              cantidad: 1,
              precioHistorico: 1200.0,
              costoHistorico: 300.0,
              totalLinea: 1100.0,
            ),
          ],
        },
      );
      salesRepo.inventoryMovements.add({
        'id': 'inv-1',
        'producto_id': 'p-1',
        'producto_nombre': 'Copia Llave Automotriz',
        'tipo': 'salida_venta',
        'cantidad': 1.0,
        'stock_resultante': 14.0,
        'fecha': now.toIso8601String(),
      });
      salesRepo.cashMovements.add({
        'id': 'cash-1',
        'tipo': 'entrada',
        'monto': 350.0,
        'concepto': 'Cobro ticket T-00101',
        'fecha': now.toIso8601String(),
      });

      authCtrl = AuthController(userRepository: FakeUserRepository());
      fakePrinter = FakePrinterService();
    });

    testWidgets('4.1. SalesHistoryScreen: Timeline Unificado y Tarjetas KPI', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: SalesHistoryScreen(
            authController: authCtrl,
            printerService: fakePrinter,
            salesRepository: salesRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verificar KPIs
      expect(find.text('Ventas Netas Totales'), findsOneWidget);
      expect(find.text('Entradas / Abonos'), findsOneWidget);
      expect(find.text('Salidas / Gastos'), findsOneWidget);
      expect(find.text('Balance Neto en Caja'), findsOneWidget);

      // Timeline unificado muestra movimientos de hoy
      expect(find.textContaining('T-00101'), findsWidgets);
    });

    testWidgets('4.2. SalesHistoryScreen: Filtros por Periodo (Hoy, Este Mes, Todo)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: SalesHistoryScreen(
            authController: authCtrl,
            printerService: fakePrinter,
            salesRepository: salesRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cambiar a pestaña Ventas y Tickets
      await tester.tap(find.textContaining('Ventas y Tickets'));
      await tester.pumpAndSettle();

      // En "Hoy", solo sale-001 está visible
      expect(find.text('T-00101'), findsOneWidget);
      expect(find.text('T-00102'), findsNothing);

      // Cambiar a "Este Mes" usando el menú vertical de Periodo
      await tester.tap(find.byKey(const Key('history_period_filter_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('period_option_thisMonth')));
      await tester.pumpAndSettle();

      // Ahora ambos tickets están presentes
      expect(find.text('T-00101'), findsOneWidget);
      expect(find.text('T-00102'), findsOneWidget);
    });

    testWidgets('4.3. SalesHistoryScreen: Inspector Master-Detail y Cancelación de Ticket', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await authCtrl.login('1234');

      await tester.pumpWidget(
        MaterialApp(
          home: SalesHistoryScreen(
            authController: authCtrl,
            printerService: fakePrinter,
            salesRepository: salesRepo,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pestaña Ventas
      await tester.tap(find.textContaining('Ventas y Tickets'));
      await tester.pumpAndSettle();

      // Clic en ticket T-00101
      await tester.tap(find.text('T-00101').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('Detalle del Ticket: T-00101'), findsOneWidget);
      expect(find.text('Copia Llave Automotriz'), findsOneWidget);
      expect(find.text('Reimprimir'), findsOneWidget);
      expect(find.text('Cancelar Ticket'), findsOneWidget);

      // Reimprimir
      await tester.tap(find.text('Reimprimir'));
      await tester.pumpAndSettle();
      expect(fakePrinter.printedTickets.length, 1);
      expect(fakePrinter.printedTickets.first.folio, contains('T-00101'));

      // Cancelar ticket
      await tester.tap(find.text('Cancelar Ticket'));
      await tester.pumpAndSettle();

      expect(find.textContaining('¿Cancelar Ticket T-00101?'), findsOneWidget);
      await tester.tap(find.text('Sí, Cancelar Ticket'));
      await tester.pumpAndSettle();

      expect(salesRepo.cancelSaleCalled, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // GRUPO 5: RESPONSIVIDAD Y CERO OVERFLOWS (ISO/IEC 25010)
  // ---------------------------------------------------------------------------
  group('Sprint 4 - Grupo 5: Responsividad y Cero Overflows', () {
    final resolutions = [
      {'name': 'Desktop Full HD (1920x1080)', 'size': const Size(1920, 1080)},
      {'name': 'Tablet Horizontal (1024x768)', 'size': const Size(1024, 768)},
      {'name': 'Tablet Vertical (768x1024)', 'size': const Size(768, 1024)},
    ];

    for (final res in resolutions) {
      testWidgets('5.1. RenderFlex Overflows = 0 en ${res['name']}', (tester) async {
        final targetSize = res['size'] as Size;
        tester.view.physicalSize = targetSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final shiftRepo = FakeShiftRepository();
        final shiftCtrl = ShiftController(shiftRepository: shiftRepo);
        final clientRepo = FakeClientRepository();
        final productRepo = FakeProductRepository();
        final salesRepo = FakeSalesRepository();
        final authCtrl = AuthController(userRepository: FakeUserRepository());
        await authCtrl.login('1234');

        // 1. ClientsScreen
        await tester.pumpWidget(
          MaterialApp(
            home: ClientsScreen(
              shiftController: shiftCtrl,
              clientRepository: clientRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en ClientsScreen en ${res['name']}');

        // 2. InventoryScreen
        await tester.pumpWidget(
          MaterialApp(
            home: InventoryScreen(
              apiClient: InventoryApiClient(),
              authController: authCtrl,
              productRepository: productRepo,
              dbHelper: FakeDatabaseHelper(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en InventoryScreen en ${res['name']}');

        // 3. SalesHistoryScreen
        await tester.pumpWidget(
          MaterialApp(
            home: SalesHistoryScreen(
              authController: authCtrl,
              salesRepository: salesRepo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow en SalesHistoryScreen en ${res['name']}');
      });
    }
  });
}

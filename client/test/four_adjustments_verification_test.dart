import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/screens/settings_screen.dart';

class _InMemoryConfigDb extends DatabaseHelper {
  _InMemoryConfigDb(this._store) : super.internal();
  final Map<String, String> _store;

  @override
  Future<Map<String, String>> getAllConfig() async => Map<String, String>.from(_store);

  @override
  Future<void> setConfig(String key, String value) async {
    _store[key] = value;
  }
}

TicketPrintData _makeTicket(String folio) {
  return TicketPrintData(
    negocioNombre: 'Cerrajería CARprog',
    folio: folio,
    fecha: DateTime(2026, 12, 9, 12, 0),
    cajero: 'Administrador Principal',
    turnoId: 'SHIFT-01',
    items: [
      SaleDetailItem(
        id: 'id-$folio',
        productoId: 'P-1',
        sku: 'R-52',
        nombre: 'Llave R-52',
        descripcion: 'Llave R-52',
        cantidad: 1,
        precioHistorico: 20.0,
        costoHistorico: 5.0,
        totalLinea: 20.0,
      ),
    ],
    subtotal: 20.0,
    total: 20.0,
    pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 20.0)],
    cambio: 0.0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BusinessConfig.current = const BusinessConfig();
    BusinessConfig.notifier.value = BusinessConfig.current;
  });

  group('Ajuste 1: Sincronización inicial de precio de mayoreo (fallback false)', () {
    test('Sin valor guardado en BD/Prefs, fallback seguro es false y CartController inicia en false', () async {
      final db = _InMemoryConfigDb({});
      final loaded = await BusinessConfig.load(dbHelper: db);
      expect(loaded.mayoreoAutoEnabled, isFalse);

      final cart = CartController();
      addTearDown(cart.dispose);
      expect(cart.mayoreoAutoEnabled, isFalse);
    });

    test('Con mayoreo_auto_enabled=true guardado en BD, CartController arranca en true sin toggle manual', () async {
      final db = _InMemoryConfigDb({
        'mayoreo_auto_enabled': 'true',
        'mayoreo_umbral_global': '7.0',
      });
      final loaded = await BusinessConfig.load(dbHelper: db);
      expect(loaded.mayoreoAutoEnabled, isTrue);
      expect(loaded.mayoreoUmbralGlobal, 7.0);

      final cart = CartController();
      addTearDown(cart.dispose);
      expect(cart.mayoreoAutoEnabled, isTrue);
      expect(cart.mayoreoUmbralGlobal, 7.0);
    });

    test('Con mayoreo_auto_enabled=false guardado en BD, CartController arranca en false', () async {
      final db = _InMemoryConfigDb({
        'mayoreo_auto_enabled': 'false',
      });
      await BusinessConfig.load(dbHelper: db);

      final cart = CartController();
      addTearDown(cart.dispose);
      expect(cart.mayoreoAutoEnabled, isFalse);
    });
  });

  group('Ajuste 2: Reconexión de impresora (sin spooler offline + solo último ticket pendiente)', () {
    test('Si la impresora está desconectada no envía trabajos al spooler, sobrescribe fallos y al reconectar imprime solo el último ticket', () async {
      bool printerOnline = false;
      final List<String> printedFolios = [];

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/printer/status') {
          return http.Response(
            jsonEncode({'online': printerOnline, 'reason': printerOnline ? 'OK' : 'Offline'}),
            200,
          );
        }
        if (request.url.path == '/api/v1/print') {
          if (!printerOnline) {
            return http.Response(
              jsonEncode({'success': false, 'offline': true, 'message': 'Impresora sin conexión'}),
              503,
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final plain = body['plain_text'] as String? ?? '';
          final match = RegExp(r'FOLIO:\s+(\S+)').firstMatch(plain);
          if (match != null) {
            printedFolios.add(match.group(1)!);
          }
          return http.Response(jsonEncode({'success': true, 'message': 'OK'}), 200);
        }
        return http.Response('Not Found', 404);
      });

      final service = PrinterService(
        config: const PrinterConfig(
          type: PrinterConnectionType.windowsSpooler,
          printerName: 'POS-80',
        ),
        httpClient: mockClient,
        reconnectPollInterval: const Duration(minutes: 5),
      );
      addTearDown(service.dispose);

      // 1. Tres tickets fallan mientras la impresora está desconectada
      final r1 = await service.printSaleTicketAsync(_makeTicket('TK-001'));
      final r2 = await service.printSaleTicketAsync(_makeTicket('TK-002'));
      final r3 = await service.printSaleTicketAsync(_makeTicket('TK-003'));

      expect(r1.success, isFalse);
      expect(r2.success, isFalse);
      expect(r3.success, isFalse);
      // Nunca se envió nada al spooler (/api/v1/print) mientras estuvo offline
      expect(printedFolios, isEmpty);
      // Solo se retuvo el último ticket (TK-003), descartando TK-001 y TK-002
      expect(service.hasPendingTicket, isTrue);
      expect(service.pendingTicketData?.folio, 'TK-003');

      // 2. La impresora vuelve a conectarse -> imprime ÚNICAMENTE TK-003 y limpia pendiente
      printerOnline = true;
      final flushRes = await service.checkReconnectAndPrintLastPending();
      expect(flushRes?.success, isTrue);
      expect(printedFolios, orderedEquals(['TK-003']));
      expect(service.hasPendingTicket, isFalse);

      // 3. Verificaciones subsecuentes no vuelven a imprimir nada
      final secondFlush = await service.checkReconnectAndPrintLastPending();
      expect(secondFlush, isNull);
      expect(printedFolios, orderedEquals(['TK-003']));
    });
  });

  group('Ajustes 3 y 4: Reordenamiento de Configuración y eliminación de botón de prueba', () {
    testWidgets('Cierre automático y redondeo viven en Tab 2 (Reglas) y no hay botón de prueba en Tab 4', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final db = _InMemoryConfigDb({'mayoreo_auto_enabled': 'false'});
      final printerService = PrinterService(
        config: const PrinterConfig(type: PrinterConnectionType.systemDialog),
      );
      addTearDown(printerService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            dbHelper: db,
            printerService: printerService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pestaña 1 (Negocio y Marca): ya NO tiene switches de redondeo ni cierre automático
      expect(find.byKey(const Key('settings_tab1_redondeo_switch')), findsNothing);
      expect(find.byKey(const Key('settings_auto_close_shift_switch')), findsNothing);

      // Pestaña 2 (Reglas y Mayoreo): contiene redondeo y cierre automático diario
      await tester.tap(find.text('2. Reglas y Mayoreo'));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_redondeo_switch')), findsOneWidget);
      expect(find.byKey(const Key('settings_auto_close_shift_switch')), findsOneWidget);

      // Pestaña 4 (Impresoras y Hardware): NO debe existir el botón de prueba de acentos/página de prueba
      await tester.tap(find.text('4. Impresoras y Hardware'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Imprimir Ticket de Prueba'), findsNothing);
      expect(find.textContaining('Imprimir Página de Prueba'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

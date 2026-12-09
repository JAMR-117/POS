import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/screens/settings_screen.dart';

class FakePrinterService extends PrinterService {
  PrinterConfig _cfg = const PrinterConfig(
    type: PrinterConnectionType.windowsSpooler,
    printerName: 'POS-80-Thermal',
    paperSize: PaperSize.mm80,
  );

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
}

class FakeSalesRepository extends SalesRepository {}

class FakeDatabaseHelper extends DatabaseHelper {
  FakeDatabaseHelper() : super.internal();
  final Map<String, String> _config = {
    'negocio_nombre': 'CARprog Original',
    'negocio_leyenda': 'Cerrajería y Llaves con Chip',
    'mayoreo_umbral_global': '5.0',
    'ticket_ancho_papel': '80mm',
  };

  @override
  Future<String?> getConfig(String key) async => _config[key];

  @override
  Future<void> setConfig(String key, String value) async {
    _config[key] = value;
  }

  @override
  Future<Map<String, String>> getAllConfig() async => Map.from(_config);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
  });

  late FakePrinterService fakePrinterService;
  late CartController cartController;
  late FakeSalesRepository fakeSalesRepo;
  late FakeDatabaseHelper fakeDbHelper;
  bool settingsSavedCalled = false;

  setUp(() {
    fakePrinterService = FakePrinterService();
    fakeSalesRepo = FakeSalesRepository();
    fakeDbHelper = FakeDatabaseHelper();
    cartController = CartController(salesRepository: fakeSalesRepo);
    settingsSavedCalled = false;

    // Resetear BusinessConfig a valores base de prueba
    BusinessConfig.current = const BusinessConfig(
      negocioNombre: 'CARprog Original',
      negocioLeyenda: 'Cerrajería y Llaves con Chip',
      mayoreoUmbralGlobal: 5.0,
      ticketAnchoPapel: '80mm',
    );
    BusinessConfig.notifier.value = BusinessConfig.current;
  });

  Future<void> waitForLoad(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (tester.any(find.byType(TabBarView))) {
        await tester.pump(const Duration(milliseconds: 100));
        return;
      }
    }
  }

  Future<void> pumpFrames(WidgetTester tester, {int count = 10, Duration duration = const Duration(milliseconds: 50)}) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(duration);
    }
  }

  Widget buildSettingsApp({required Size resolution}) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1F4E79),
      ),
      home: MediaQuery(
        data: MediaQueryData(size: resolution),
        child: SizedBox(
          width: resolution.width,
          height: resolution.height,
          child: SettingsScreen(
            printerService: fakePrinterService,
            cartController: cartController,
            dbHelper: fakeDbHelper,
            showAppBar: true,
            onSettingsSaved: () => settingsSavedCalled = true,
          ),
        ),
      ),
    );
  }

  group('Sprint 2: Reorganización Integral de Configuración y Periféricos', () {
    testWidgets(
      'ISO/IEC 25010: Responsividad y 0 RenderFlex Overflow en Escritorio (1920x1080), Tablet Horizontal (1024x768) y Tablet Vertical (768x1024)',
      (tester) async {
        final resolutionsToTest = [
          const Size(1920, 1080), // Escritorio Full HD
          const Size(1024, 768),  // Tablet Landscape
          const Size(768, 1024),  // Tablet Portrait
          const Size(1280, 800),  // WXGA Tablet
        ];

        for (final resolution in resolutionsToTest) {
          tester.view.physicalSize = resolution;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(buildSettingsApp(resolution: resolution));
          await waitForLoad(tester);

          // Verificar que el widget cargó sin desbordamientos
          expect(tester.takeException(), isNull, reason: 'RenderFlex overflow al montar en $resolution');

          // Recorrer las 6 pestañas especializadas
          final tabNames = [
            '1. Negocio y Marca',
            '2. Reglas y Mayoreo',
            '3. Ticket y Cotización',
            '4. Impresoras y Hardware',
            '5. Cajeros y Permisos',
            '6. Facturación CFDI',
          ];

          for (final tabTitle in tabNames) {
            final tabWidget = find.text(tabTitle);
            expect(tabWidget, findsOneWidget, reason: 'Debe encontrarse la pestaña "$tabTitle"');
            await tester.tap(tabWidget, warnIfMissed: false);
            await pumpFrames(tester);

            // Validar estrictamente 0 desbordamientos RenderFlex en cada pestaña
            expect(tester.takeException(), isNull, reason: 'RenderFlex overflow detectado en la pestaña "$tabTitle" con resolución $resolution');
          }
        }

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );

    testWidgets(
      'Flujo de Guardado Maestro: Modificar Parámetros en Pestañas -> Guardar con Botón Único -> Verificar Estado Global, Ticket, Cotización y Carrito',
      (tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(buildSettingsApp(resolution: const Size(1920, 1080)));
        await waitForLoad(tester);

        // 1. Pestaña 1: Negocio y Marca -> Modificar Nombre, Giro y Teléfono
        await tester.tap(find.text('1. Negocio y Marca'), warnIfMissed: false);
        await pumpFrames(tester);

        final nameField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText?.contains('Nombre Comercial') ?? false));
        expect(nameField, findsOneWidget);
        await tester.enterText(nameField, 'CARprog Master Locksmith');
        await pumpFrames(tester);

        final phoneField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText?.contains('Teléfono') ?? false));
        expect(phoneField, findsOneWidget);
        await tester.enterText(phoneField, '555-987-6543');
        await pumpFrames(tester);

        // 2. Pestaña 2: Reglas y Mayoreo -> Activar Mayoreo Auto y modificar Umbral a 8.0 piezas
        await tester.tap(find.text('2. Reglas y Mayoreo'), warnIfMissed: false);
        await pumpFrames(tester);

        final mayoreoSwitch = find.text('Aplicar precio de mayoreo automáticamente por volumen');
        expect(mayoreoSwitch, findsOneWidget);
        await tester.tap(mayoreoSwitch, warnIfMissed: false);
        await pumpFrames(tester);

        final umbralField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText?.contains('Cantidad Mínima') ?? false));
        expect(umbralField, findsOneWidget);
        await tester.enterText(umbralField, '8.0');
        await pumpFrames(tester);

        // 3. Pestaña 3: Ticket y Cotización -> Modificar Encabezado y Ancho de Papel a 58mm
        await tester.tap(find.text('3. Ticket y Cotización'), warnIfMissed: false);
        await pumpFrames(tester);

        // Cambiar ancho a 58mm
        final chip58mm = find.text('58 mm (Portátil)');
        expect(chip58mm, findsOneWidget);
        await tester.tap(chip58mm, warnIfMissed: false);
        await pumpFrames(tester);

        final headerField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText?.contains('Encabezado') ?? false));
        expect(headerField, findsOneWidget);
        await tester.enterText(headerField, '¡BIENVENIDOS A CARPROG MASTER!');
        await pumpFrames(tester);

        // Probar alternancia de Vista Previa entre Ticket Térmico y Cotización Formal
        final cotizacionChip = find.text('📄 Cotización Formal');
        expect(cotizacionChip, findsOneWidget);
        await tester.tap(cotizacionChip, warnIfMissed: false);
        await pumpFrames(tester);
        expect(find.text('COTIZACIÓN'), findsOneWidget);
        expect(find.text('CARprog Master Locksmith'), findsAtLeast(1));

        final ticketChip = find.text('🧾 Ticket Térmico');
        expect(ticketChip, findsOneWidget);
        await tester.tap(ticketChip, warnIfMissed: false);
        await pumpFrames(tester);
        expect(find.text('¡BIENVENIDOS A CARPROG MASTER!'), findsAtLeast(1));

        // 4. Pestaña 4: Impresoras y Hardware -> Probar Detección y Prueba de Impresión
        await tester.tap(find.text('4. Impresoras y Hardware'), warnIfMissed: false);
        await pumpFrames(tester);

        final detectBtn = find.text('Detectar Impresoras');
        expect(detectBtn, findsOneWidget);
        await tester.tap(detectBtn, warnIfMissed: false);
        await pumpFrames(tester);

        expect(find.textContaining('Imprimir Ticket de Prueba'), findsNothing);
        expect(find.textContaining('Imprimir Página de Prueba'), findsNothing);

        // 5. Pestaña 5: Cajeros y Permisos (RBAC Profesional según Cajeros.png)
        await tester.tap(find.text('5. Cajeros y Permisos'), warnIfMissed: false);
        await pumpFrames(tester);

        expect(find.text('CAJEROS'), findsOneWidget);
        expect(find.text('Nuevo Cajero'), findsOneWidget);

        // 6. Pestaña 6: Facturación CFDI -> Modificar Serie y Régimen
        await tester.tap(find.text('6. Facturación CFDI'), warnIfMissed: false);
        await pumpFrames(tester);

        final serieField = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText?.contains('Serie') ?? false));
        expect(serieField, findsOneWidget);
        await tester.enterText(serieField, 'B');
        await pumpFrames(tester);

        // 7. EJECUTAR ACCIÓN MAESTRA: Presionar Botón Único de Guardar Configuración
        final saveButton = find.text('Guardar').first;
        expect(saveButton, findsOneWidget);
        await tester.tap(saveButton);
        await pumpFrames(tester, count: 12);

        // =====================================================================
        // VERIFICACIÓN INTEGRAL DE PROPAGACIÓN DE CONFIGURACIÓN
        // =====================================================================

        // 1. Callback invocado para actualizar Header Azul de PosScreen
        expect(settingsSavedCalled, isTrue, reason: 'onSettingsSaved debe ser invocado al guardar');

        // 2. Estado Único Central (BusinessConfig.current y notifier)
        expect(BusinessConfig.current.negocioNombre, 'CARprog Master Locksmith');
        expect(BusinessConfig.current.negocioTelefono, '555-987-6543');
        expect(BusinessConfig.current.mayoreoUmbralGlobal, 8.0);
        expect(BusinessConfig.current.ticketAnchoPapel, '58mm');
        expect(BusinessConfig.current.ticketHeader, '¡BIENVENIDOS A CARPROG MASTER!');
        expect(BusinessConfig.current.permisoDescuentos, isTrue);
        expect(BusinessConfig.current.cfdiSerie, 'B');

        // 3. Reglas del Carrito sincronizadas en tiempo real
        expect(cartController.mayoreoUmbralGlobal, 8.0, reason: 'CartController debe haber recibido el nuevo umbral global de mayoreo');
        expect(cartController.mayoreoAutoEnabled, isTrue);

        // 4. Configuración de Hardware actualizada en PrinterService
        expect(fakePrinterService.config.paperSize, PaperSize.mm58, reason: 'PrinterService debe reflejar 58mm');

        // 5. El generador físico de tickets (EscPosTicketBuilder) produce el ticket con los nuevos datos
        final sampleTicketData = TicketPrintData(
          negocioNombre: BusinessConfig.current.negocioNombre,
          telefono: BusinessConfig.current.negocioTelefono,
          mensajeSuperior: BusinessConfig.current.ticketHeader,
          folio: 'TK-100',
          fecha: DateTime.now(),
          cajero: 'Caja 1',
          turnoId: 'T1',
          items: [],
          subtotal: 100.0,
          total: 100.0,
          pagos: [],
          cambio: 0.0,
        );
        final builder58 = EscPosTicketBuilder(paperSize: PaperSize.mm58);
        final plainText = builder58.buildPlainText(sampleTicketData);
        expect(plainText, contains('CARprog Master Locksmith'));
        expect(plainText, contains('555-987-6543'));
        expect(plainText, contains('¡BIENVENIDOS A CARPROG MASTER!'));
      },
    );
  });
}

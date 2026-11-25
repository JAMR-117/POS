import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/screens/settings_screen.dart';
import 'package:client/presentation/widgets/advanced_product_search_dialog.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/product_or_service_action_dialog.dart';
import 'package:client/presentation/widgets/quick_product_form_dialog.dart';

// Fake SQLite helper para tests aislados
class FakeDatabaseHelperSprint2 extends DatabaseHelper {
  final Map<String, String> _config = {};

  FakeDatabaseHelperSprint2() : super.internal();

  @override
  Future<String?> getConfig(String key) async => _config[key];

  @override
  Future<void> setConfig(String key, String value) async {
    _config[key] = value;
  }

  @override
  Future<Map<String, String>> getAllConfig() async => Map.unmodifiable(_config);
}

// Fake SalesRepository para simular departamentos y servicios
class FakeSalesRepositorySprint2 extends SalesRepository {
  final List<String> departments = ['Servicios de Cerrajería', 'Automotriz', 'Residencial', 'Candados'];
  final List<Product> catalog = [];
  final List<Product> savedCustomServices = [];

  FakeSalesRepositorySprint2({List<Product>? initialCatalog}) {
    if (initialCatalog != null) {
      catalog.addAll(initialCatalog);
    }
  }

  @override
  Future<List<String>> getDepartmentNames() async => List.unmodifiable(departments);

  @override
  Future<List<Product>> searchProductsAdvanced(String query, {int limit = 35}) async {
    return catalog.where((p) {
      final matchQuery = query.isEmpty ||
          p.nombre.toLowerCase().contains(query.toLowerCase()) ||
          (p.sku?.toLowerCase().contains(query.toLowerCase()) ?? false) ||
          (p.codigoBarras?.toLowerCase().contains(query.toLowerCase()) ?? false);
      return matchQuery;
    }).take(limit).toList();
  }

  @override
  Future<List<Product>> getApplicableServicesForDepartment(String departamento) async {
    return catalog.where((p) => p.esServicio).toList();
  }

  @override
  Future<void> saveCustomService(Product service) async {
    savedCustomServices.add(service);
    catalog.add(service);
  }
}

// Fake ProductRepository para probar apertura de edición rápida F2
class FakeProductRepositorySprint2 extends ProductRepository {
  final Map<String, Product> products = {};

  FakeProductRepositorySprint2(List<Product> initialList) {
    for (final p in initialList) {
      products[p.id] = p;
      if (p.codigoBarras != null) products[p.codigoBarras!] = p;
      if (p.sku != null) products[p.sku!] = p;
    }
  }

  @override
  Future<void> saveProduct(Product product, {bool isUpdate = false}) async {
    products[product.id] = product;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessConfig.current = const BusinessConfig();
    BusinessConfig.notifier.value = const BusinessConfig();
  });

  group('SPRINT 2 - REQUISITO 1: Redondeo en Efectivo Opcional', () {
    test('BusinessConfig guarda y carga correctamente la preferencia redondeo_habilitado', () async {
      final fakeDb = FakeDatabaseHelperSprint2();

      // Por defecto redondeoHabilitado es true
      final cfgDefault = await BusinessConfig.load(dbHelper: fakeDb);
      expect(cfgDefault.redondeoHabilitado, isTrue);

      // Desactivar redondeo y guardar
      final cfgDisabled = cfgDefault.copyWith(redondeoHabilitado: false);
      await cfgDisabled.save(dbHelper: fakeDb);

      expect(await fakeDb.getConfig('redondeo_habilitado'), 'false');

      // Recargar desde BD
      final cfgReloaded = await BusinessConfig.load(dbHelper: fakeDb);
      expect(cfgReloaded.redondeoHabilitado, isFalse);
    });

    test('CartController actualiza cálculos reactivos según redondeoHabilitado', () {
      final cart = CartController();
      expect(cart.redondeoHabilitado, isTrue);

      // Simular item con precio que genera centavos (.40)
      final prod = Product(
        id: 'P1',
        sku: 'TEST-1',
        nombre: 'Llave Hueca',
        descripcion: 'Llave de prueba hueca',
        departamento: 'Residencial',
        precioCompra: 5.0,
        precioVenta: 10.40,
        stockActual: 100,
      );
      cart.addProduct(prod, quantity: 1.0);
      expect(cart.total, 10.40);

      // Con redondeo activado (10.40 -> 10.50 con ajuste de +0.10)
      expect(cart.totalRedondeadoEfectivo, 10.50);
      expect(cart.ajusteRedondeo, 0.10);

      // Desactivar redondeo
      cart.setRedondeoConfig(habilitado: false);
      expect(cart.redondeoHabilitado, isFalse);
      expect(cart.totalRedondeadoEfectivo, 10.40);
      expect(cart.ajusteRedondeo, 0.0);
    });

    testWidgets('CheckoutDialog respeta redondeoHabilitado desactivado (centavos exactos)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final cart = CartController();
      cart.setRedondeoConfig(habilitado: false);

      final prod = Product(
        id: 'P1',
        sku: 'TEST-1',
        nombre: 'Cilindro',
        descripcion: 'Cilindro de prueba',
        departamento: 'Residencial',
        precioCompra: 5.0,
        precioVenta: 12.35,
        stockActual: 100,
      );
      cart.addProduct(prod, quantity: 1.0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                return ElevatedButton(
                  onPressed: () {
                    showDialog<CheckoutResult>(
                      context: ctx,
                      builder: (_) => CheckoutDialog(
                        cartController: cart,
                        corteCajaId: 'CORTE-001',
                      ),
                    );
                  },
                  child: const Text('Abrir Cobro'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir Cobro'));
      await tester.pumpAndSettle();

      // El campo de efectivo debe inicializarse con el monto EXACTO sin redondeo (12.35)
      final cashField = find.byType(TextField).first;
      final textController = (tester.widget(cashField) as TextField).controller;
      expect(textController?.text, '12.35');

      // El switch de redondeo en efectivo debe encontrarse apagado por defecto
      final switchFinder = find.byKey(const Key('checkout_round_cents_switch'));
      expect(switchFinder, findsOneWidget);
      final switchWidget = tester.widget<Switch>(switchFinder);
      expect(switchWidget.value, isFalse);

      // Si el usuario enciende manualmente el switch en el modal, se aplica el redondeo
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      final switchWidgetOn = tester.widget<Switch>(switchFinder);
      expect(switchWidgetOn.value, isTrue);
      // 12.35 redondeado a 50 centavos = 12.50
      expect(textController?.text, '12.50');
    });

    testWidgets('SettingsScreen permite activar/desactivar redondeo y persiste en CartController', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fakeDb = FakeDatabaseHelperSprint2();
      final cart = CartController();
      expect(cart.redondeoHabilitado, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              dbHelper: fakeDb,
              cartController: cart,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cambiar a Tab 2 (Reglas y Mayoreo)
      await tester.tap(find.text('2. Reglas y Mayoreo'));
      await tester.pumpAndSettle();

      // En Tab 2 existe el switch de redondeo
      final switchFinder = find.byKey(const Key('settings_redondeo_switch'));
      expect(switchFinder, findsOneWidget);

      // Desactivar switch de redondeo
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      // Guardar configuración
      final saveBtn = find.textContaining('Guardar Configuración');
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // Verificar que CartController recibió la nueva configuración desactivada
      expect(cart.redondeoHabilitado, isFalse);
      expect(await fakeDb.getConfig('redondeo_habilitado'), 'false');
    });
  });

  group('SPRINT 2 - REQUISITO 2: Diálogo de Servicios Personalizados y Selector de Departamento', () {
    testWidgets('Permite seleccionar y asignar un departamento al servicio personalizado y retornarlo en el resultado', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final salesRepo = FakeSalesRepositorySprint2();
      final baseProduct = Product(
        id: 'KEY-001',
        sku: 'KW1',
        nombre: 'Llave Kwikset',
        descripcion: 'Llave Kwikset residencial',
        departamento: 'Residencial',
        precioCompra: 5.0,
        precioVenta: 20.0,
        stockActual: 50,
      );

      ProductOrServiceResult? capturedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () async {
                    capturedResult = await ProductOrServiceActionDialog.show(
                      context: context,
                      product: baseProduct,
                      salesRepository: salesRepo,
                    );
                  },
                  child: const Text('Abrir Modal'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir modal
      await tester.tap(find.text('Abrir Modal'));
      await tester.pumpAndSettle();

      // Paso 1: Pulsar en "🛠️ Aplicar Servicio"
      final applyServiceBtn = find.textContaining('Aplicar Servicio');
      expect(applyServiceBtn, findsOneWidget);
      await tester.tap(applyServiceBtn);
      await tester.pumpAndSettle();

      // Paso 2: Pulsar en botón de servicio personalizado
      final customServiceBtn = find.textContaining('Personalizado');
      expect(customServiceBtn, findsWidgets);
      await tester.tap(customServiceBtn.first);
      await tester.pumpAndSettle();

      // Verificar que el selector de departamento esté visible con sus opciones
      final deptDropdown = find.byKey(const Key('custom_service_department_dropdown'));
      expect(deptDropdown, findsOneWidget);

      // Cambiar departamento a "Automotriz"
      await tester.tap(deptDropdown);
      await tester.pumpAndSettle();

      final automotrizOption = find.text('Automotriz').last;
      await tester.tap(automotrizOption);
      await tester.pumpAndSettle();

      // Introducir precio del servicio
      final priceField = find.widgetWithText(TextField, '50.00');
      if (priceField.evaluate().isNotEmpty) {
        await tester.enterText(priceField, '120.00');
      }

      // Confirmar creación del servicio
      final confirmBtn = find.textContaining('Agregar al Ticket');
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      // Verificar que el modal retornó un servicio con el departamento seleccionado ("Automotriz")
      expect(capturedResult, isNotNull);
      expect(capturedResult!.isService, isTrue);
      expect(capturedResult!.selectedService, isNotNull);
      expect(capturedResult!.selectedService!.departamento, 'Automotriz');
    });

    testWidgets('Al guardar servicio en catálogo, persiste con el departamento seleccionado', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final salesRepo = FakeSalesRepositorySprint2();
      final baseProduct = Product(
        id: 'KEY-002',
        sku: 'TOY43',
        nombre: 'Llave Toyota',
        descripcion: 'Llave Toyota automotriz',
        departamento: 'Automotriz',
        precioCompra: 15.0,
        precioVenta: 150.0,
        stockActual: 10,
      );

      ProductOrServiceResult? capturedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () async {
                    capturedResult = await ProductOrServiceActionDialog.show(
                      context: context,
                      product: baseProduct,
                      salesRepository: salesRepo,
                    );
                  },
                  child: const Text('Abrir Modal'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir Modal'));
      await tester.pumpAndSettle();

      // Paso 1: Aplicar Servicio
      await tester.tap(find.textContaining('Aplicar Servicio'));
      await tester.pumpAndSettle();

      // Paso 2: Personalizado
      await tester.tap(find.textContaining('Personalizado').first);
      await tester.pumpAndSettle();

      // Seleccionar persistencia: "Guardar servicio"
      final saveSegment = find.textContaining('Guardar servicio');
      expect(saveSegment, findsOneWidget);
      await tester.tap(saveSegment);
      await tester.pumpAndSettle();

      // Seleccionar departamento "Servicios de Cerrajería"
      final deptDropdown = find.byKey(const Key('custom_service_department_dropdown'));
      await tester.tap(deptDropdown);
      await tester.pumpAndSettle();

      final srvOption = find.text('Servicios de Cerrajería').last;
      await tester.tap(srvOption);
      await tester.pumpAndSettle();

      // Confirmar
      final confirmBtn = find.textContaining('Agregar al Ticket');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      // Verificar resultado y persistencia en SalesRepository
      expect(capturedResult, isNotNull);
      expect(capturedResult!.selectedService!.departamento, 'Servicios de Cerrajería');
      expect(salesRepo.savedCustomServices.length, 1);
      expect(salesRepo.savedCustomServices.first.departamento, 'Servicios de Cerrajería');
    });
  });

  group('SPRINT 2 - REQUISITO 3: Superbuscador [F1] y Acción Interactiva F2 Editar / Alta', () {
    testWidgets('Badge F2 y botón Editar Producto [F2] son clickeables y abren QuickProductFormDialog', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final sampleProduct = Product(
        id: 'PROD-100',
        sku: 'SKU-100',
        codigoBarras: '750123456789',
        nombre: 'Candado de Alta Seguridad',
        descripcion: 'Candado pesado',
        departamento: 'Candados',
        precioCompra: 80.0,
        precioVenta: 180.0,
        stockActual: 15,
      );

      final salesRepo = FakeSalesRepositorySprint2(initialCatalog: [sampleProduct]);
      final prodRepo = FakeProductRepositorySprint2([sampleProduct]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    AdvancedProductSearchDialog.show(
                      context: context,
                      salesRepository: salesRepo,
                      productRepository: prodRepo,
                      initialQuery: 'Candado',
                    );
                  },
                  child: const Text('Abrir Superbuscador'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir Superbuscador [F1]
      await tester.tap(find.text('Abrir Superbuscador'));
      await tester.pumpAndSettle();

      // Verificar que el producto aparece en resultados
      expect(find.text('Candado de Alta Seguridad'), findsOneWidget);

      // Verificar presencia del botón interactivo "Editar Producto [F2]"
      final btnEditF2 = find.byKey(const Key('btn_supersearch_edit_f2'));
      expect(btnEditF2, findsOneWidget);

      // Verificar presencia del badge interactivo F2
      final badgeEditF2 = find.byKey(const Key('shortcut_badge_f2_edit'));
      expect(badgeEditF2, findsOneWidget);

      // Hacer clic en el botón de Editar [F2]
      await tester.tap(btnEditF2);
      await tester.pumpAndSettle();

      // Debe abrirse QuickProductFormDialog con el producto cargado
      expect(find.byType(QuickProductFormDialog), findsOneWidget);
      expect(find.text('Alta Rápida de Producto'), findsOneWidget);

      // Cerrar QuickProductFormDialog
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      // Ahora probar haciendo clic en el badge interactivo de atajo F2
      await tester.tap(badgeEditF2);
      await tester.pumpAndSettle();

      // Debe abrirse nuevamente QuickProductFormDialog
      expect(find.byType(QuickProductFormDialog), findsOneWidget);
    });

    testWidgets('Superbuscador maneja fallback seguro cuando productRepository es nulo sin crashear', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final sampleProduct = Product(
        id: 'PROD-200',
        sku: 'SKU-200',
        codigoBarras: '999888777',
        nombre: 'Control Remoto Automotriz',
        descripcion: 'Control remoto para auto',
        departamento: 'Automotriz',
        precioCompra: 120.0,
        precioVenta: 450.0,
        stockActual: 5,
      );

      final salesRepo = FakeSalesRepositorySprint2(initialCatalog: [sampleProduct]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    AdvancedProductSearchDialog.show(
                      context: context,
                      salesRepository: salesRepo,
                      // productRepository omitido intencionalmente para validar fallback
                      initialQuery: 'Control',
                    );
                  },
                  child: const Text('Abrir Superbuscador Fallback'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Abrir Superbuscador Fallback'));
      await tester.pumpAndSettle();

      expect(find.text('Control Remoto Automotriz'), findsOneWidget);

      // Hacer clic en Editar [F2] sin productRepository explícito
      final btnEditF2 = find.byKey(const Key('btn_supersearch_edit_f2'));
      expect(btnEditF2, findsOneWidget);

      await tester.tap(btnEditF2);
      await tester.pumpAndSettle();

      // No debe ocurrir crash y debe abrirse QuickProductFormDialog gracias al fallback seguro
      expect(find.byType(QuickProductFormDialog), findsOneWidget);
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/product_repository.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/controllers/cart_controller.dart';
import 'package:client/presentation/screens/product_form_screen.dart';
import 'package:client/presentation/widgets/checkout_dialog.dart';
import 'package:client/presentation/widgets/common_article_dialog.dart';

class _FakeProductRepository extends ProductRepository {
  _FakeProductRepository() : super(dbHelper: DatabaseHelper.instance);

  @override
  Future<List<Product>> getPhysicalProducts() async => const [];

  @override
  Future<List<String>> getDepartmentNames() async => const [
        'Residencial',
        'Automotriz',
        'Seguridad / Alta Seguridad',
        'Motocicleta',
        'Accesorios y Pilas',
      ];
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final sampleProduct = Product(
    id: 'P-FORM-1',
    codigoBarras: '7509990001',
    sku: 'R-52',
    nombre: 'Llave Virgen R-52',
    descripcion: 'Llave estándar residencial',
    marca: 'Alba',
    departamento: 'Seguridad / Alta Seguridad',
    precioCompra: 8.0,
    precioVenta: 25.0,
    stockActual: 30.0,
    stockMinimo: 10.0,
  );

  testWidgets('1. ProductFormScreen en Celular Vertical (390x844): Departamento al 100% ancho y 0 overflows', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeProductRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ProductFormScreen(
          productToEdit: sampleProduct,
          repository: repo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Desplazar hasta la sección de Departamento y Stock
    await tester.scrollUntilVisible(
      find.text('Departamento *'),
      250.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Departamento *'), findsOneWidget);
    expect(find.text('Stock Físico'), findsOneWidget);
    expect(find.text('Stock Mínimo'), findsOneWidget);

    final dropdownSize = tester.getSize(find.byType(DropdownButtonFormField<String>));
    expect(dropdownSize.width, greaterThan(300.0));
  });

  testWidgets('2. ProductFormScreen en Celular Horizontal con Teclado (844x390, bottom=180): scroll cómodo y 0 overflows', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeProductRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(844, 390),
            viewInsets: EdgeInsets.only(bottom: 180),
          ),
          child: ProductFormScreen(
            productToEdit: sampleProduct,
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('GUARDAR PRODUCTO FÍSICO'),
      250.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('GUARDAR PRODUCTO FÍSICO'), findsOneWidget);
  });

  testWidgets('3. ProductFormScreen en Escritorio (1440x900): conserva etiquetas completas y 3 columnas', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeProductRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: ProductFormScreen(
          productToEdit: sampleProduct,
          repository: repo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Departamento Estandarizado *'),
      250.0,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Departamento Estandarizado *'), findsOneWidget);
    expect(find.text('Stock Físico Actual'), findsOneWidget);
    expect(find.text('Stock Mínimo (Punto de Reorden)'), findsOneWidget);
  });

  testWidgets('4. CommonArticleDialog y CheckoutDialog ocultan atajos en móvil y los conservan en escritorio', (tester) async {
    final cart = CartController(salesRepository: SalesRepository(dbHelper: DatabaseHelper.instance));

    // Móvil (390x844)
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CommonArticleDialog(cartController: cart))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('AGREGAR'), findsOneWidget);
    expect(find.text('AGREGAR [ENTER]'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CheckoutDialog(cartController: cart, corteCajaId: 'CORTE-1'))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('CANCELAR'), findsOneWidget);
    expect(find.text('COBRAR'), findsOneWidget);
    expect(find.text('CANCELAR [ESC]'), findsNothing);

    // Escritorio (1440x900)
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CheckoutDialog(cartController: cart, corteCajaId: 'CORTE-1'))),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('CANCELAR [ESC]'), findsOneWidget);
    expect(find.text('COBRAR [ENTER]'), findsOneWidget);
  });
}

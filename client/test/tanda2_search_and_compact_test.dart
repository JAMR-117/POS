import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/core/utils/responsive_layout.dart';
import 'package:client/data/local/database_helper.dart';
import 'package:client/data/local/models.dart';
import 'package:client/data/repositories/sales_repository.dart';
import 'package:client/presentation/widgets/advanced_product_search_dialog.dart';

class _FakeSalesRepository extends SalesRepository {
  final List<Product> products;

  _FakeSalesRepository(this.products) : super(dbHelper: DatabaseHelper.instance);

  @override
  Future<List<Product>> searchProductsAdvanced(String query, {int limit = 50}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty || q == '%') return products;
    return products
        .where((p) =>
            p.nombre.toLowerCase().contains(q) ||
            (p.sku?.toLowerCase().contains(q) ?? false) ||
            (p.codigoEquivalencia?.toLowerCase().contains(q) ?? false))
        .toList();
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final sampleProducts = <Product>[
    Product(
      id: 'P1',
      sku: 'VW-01',
      nombre: 'Llave Hueca VW Jetta',
      descripcion: 'Llave hueca para programación',
      marca: 'JMA',
      codigoEquivalencia: 'HU66',
      departamento: 'Automotriz',
      precioCompra: 40.0,
      precioVenta: 120.0,
      stockActual: 15.0,
      stockMinimo: 5.0,
    ),
    Product(
      id: 'P2',
      sku: 'TP-23',
      nombre: 'Chip Transponder TP23',
      descripcion: 'Transponder precargado VW',
      marca: 'JMA',
      departamento: 'Automotriz',
      precioCompra: 70.0,
      precioVenta: 220.0,
      stockActual: 8.0,
      stockMinimo: 3.0,
    ),
    Product(
      id: 'P3',
      sku: 'PHI-52',
      nombre: 'Llave Residencial Phillips 52',
      descripcion: 'Llave estándar de latón',
      marca: 'Alba',
      codigoEquivalencia: 'R-52',
      departamento: 'Residencial',
      precioCompra: 5.0,
      precioVenta: 25.0,
      stockActual: 45.0,
      stockMinimo: 10.0,
    ),
  ];

  testWidgets('1. ResponsiveLayout helpers detectan vertical, horizontal y escritorio + buttonLabel', (tester) async {
    // Celular vertical (390x844)
    late bool compactW, compactH, compactS;
    late String lbl;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(390, 844)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) {
              compactW = ctx.isCompactWidth;
              compactH = ctx.isCompactHeight;
              compactS = ctx.isCompactScreen;
              lbl = ctx.buttonLabel(desktop: 'Agregar a Ticket [ENTER]', compact: 'Agregar');
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(compactW, isTrue);
    expect(compactH, isFalse);
    expect(compactS, isTrue);
    expect(lbl, 'Agregar');

    // Celular horizontal (844x390)
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(844, 390)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) {
              compactW = ctx.isCompactWidth;
              compactH = ctx.isCompactHeight;
              compactS = ctx.isCompactScreen;
              lbl = ctx.buttonLabel(desktop: 'Buscar [F1]');
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(compactW, isFalse);
    expect(compactH, isTrue);
    expect(compactS, isTrue);
    expect(lbl, 'Buscar');

    // Escritorio (1440x900)
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1440, 900)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) {
              compactW = ctx.isCompactWidth;
              compactH = ctx.isCompactHeight;
              compactS = ctx.isCompactScreen;
              lbl = ctx.buttonLabel(desktop: 'Agregar a Ticket [ENTER]', compact: 'Agregar');
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(compactW, isFalse);
    expect(compactH, isFalse);
    expect(compactS, isFalse);
    expect(lbl, 'Agregar a Ticket [ENTER]');
  });

  testWidgets('2. Buscador en Celular Vertical (390x844) con teclado (bottom=300): muestra tarjetas y 0 overflows', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    Product? selected;
    final repo = _FakeSalesRepository(sampleProducts);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: 300),
          ),
          child: Scaffold(
            body: AdvancedProductSearchDialog(
              salesRepository: repo,
              onProductSelected: (p) => selected = p,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Llave Hueca VW Jetta'), findsOneWidget);
    expect(find.text('Chip Transponder TP23'), findsOneWidget);
    expect(find.text('Cerrar [ESC]'), findsNothing);
    expect(find.text('Editar Producto [F2]'), findsNothing);

    await tester.tap(find.text('Llave Hueca VW Jetta'));
    await tester.pump();
    expect(selected?.id, 'P1');
  });

  testWidgets('3. Buscador en Celular Horizontal (844x390): muestra tarjetas sin teclado y 0 overflows', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeSalesRepository(sampleProducts);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdvancedProductSearchDialog(
            salesRepository: repo,
            onProductSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Llave Hueca VW Jetta'), findsOneWidget);
    expect(find.text('Chip Transponder TP23'), findsOneWidget);
    expect(find.text('Cerrar [ESC]'), findsNothing);
  });

  testWidgets('4. Buscador en Escritorio (1440x900): conserva tabla completa y botones con atajos intactos', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeSalesRepository(sampleProducts);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdvancedProductSearchDialog(
            salesRepository: repo,
            onProductSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('CLAVE/SKU'), findsOneWidget);
    expect(find.text('Cerrar [ESC]'), findsOneWidget);
    expect(find.text('Editar Producto [F2]'), findsOneWidget);
    expect(find.text('Agregar a Ticket [ENTER]'), findsOneWidget);
  });
}

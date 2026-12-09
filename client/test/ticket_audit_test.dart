import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:client/core/string_utils.dart';
import 'package:client/data/hardware/esc_pos_ticket_builder.dart';
import 'package:client/data/hardware/printer_service.dart';
import 'package:client/data/local/business_config.dart';
import 'package:client/data/local/models.dart';

bool _containsSubsequence(Uint8List haystack, List<int> needle) {
  if (needle.isEmpty || needle.length > haystack.length) return false;
  for (int i = 0; i <= haystack.length - needle.length; i++) {
    bool match = true;
    for (int j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BusinessConfig.current = const BusinessConfig();
  });

  group('1. Codificación real ESC/POS de acentos y caracteres españoles', () {
    test('Modo CP850 (por defecto) emite ESC t 2 y bytes exactos para Cerrajería, Electrónica, Ñoño, ¿Gracias!', () {
      const sample = 'Cerrajería, Electrónica, Ñoño, ¿Gracias!';
      final encoded = EscPosTicketBuilder.encodeText(sample, EscPosCodePage.cp850);

      // Verificar secuencia exacta byte a byte en CP850
      final expectedBytes = <int>[
        ...'Cerrajer'.codeUnits,
        0xA1, // í
        ...'a, Electr'.codeUnits,
        0xA2, // ó
        ...'nica, '.codeUnits,
        0xA5, // Ñ
        ...'o'.codeUnits,
        0xA4, // ñ
        ...'o, '.codeUnits,
        0xA8, // ¿
        ...'Gracias!'.codeUnits,
      ];
      expect(encoded, orderedEquals(expectedBytes));

      // Verificar mapa completo de caracteres españoles en CP850
      final fullTable = EscPosTicketBuilder.encodeText(
        'áéíóúñÑÁÉÍÓÚüÜ¿¡°',
        EscPosCodePage.cp850,
      );
      expect(
        fullTable,
        orderedEquals([
          0xA0, 0x82, 0xA1, 0xA2, 0xA3, // á é í ó ú
          0xA4, 0xA5, // ñ Ñ
          0xB5, 0x90, 0xD6, 0xE0, 0xE9, // Á É Í Ó Ú
          0x81, 0x9A, // ü Ü
          0xA8, 0xAD, 0xF8, // ¿ ¡ °
        ]),
      );

      // Verificar que buildTicket comienza con ESC @ + ESC t 2
      final builder = EscPosTicketBuilder(
        paperSize: PaperSize.mm80,
        codePage: EscPosCodePage.cp850,
      );
      final bytes = builder.buildTicket(
        TicketPrintData(
          negocioNombre: 'Cerrajería y Electrónica',
          folio: 'TK-CP850',
          fecha: DateTime(2026, 12, 9, 11, 30),
          cajero: 'Ñoño',
          turnoId: 'TURNO-01',
          items: [
            SaleDetailItem(
              id: 'i1',
              productoId: 'LLV-01',
              sku: 'LLV-01',
              nombre: 'Programación de llave',
              descripcion: 'Programación de llave',
              cantidad: 1,
              precioHistorico: 100.0,
              costoHistorico: 40.0,
              totalLinea: 100.0,
            ),
          ],
          subtotal: 100.0,
          total: 100.0,
          pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 100.0)],
          cambio: 0.0,
          piePagina: '¡Gracias!',
          notasTicket: sample,
        ),
      );

      // ESC @ (0x1B, 0x40) seguido de ESC t 2 (0x1B, 0x74, 0x02)
      expect(bytes.sublist(0, 5), orderedEquals([0x1B, 0x40, 0x1B, 0x74, 0x02]));
      expect(_containsSubsequence(bytes, expectedBytes), isTrue);
    });

    test('Modo WPC1252 emite ESC t 16 y bytes Latin-1 esperados', () {
      const sample = 'Cerrajería, Electrónica, Ñoño, ¿Gracias! ¡Éxito!';
      final encoded = EscPosTicketBuilder.encodeText(sample, EscPosCodePage.wpc1252);

      final expectedBytes = <int>[
        ...'Cerrajer'.codeUnits,
        0xED, // í
        ...'a, Electr'.codeUnits,
        0xF3, // ó
        ...'nica, '.codeUnits,
        0xD1, // Ñ
        ...'o'.codeUnits,
        0xF1, // ñ
        ...'o, '.codeUnits,
        0xBF, // ¿
        ...'Gracias! '.codeUnits,
        0xA1, // ¡
        0xC9, // É
        ...'xito!'.codeUnits,
      ];
      expect(encoded, orderedEquals(expectedBytes));

      final builder = EscPosTicketBuilder(
        paperSize: PaperSize.mm80,
        codePage: EscPosCodePage.wpc1252,
      );
      final bytes = builder.buildTicket(
        TicketPrintData(
          negocioNombre: 'Cerrajería',
          folio: 'TK-1252',
          fecha: DateTime(2026, 12, 9, 11, 30),
          cajero: 'Admin',
          turnoId: 'TURNO-01',
          items: [
            SaleDetailItem(
              id: 'i1',
              productoId: 'LLV-02',
              sku: 'LLV-02',
              nombre: 'Llave electrónica',
              descripcion: 'Llave electrónica',
              cantidad: 1,
              precioHistorico: 50.0,
              costoHistorico: 20.0,
              totalLinea: 50.0,
            ),
          ],
          subtotal: 50.0,
          total: 50.0,
          pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 50.0)],
          cambio: 0.0,
          codePage: 'WPC1252',
          notasTicket: sample,
        ),
      );

      // ESC @ (0x1B, 0x40) seguido de ESC t 16 (0x1B, 0x74, 0x10)
      expect(bytes.sublist(0, 5), orderedEquals([0x1B, 0x40, 0x1B, 0x74, 0x10]));
      expect(_containsSubsequence(bytes, expectedBytes), isTrue);
    });

    test('Modo ASCII funciona como respaldo manual sin acentos', () {
      final encoded = EscPosTicketBuilder.encodeText(
        'Cerrajería Ñoño ¿Hola!',
        EscPosCodePage.ascii,
      );
      expect(String.fromCharCodes(encoded), 'Cerrajeria Nono Hola!');
    });
  });

  group('2. Auditoría integral de Ticket de Cobro, Reimpresión, 58mm/80mm y Acentos en Letra', () {
    test('numeroALetras respeta ortografía y acentos en español', () {
      expect(numeroALetras(16.0), 'DIECISÉIS PESOS 00/100 M.N.');
      expect(numeroALetras(22.50), 'VEINTIDÓS PESOS 50/100 M.N.');
      expect(numeroALetras(23.0), 'VEINTITRÉS PESOS 00/100 M.N.');
      expect(numeroALetras(26.15), 'VEINTISÉIS PESOS 15/100 M.N.');
      expect(numeroALetras(1000000.0), 'UN MILLÓN PESOS 00/100 M.N.');
    });

    test('Ticket de cobro real incluye datos actualizados del negocio, SKU, P.U., TOTAL A PAGAR, recibido, cambio, notas y código de barras condicional', () {
      const customConfig = BusinessConfig(
        negocioNombre: 'Cerrajería CARprog Pro',
        negocioLeyenda: 'Duplicado y Electrónica Automotriz',
        negocioRfc: 'CARP901016XYZ',
        negocioDireccion: 'Av. Tecnológico #405, Querétaro',
        negocioTelefono: '442-555-0199',
        ticketHeader: '¡BIENVENIDO A CARprog!',
        ticketFooter: 'Conserve su comprobante para aclaraciones.',
        ticketGarantia: 'Garantía de 30 días en duplicados.',
        ticketAnchoPapel: '80mm',
        ticketCodePage: 'CP850',
        ticketMostrarCodigoBarras: true,
      );

      final items = [
        SaleDetailItem(
          id: 'det-1',
          productoId: 'LLV-VW-01',
          sku: 'VW-HU66',
          nombre: 'Llave Hueca Automotriz Edición Especial',
          descripcion: 'Llave Hueca Automotriz Edición Especial',
          cantidad: 2.0,
          precioHistorico: 85.0,
          costoHistorico: 35.0,
          descuentoLinea: 10.0,
          totalLinea: 160.0,
        ),
      ];

      final saleTicket = TicketPrintData.fromBusinessConfig(
        config: customConfig,
        esCopia: false,
        folio: 'TK-98765',
        fecha: DateTime(2026, 12, 9, 11, 45),
        cajero: 'Administrador Principal',
        turnoId: 'SHIFT-12345678',
        clienteNombre: 'Taller Peña & Hijos',
        items: items,
        subtotal: 170.0,
        descuentoTotal: 10.0,
        total: 160.0,
        ajusteRedondeo: 0.0,
        pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 160.0)],
        montoRecibido: 200.0,
        cambio: 40.0,
        notasTicket: 'Entregar chip programado mañana a las 10:00',
      );

      final builder80 = EscPosTicketBuilder(paperSize: PaperSize.mm80, codePage: EscPosCodePage.cp850);
      final plain80 = builder80.buildPlainText(saleTicket);
      final raw80 = builder80.buildTicket(saleTicket);

      // Datos del negocio desde BusinessConfig
      expect(plain80, contains('Cerrajería CARprog Pro'));
      expect(plain80, contains('Duplicado y Electrónica Automotriz'));
      expect(plain80, contains('RFC: CARP901016XYZ'));
      expect(plain80, contains('Av. Tecnológico #405, Querétaro'));
      expect(plain80, contains('TEL: 442-555-0199'));
      expect(plain80, contains('Garantía de 30 días en duplicados.'));
      expect(plain80, contains('Conserve su comprobante para aclaraciones.'));

      // Partidas: SKU, descripción con acentos (respetando word-wrap a 48 cols), cantidad x P.U., descuento y total
      final normalizedPlain80 = plain80.replaceAll('\n', ' ');
      expect(normalizedPlain80, contains('[VW-HU66] Llave Hueca Automotriz Edición Especial'));
      expect(plain80, contains('2 x \$85.00'));
      expect(plain80, contains('\$160.00'));
      expect(plain80, contains('-\$10.00'));

      // Totales, recibido, cambio, notas y NO marca de copia en venta original
      expect(plain80, contains('TOTAL A PAGAR:'));
      expect(plain80, isNot(contains('TOTAL A PAGAR:                        \$0.00')));
      expect(plain80, contains('RECIBIDO:'));
      expect(plain80, contains('\$200.00'));
      expect(plain80, contains('CAMBIO ENTREGADO:'));
      expect(plain80, contains('\$40.00'));
      expect(plain80, contains('Entregar chip programado mañana a las 10:00'));
      expect(plain80, isNot(contains('COPIA DE COMPROBANTE')));

      // Código de barras presente en ESC/POS (GS k 4 -> 0x1D, 0x6B, 0x04) y vista previa
      expect(plain80, contains('|| |||||| | |||||||| |||||'));
      expect(_containsSubsequence(raw80, [0x1D, 0x6B, 0x04]), isTrue);

      // Sin código de barras cuando la bandera está apagada
      final noBarcodeTicket = TicketPrintData.fromBusinessConfig(
        config: customConfig.copyWith(ticketMostrarCodigoBarras: false),
        folio: 'TK-98765',
        fecha: DateTime(2026, 12, 9, 11, 45),
        cajero: 'Administrador Principal',
        turnoId: 'SHIFT-12345678',
        items: items,
        subtotal: 170.0,
        descuentoTotal: 10.0,
        total: 160.0,
        pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 160.0)],
        cambio: 0.0,
      );
      expect(builder80.buildPlainText(noBarcodeTicket), isNot(contains('|| |||||| | |||||||| |||||')));
      expect(_containsSubsequence(builder80.buildTicket(noBarcodeTicket), [0x1D, 0x6B, 0x04]), isFalse);

      // Reimpresión debe incluir marca *** COPIA DE COMPROBANTE ***
      final reprintTicket = TicketPrintData.fromBusinessConfig(
        config: customConfig,
        esCopia: true,
        folio: 'TK-98765',
        fecha: DateTime(2026, 12, 9, 11, 45),
        cajero: 'Administrador Principal',
        turnoId: 'SHIFT-12345678',
        items: items,
        subtotal: 170.0,
        descuentoTotal: 10.0,
        total: 160.0,
        pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 160.0)],
        cambio: 0.0,
      );
      expect(builder80.buildPlainText(reprintTicket), contains('*** COPIA DE COMPROBANTE ***'));

      // 58mm no excede 32 columnas en líneas de totales ni partidas
      final builder58 = EscPosTicketBuilder(paperSize: PaperSize.mm58, codePage: EscPosCodePage.cp850);
      final plain58 = builder58.buildPlainText(saleTicket);
      for (final line in plain58.split('\n')) {
        expect(line.length, lessThanOrEqualTo(32), reason: 'Línea 58mm excedió 32 cols: "$line"');
      }
    });

    testWidgets('Vista previa térmica en pantalla no presenta desbordamiento en Móvil (390x844) ni Escritorio (1440x900)', (tester) async {
      final sampleText = EscPosTicketBuilder(paperSize: PaperSize.mm80).buildPlainText(
        TicketPrintData.fromBusinessConfig(
          folio: 'TK-PREVIEW-1',
          fecha: DateTime(2026, 12, 9, 12, 0),
          cajero: 'Administrador Principal',
          turnoId: 'SHIFT-01',
          items: [
            SaleDetailItem(
              id: 'p1',
              productoId: 'KEY-01',
              sku: 'KEY-01',
              nombre: 'Programación de Control Remoto',
              descripcion: 'Programación de Control Remoto',
              cantidad: 1,
              precioHistorico: 500.0,
              costoHistorico: 150.0,
              totalLinea: 500.0,
            ),
          ],
          subtotal: 500.0,
          total: 500.0,
          pagos: [PaymentMethodBreakdown(metodo: 'Efectivo', monto: 500.0)],
          cambio: 0.0,
        ),
      );

      for (final size in [const Size(390, 844), const Size(1440, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => PrinterService.showThermalPreviewDialog(context, sampleText),
                  child: const Text('Abrir Preview'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir Preview'));
        await tester.pumpAndSettle();

        expect(find.text('Vista Previa de Ticket Térmico'), findsOneWidget);
        expect(find.text('Copiar'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Cerrar modal antes del siguiente viewport
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });
}

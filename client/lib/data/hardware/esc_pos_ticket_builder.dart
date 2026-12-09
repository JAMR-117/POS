import 'dart:typed_data';
import '../../core/string_utils.dart';
import '../local/business_config.dart';
import '../local/models.dart';

enum PaperSize {
  mm58(32), // 32 caracteres por columna (estándar 58mm fuente A)
  mm80(48); // 48 caracteres por columna (estándar 80mm fuente A)

  final int maxChars;
  const PaperSize(this.maxChars);
}

/// Tabla de códigos ESC/POS para impresión real de acentos y caracteres en español.
enum EscPosCodePage {
  cp850(
    key: 'CP850',
    displayLabel: 'CP850 (Multilingüe - Recomendado)',
    selectCommand: [0x1B, 0x74, 0x02], // ESC t 2
  ),
  wpc1252(
    key: 'WPC1252',
    displayLabel: 'WPC1252 (Windows Latin-1)',
    selectCommand: [0x1B, 0x74, 0x10], // ESC t 16
  ),
  ascii(
    key: 'ASCII',
    displayLabel: 'ASCII sin acentos (Solo impresoras muy antiguas)',
    selectCommand: [0x1B, 0x74, 0x00], // ESC t 0
  );

  final String key;
  final String displayLabel;
  final List<int> selectCommand;

  const EscPosCodePage({
    required this.key,
    required this.displayLabel,
    required this.selectCommand,
  });

  static EscPosCodePage fromKey(String? raw) {
    final norm = (raw ?? '').trim().toUpperCase();
    switch (norm) {
      case 'WPC1252':
      case 'CP1252':
      case 'LATIN1':
        return EscPosCodePage.wpc1252;
      case 'ASCII':
        return EscPosCodePage.ascii;
      case 'CP850':
      default:
        return EscPosCodePage.cp850;
    }
  }
}

/// Datos requeridos para imprimir el comprobante de venta físico
class TicketPrintData {
  final String negocioNombre;
  final String? negocioLeyenda;
  final String? rfc;
  final String? direccion;
  final String? telefono;
  final String? mensajeSuperior;
  final String folio;
  final DateTime fecha;
  final String cajero;
  final String turnoId;
  final String clienteNombre;
  final List<SaleDetailItem> items;
  final double subtotal;
  final double descuentoTotal;
  final double total;
  final double ajusteRedondeo;
  final List<PaymentMethodBreakdown> pagos;
  final double? montoRecibido;
  final double cambio;
  final String piePagina;
  final String? garantia;
  final String? notasTicket;
  final String? fontFamily;
  final String? fontSize;
  final String? codePage;
  final bool esCopia;

  // Banderas de configuración de plantilla
  final bool mostrarLogo;
  final bool mostrarNombre;
  final bool mostrarContacto;
  final bool mostrarFolioFecha;
  final bool mostrarCajero;
  final bool mostrarCliente;
  final bool mostrarDescuentosRedondeo;
  final bool mostrarTotalLetra;
  final bool mostrarCodigoBarras;

  const TicketPrintData({
    required this.negocioNombre,
    this.negocioLeyenda,
    this.rfc,
    this.direccion,
    this.telefono,
    this.mensajeSuperior,
    required this.folio,
    required this.fecha,
    required this.cajero,
    required this.turnoId,
    this.clienteNombre = 'Público en General',
    required this.items,
    required this.subtotal,
    this.descuentoTotal = 0.0,
    required this.total,
    this.ajusteRedondeo = 0.0,
    required this.pagos,
    this.montoRecibido,
    required this.cambio,
    this.piePagina = '¡Gracias por su preferencia!',
    this.garantia,
    this.notasTicket,
    this.fontFamily,
    this.fontSize,
    this.codePage,
    this.esCopia = false,
    this.mostrarLogo = true,
    this.mostrarNombre = true,
    this.mostrarContacto = true,
    this.mostrarFolioFecha = true,
    this.mostrarCajero = true,
    this.mostrarCliente = true,
    this.mostrarDescuentosRedondeo = true,
    this.mostrarTotalLetra = true,
    this.mostrarCodigoBarras = true,
  });

  /// Fábrica centralizada que garantiza que Ticket Térmico, Reimpresión, Portapapeles
  /// y Cotización lean exactamente la misma Fuente Única de Verdad ([BusinessConfig]).
  factory TicketPrintData.fromBusinessConfig({
    BusinessConfig? config,
    String? fallbackNegocioNombre,
    String? mensajeSuperiorOverride,
    String? piePaginaOverride,
    String? garantiaOverride,
    bool? mostrarCodigoBarrasOverride,
    String? codePageOverride,
    bool esCopia = false,
    required String folio,
    required DateTime fecha,
    required String cajero,
    required String turnoId,
    String clienteNombre = 'Público en General',
    required List<SaleDetailItem> items,
    required double subtotal,
    double descuentoTotal = 0.0,
    required double total,
    double ajusteRedondeo = 0.0,
    required List<PaymentMethodBreakdown> pagos,
    double? montoRecibido,
    required double cambio,
    String? notasTicket,
  }) {
    final cfg = config ?? BusinessConfig.current;
    final resolvedNombre = cfg.negocioNombre.trim().isNotEmpty
        ? cfg.negocioNombre.trim()
        : (fallbackNegocioNombre != null && fallbackNegocioNombre.trim().isNotEmpty
            ? fallbackNegocioNombre.trim()
            : 'CARprog');

    final resolvedHeader = esCopia
        ? (mensajeSuperiorOverride ?? '*** COPIA DE COMPROBANTE ***')
        : (mensajeSuperiorOverride ?? cfg.ticketHeader);

    return TicketPrintData(
      negocioNombre: resolvedNombre,
      negocioLeyenda: cfg.negocioLeyenda,
      rfc: cfg.negocioRfc,
      direccion: cfg.negocioDireccion,
      telefono: cfg.negocioTelefono,
      mensajeSuperior: resolvedHeader,
      folio: folio,
      fecha: fecha,
      cajero: cajero,
      turnoId: turnoId,
      clienteNombre: clienteNombre,
      items: items,
      subtotal: subtotal,
      descuentoTotal: descuentoTotal,
      total: total,
      ajusteRedondeo: ajusteRedondeo,
      pagos: pagos,
      montoRecibido: montoRecibido,
      cambio: cambio,
      piePagina: piePaginaOverride ?? cfg.ticketFooter,
      garantia: garantiaOverride ?? cfg.ticketGarantia,
      notasTicket: notasTicket,
      fontFamily: cfg.ticketFontFamily,
      fontSize: cfg.ticketFontSize,
      codePage: codePageOverride ?? cfg.ticketCodePage,
      esCopia: esCopia,
      mostrarLogo: cfg.ticketMostrarLogo,
      mostrarNombre: cfg.ticketMostrarNombre,
      mostrarContacto: cfg.ticketMostrarContacto,
      mostrarFolioFecha: cfg.ticketMostrarFolioFecha,
      mostrarCajero: cfg.ticketMostrarCajero,
      mostrarCliente: cfg.ticketMostrarCliente,
      mostrarDescuentosRedondeo: cfg.ticketMostrarDescuentosRedondeo,
      mostrarTotalLetra: cfg.ticketMostrarTotalLetra,
      mostrarCodigoBarras: mostrarCodigoBarrasOverride ?? cfg.ticketMostrarCodigoBarras,
    );
  }
}

/// Generador binario nativo de secuencias ESC/POS (con acentos reales CP850/WPC1252)
/// y previsualización térmica en texto plano.
class EscPosTicketBuilder {
  final PaperSize paperSize;
  final EscPosCodePage codePage;
  final BytesBuilder _buffer = BytesBuilder();

  // Comandos estándar ESC/POS
  static const List<int> _escInit = [0x1B, 0x40]; // ESC @ (Inicializar)
  static const List<int> _fontA = [0x1B, 0x4D, 0x00]; // ESC M 0 (Estándar Fuente A)
  static const List<int> _fontB = [0x1B, 0x4D, 0x01]; // ESC M 1 (Condensada Fuente B)
  static const List<int> _alignLeft = [0x1B, 0x61, 0x00]; // ESC a 0
  static const List<int> _alignCenter = [0x1B, 0x61, 0x01]; // ESC a 1
  static const List<int> _boldOn = [0x1B, 0x45, 0x01]; // ESC E 1
  static const List<int> _boldOff = [0x1B, 0x45, 0x00]; // ESC E 0
  static const List<int> _doubleSize = [0x1D, 0x21, 0x11]; // GS ! 0x11 (2x Alto y Ancho)
  static const List<int> _doubleHeight = [0x1D, 0x21, 0x01]; // GS ! 0x01 (2x Alto, 1x Ancho)
  static const List<int> _normalSize = [0x1D, 0x21, 0x00]; // GS ! 0x00 (Normal)
  static const List<int> _cutPaper = [0x1D, 0x56, 0x42, 0x00]; // GS V 66 0 (Corte parcial)
  static const List<int> _openDrawer = [0x1B, 0x70, 0x00, 0x19, 0xFA]; // Pulso cajón

  /// Mapa exacto de caracteres españoles y símbolos comunes a tabla CP850 (ESC t 2).
  static const Map<int, int> _cp850Map = {
    0x00E1: 0xA0, // á
    0x00E9: 0x82, // é
    0x00ED: 0xA1, // í
    0x00F3: 0xA2, // ó
    0x00FA: 0xA3, // ú
    0x00F1: 0xA4, // ñ
    0x00D1: 0xA5, // Ñ
    0x00C1: 0xB5, // Á
    0x00C9: 0x90, // É
    0x00CD: 0xD6, // Í
    0x00D3: 0xE0, // Ó
    0x00DA: 0xE9, // Ú
    0x00FC: 0x81, // ü
    0x00DC: 0x9A, // Ü
    0x00BF: 0xA8, // ¿
    0x00A1: 0xAD, // ¡
    0x00B0: 0xF8, // °
    0x00BA: 0xA7, // º
    0x00AA: 0xA6, // ª
    0x00A2: 0xBD, // ¢
    0x00A3: 0x9C, // £
    0x00D7: 0x9E, // ×
    0x00F7: 0xF6, // ÷
    0x00B1: 0xF1, // ±
    0x00E0: 0x85, // à
    0x00E8: 0x8A, // è
    0x00EC: 0x8D, // ì
    0x00F2: 0x95, // ò
    0x00F9: 0x97, // ù
    0x00E7: 0x87, // ç
    0x00C7: 0x80, // Ç
  };

  /// Normaliza solo comillas tipográficas y guiones largos a equivalentes de 1 byte
  /// manteniendo intactos todos los acentos y signos españoles (`á..ú`, `ñ`, `¿`, `¡`).
  static String normalizePunctuation(String input) {
    if (input.isEmpty) return input;
    return input
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('•', '*')
        .replaceAll('\u00A0', ' ');
  }

  /// Normaliza y sanitiza texto a ASCII puro sin acentos (respaldo manual para impresoras muy antiguas).
  static String sanitizeTextForThermal(String input) {
    if (input.isEmpty) return input;
    return normalizePunctuation(input)
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('Á', 'A')
        .replaceAll('É', 'E')
        .replaceAll('Í', 'I')
        .replaceAll('Ó', 'O')
        .replaceAll('Ú', 'U')
        .replaceAll('ñ', 'n')
        .replaceAll('Ñ', 'N')
        .replaceAll('ü', 'u')
        .replaceAll('Ü', 'U')
        .replaceAll('¿', '')
        .replaceAll('¡', '')
        .replaceAll('°', '');
  }

  /// Codifica [text] a bytes crudos ESC/POS según la tabla [codePage] seleccionada.
  static Uint8List encodeText(String text, EscPosCodePage codePage) {
    if (codePage == EscPosCodePage.ascii) {
      final sanitized = sanitizeTextForThermal(text);
      final out = BytesBuilder(copy: false);
      for (final rune in sanitized.runes) {
        if (rune == 0x0A || rune == 0x0D || rune == 0x09 || (rune >= 0x20 && rune <= 0x7E)) {
          out.addByte(rune);
        } else {
          out.addByte(0x20);
        }
      }
      return out.toBytes();
    }

    final normalized = normalizePunctuation(text);
    final out = BytesBuilder(copy: false);

    if (codePage == EscPosCodePage.cp850) {
      for (final rune in normalized.runes) {
        if (rune == 0x0A || rune == 0x0D || rune == 0x09 || (rune >= 0x20 && rune <= 0x7E)) {
          out.addByte(rune);
        } else {
          final mapped = _cp850Map[rune];
          if (mapped != null) {
            out.addByte(mapped);
          } else {
            // Fallback seguro para emojis u otros caracteres fuera de CP850
            final fallback = sanitizeTextForThermal(String.fromCharCode(rune));
            for (final fb in fallback.runes) {
              if (fb >= 0x20 && fb <= 0x7E) {
                out.addByte(fb);
              }
            }
          }
        }
      }
      return out.toBytes();
    }

    // EscPosCodePage.wpc1252 (Windows-1252 / Latin-1)
    for (final rune in normalized.runes) {
      if (rune == 0x0A || rune == 0x0D || rune == 0x09 || (rune >= 0x20 && rune <= 0x7E)) {
        out.addByte(rune);
      } else if (rune >= 0xA0 && rune <= 0xFF) {
        out.addByte(rune);
      } else if (rune == 0x20AC) {
        out.addByte(0x80); // € en WPC1252
      } else {
        final fallback = sanitizeTextForThermal(String.fromCharCode(rune));
        for (final fb in fallback.runes) {
          if (fb >= 0x20 && fb <= 0x7E) {
            out.addByte(fb);
          }
        }
      }
    }
    return out.toBytes();
  }

  EscPosTicketBuilder({
    this.paperSize = PaperSize.mm80,
    this.codePage = EscPosCodePage.cp850,
  });

  EscPosCodePage _activeCodePage = EscPosCodePage.cp850;

  Uint8List buildTicket(TicketPrintData data, {bool openCashDrawer = false}) {
    _buffer.clear();
    _activeCodePage = data.codePage != null && data.codePage!.trim().isNotEmpty
        ? EscPosCodePage.fromKey(data.codePage)
        : codePage;

    // 1. Inicializar impresora y seleccionar tabla de códigos ESC/POS
    _buffer.add(_escInit);
    _buffer.add(_activeCodePage.selectCommand);

    final bool useFontB =
        (data.fontFamily != null && data.fontFamily!.toLowerCase().contains('fuente b')) ||
            (data.fontSize != null && data.fontSize!.toLowerCase().contains('peque'));
    if (useFontB) {
      _buffer.add(_fontB);
    } else {
      _buffer.add(_fontA);
    }

    if (openCashDrawer) {
      _buffer.add(_openDrawer);
    }

    // 2. Encabezado del negocio
    _buffer.add(_alignCenter);
    if (data.mostrarNombre) {
      _buffer.add(_boldOn);
      _buffer.add(paperSize == PaperSize.mm58 ? _doubleHeight : _doubleSize);
      final nameWidth = paperSize == PaperSize.mm58 ? paperSize.maxChars : (paperSize.maxChars ~/ 2);
      for (final line in wrapText(data.negocioNombre, nameWidth)) {
        _writeText('$line\n');
      }
      _buffer.add(_normalSize);
      _buffer.add(_boldOff);

      if (data.negocioLeyenda != null && data.negocioLeyenda!.isNotEmpty) {
        for (final line in wrapText(data.negocioLeyenda!, paperSize.maxChars)) {
          _writeText('$line\n');
        }
      }
    }

    if (data.mostrarContacto) {
      if (data.direccion != null && data.direccion!.isNotEmpty) {
        for (final line in wrapText(data.direccion!, paperSize.maxChars)) {
          _writeText('$line\n');
        }
      }
      if (data.rfc != null && data.rfc!.isNotEmpty) {
        _writeText('RFC: ${data.rfc}\n');
      }
      if (data.telefono != null && data.telefono!.isNotEmpty) {
        _writeText('TEL: ${data.telefono}\n');
      }
    }

    if (data.esCopia) {
      _buffer.add(_boldOn);
      final copyHeader = (data.mensajeSuperior != null &&
              data.mensajeSuperior!.toUpperCase().contains('COPIA'))
          ? data.mensajeSuperior!
          : '*** COPIA DE COMPROBANTE ***';
      for (final line in wrapText(copyHeader, paperSize.maxChars)) {
        _writeText('$line\n');
      }
      _buffer.add(_boldOff);
    } else if (data.mensajeSuperior != null && data.mensajeSuperior!.isNotEmpty) {
      for (final line in wrapText(data.mensajeSuperior!, paperSize.maxChars)) {
        _writeText('$line\n');
      }
    }

    _writeDivider('=');

    // 3. Metadatos de la Venta
    _buffer.add(_alignLeft);
    if (data.mostrarFolioFecha) {
      _writeText('FOLIO: ${data.folio}\n');
      _writeText('FECHA: ${_formatDate(data.fecha)}\n');
    }
    if (data.mostrarCliente) {
      for (final line in wrapText('CLIENTE: ${data.clienteNombre}', paperSize.maxChars)) {
        _writeText('$line\n');
      }
    }
    if (data.mostrarCajero) {
      for (final line in wrapText(
        'CAJERO: ${data.cajero} | TURNO: ${data.turnoId.safePrefix(8)}',
        paperSize.maxChars,
      )) {
        _writeText('$line\n');
      }
    }

    _writeDivider('-');

    // 4. Cabecera de Partidas
    _buffer.add(_boldOn);
    _writeText('${_formatTwoColumns('CANT  DESCRIPCIÓN', 'TOTAL', paperSize.maxChars)}\n');
    _buffer.add(_boldOff);

    _writeDivider('-');

    // 5. Detalle de Artículos (Clave/SKU + Descripción con acentos + Cantidad x P.U. + Total)
    for (final item in data.items) {
      final bool isGranel = (item.cantidad % 1 != 0);
      final String qtyStr = item.cantidad.toStringAsFixed(isGranel ? 3 : 0);
      final String rawSku = _resolveItemSku(item);
      final String skuPrefix = rawSku.isNotEmpty ? '[$rawSku] ' : '';
      final String itemLabel = item.nombre.trim().isNotEmpty ? item.nombre.trim() : item.descripcion.trim();
      final String lineTotal = '\$${item.totalLinea.toStringAsFixed(2)}';

      for (final wrappedLine in wrapText('$skuPrefix$itemLabel', paperSize.maxChars)) {
        _writeText('$wrappedLine\n');
      }
      _writeText(
        '${_formatTwoColumns('  $qtyStr x \$${item.precioHistorico.toStringAsFixed(2)}', lineTotal, paperSize.maxChars)}\n',
      );

      if (data.mostrarDescuentosRedondeo && item.descuentoLinea > 0) {
        _writeText('${_formatTwoColumns('  (Desc.)', '-\$${item.descuentoLinea.toStringAsFixed(2)}', paperSize.maxChars)}\n');
      }
    }

    _writeDivider('-');

    // 6. Totales y Liquidación (con fallback seguro en caso de desfase en modelo)
    final double effectiveTotal = _resolveEffectiveTotal(data);

    _buffer.add(_alignLeft);
    _writeText('${_formatTwoColumns('SUBTOTAL:', '\$${data.subtotal.toStringAsFixed(2)}', paperSize.maxChars)}\n');

    if (data.mostrarDescuentosRedondeo && data.descuentoTotal > 0) {
      _writeText('${_formatTwoColumns('DESCUENTO:', '-\$${data.descuentoTotal.toStringAsFixed(2)}', paperSize.maxChars)}\n');
    }

    if (data.mostrarDescuentosRedondeo && data.ajusteRedondeo != 0.0) {
      final sign = data.ajusteRedondeo < 0 ? '-' : '+';
      final absVal = data.ajusteRedondeo.abs().toStringAsFixed(2);
      _writeText('${_formatTwoColumns('REDONDEO:', '$sign\$$absVal', paperSize.maxChars)}\n');
      _writeText('${_formatTwoColumns('TOTAL EFECTIVO:', '\$${effectiveTotal.toStringAsFixed(2)}', paperSize.maxChars)}\n');
    }

    final totalValStr = '\$${effectiveTotal.toStringAsFixed(2)}';
    final doubleSizeCols = paperSize.maxChars ~/ 2;
    final bool fitsDoubleSize = ('TOTAL A PAGAR: '.length + totalValStr.length) <= doubleSizeCols;

    _buffer.add(_boldOn);
    if (fitsDoubleSize) {
      _buffer.add(_doubleSize);
      _writeText('${_formatTwoColumns('TOTAL A PAGAR:', totalValStr, doubleSizeCols)}\n');
    } else {
      _buffer.add(_doubleHeight);
      _writeText('${_formatTwoColumns('TOTAL A PAGAR:', totalValStr, paperSize.maxChars)}\n');
    }
    _buffer.add(_normalSize);
    _buffer.add(_boldOff);

    // Importe con letra
    if (data.mostrarTotalLetra) {
      _buffer.add(_alignLeft);
      for (final line in wrapText('(${numeroALetras(effectiveTotal)})', paperSize.maxChars)) {
        _writeText('$line\n');
      }
    }

    _writeDivider('-');

    // 7. Formas de Pago, Recibido y Cambio
    _buffer.add(_alignLeft);
    for (final p in data.pagos) {
      final label = 'Forma de pago: ${p.metodo.toUpperCase()}';
      _writeText('${_formatTwoColumns(label, '\$${p.monto.toStringAsFixed(2)}', paperSize.maxChars)}\n');
    }
    final double? efectivoRecibido = _resolveMontoRecibido(data, effectiveTotal);
    if (efectivoRecibido != null && efectivoRecibido > 0) {
      _writeText('${_formatTwoColumns('RECIBIDO:', '\$${efectivoRecibido.toStringAsFixed(2)}', paperSize.maxChars)}\n');
    }
    if (data.cambio > 0) {
      _buffer.add(_boldOn);
      _writeText('${_formatTwoColumns('CAMBIO ENTREGADO:', '\$${data.cambio.toStringAsFixed(2)}', paperSize.maxChars)}\n');
      _buffer.add(_boldOff);
    }

    // 7.1 Notas / Observaciones de la Venta
    if (data.notasTicket != null && data.notasTicket!.trim().isNotEmpty) {
      _writeDivider('-');
      _buffer.add(_alignLeft);
      _buffer.add(_boldOn);
      _writeText('--- NOTAS DE LA VENTA ---\n');
      _buffer.add(_boldOff);
      for (final line in wrapText(data.notasTicket!.trim(), paperSize.maxChars)) {
        _writeText('$line\n');
      }
    }

    _writeDivider('=');

    // 8. Leyendas Comerciales y Validación
    _buffer.add(_alignCenter);
    if (data.garantia != null && data.garantia!.isNotEmpty) {
      for (final line in wrapText(data.garantia!, paperSize.maxChars)) {
        _writeText('$line\n');
      }
      _writeText('\n');
    }
    if (data.piePagina.isNotEmpty) {
      for (final line in wrapText(data.piePagina, paperSize.maxChars)) {
        _writeText('$line\n');
      }
      _writeText('\n');
    }

    // 9. Código de Barras Folio (GS k)
    if (data.mostrarCodigoBarras) {
      _writeBarcode(data.folio);
      _writeText('\n* ${data.folio} *\n\n\n\n');
    } else {
      _writeText('\n* ${data.folio} *\n\n\n');
    }

    // 10. Corte de Papel
    _buffer.add(_cutPaper);

    return _buffer.toBytes();
  }

  static double _resolveEffectiveTotal(TicketPrintData data) {
    if (data.total > 0) return data.total;
    if (data.items.isNotEmpty) {
      final sumFromSub = data.subtotal - data.descuentoTotal + data.ajusteRedondeo;
      if (sumFromSub > 0) {
        return double.parse(sumFromSub.toStringAsFixed(2));
      }
      final sumLines = data.items.fold<double>(0.0, (acc, it) => acc + it.totalLinea);
      return double.parse((sumLines - data.descuentoTotal + data.ajusteRedondeo).toStringAsFixed(2));
    }
    return 0.0;
  }

  static double? _resolveMontoRecibido(TicketPrintData data, double effectiveTotal) {
    if (data.montoRecibido != null && data.montoRecibido! > 0) {
      return data.montoRecibido;
    }
    if (data.cambio > 0) {
      return double.parse((effectiveTotal + data.cambio).toStringAsFixed(2));
    }
    return null;
  }

  static String _resolveItemSku(SaleDetailItem item) {
    if (item.sku != null && item.sku!.trim().isNotEmpty) {
      return item.sku!.trim();
    }
    if (item.productoId.isNotEmpty &&
        item.productoId != 'ART-COMUN' &&
        !item.productoId.startsWith('SRV-TEMP-')) {
      return item.productoId;
    }
    return '';
  }

  static List<String> wrapText(String text, int maxWidth) {
    if (text.isEmpty) return [];
    final safeMax = maxWidth < 8 ? 8 : maxWidth;
    final List<String> lines = [];
    final rawLines = text.split('\n');
    for (final raw in rawLines) {
      if (raw.length <= safeMax) {
        lines.add(raw);
        continue;
      }
      final words = raw.split(' ');
      String current = '';
      for (final w in words) {
        if (w.length > safeMax) {
          if (current.isNotEmpty) {
            lines.add(current);
            current = '';
          }
          for (int i = 0; i < w.length; i += safeMax) {
            final end = (i + safeMax > w.length) ? w.length : i + safeMax;
            lines.add(w.substring(i, end));
          }
          continue;
        }
        if (current.isEmpty) {
          current = w;
        } else if (current.length + 1 + w.length <= safeMax) {
          current += ' $w';
        } else {
          lines.add(current);
          current = w;
        }
      }
      if (current.isNotEmpty) {
        lines.add(current);
      }
    }
    return lines;
  }

  void _writeBarcode(String text) {
    final clean = text.replaceAll(RegExp(r'[^A-Za-z0-9\-]'), '').toUpperCase();
    if (clean.isEmpty) return;
    final bytes = encodeText(clean, EscPosCodePage.ascii);
    _buffer.add([0x1D, 0x6B, 0x04]); // GS k 4 (Code 39)
    _buffer.add(bytes);
    _buffer.add([0x00]); // Null terminator
  }

  void _writeText(String text) {
    _buffer.add(encodeText(text, _activeCodePage));
  }

  void _writeDivider(String char) {
    _buffer.add(_alignCenter);
    _writeText(char * paperSize.maxChars + '\n');
  }

  String _formatTwoColumns(String left, String right, int width) {
    final totalLen = left.length + right.length;
    if (totalLen >= width) {
      return '$left $right';
    }
    final spaces = width - totalLen;
    return '$left${' ' * spaces}$right';
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $h:$min';
  }

  /// Genera representación de texto plano (con acentos íntegros) para previsualización
  /// térmica en pantalla y copia al portapapeles.
  String buildPlainText(TicketPrintData data) {
    final sb = StringBuffer();
    final width = paperSize.maxChars;
    final double effectiveTotal = _resolveEffectiveTotal(data);

    void addCentered(String text) {
      for (final line in wrapText(text, width)) {
        if (line.length >= width) {
          sb.writeln(line);
        } else {
          final pad = (width - line.length) ~/ 2;
          sb.writeln('${' ' * pad}$line');
        }
      }
    }

    if (data.mostrarNombre) {
      addCentered(data.negocioNombre);
      if (data.negocioLeyenda != null && data.negocioLeyenda!.isNotEmpty) {
        addCentered(data.negocioLeyenda!);
      }
    }

    if (data.mostrarContacto) {
      if (data.direccion != null && data.direccion!.isNotEmpty) addCentered(data.direccion!);
      if (data.rfc != null && data.rfc!.isNotEmpty) addCentered('RFC: ${data.rfc}');
      if (data.telefono != null && data.telefono!.isNotEmpty) addCentered('TEL: ${data.telefono}');
    }

    if (data.esCopia) {
      final copyHeader = (data.mensajeSuperior != null &&
              data.mensajeSuperior!.toUpperCase().contains('COPIA'))
          ? data.mensajeSuperior!
          : '*** COPIA DE COMPROBANTE ***';
      addCentered(copyHeader);
    } else if (data.mensajeSuperior != null && data.mensajeSuperior!.isNotEmpty) {
      addCentered(data.mensajeSuperior!);
    }

    sb.writeln('=' * width);

    if (data.mostrarFolioFecha) {
      final folioLine = 'FOLIO: ${data.folio}';
      final dateStr = _formatDate(data.fecha);
      if (folioLine.length + 1 + dateStr.length <= width) {
        sb.writeln(_formatTwoColumns(folioLine, dateStr, width));
      } else {
        sb.writeln(folioLine);
        sb.writeln('FECHA: $dateStr');
      }
    }
    if (data.mostrarCliente) {
      for (final line in wrapText('CLIENTE: ${data.clienteNombre}', width)) {
        sb.writeln(line);
      }
    }
    if (data.mostrarCajero) {
      for (final line in wrapText('CAJERO: ${data.cajero} | TURNO: ${data.turnoId.safePrefix(8)}', width)) {
        sb.writeln(line);
      }
    }
    sb.writeln('-' * width);

    sb.writeln(_formatTwoColumns('CANT  DESCRIPCIÓN', 'TOTAL', width));
    sb.writeln('-' * width);

    for (final item in data.items) {
      final bool isGranel = (item.cantidad % 1 != 0);
      final String qtyStr = item.cantidad.toStringAsFixed(isGranel ? 3 : 0);
      final String rawSku = _resolveItemSku(item);
      final String skuPrefix = rawSku.isNotEmpty ? '[$rawSku] ' : '';
      final String itemLabel = item.nombre.trim().isNotEmpty ? item.nombre.trim() : item.descripcion.trim();

      for (final wrappedLine in wrapText('$skuPrefix$itemLabel', width)) {
        sb.writeln(wrappedLine);
      }
      sb.writeln(
        _formatTwoColumns(
          '  $qtyStr x \$${item.precioHistorico.toStringAsFixed(2)}',
          '\$${item.totalLinea.toStringAsFixed(2)}',
          width,
        ),
      );
      if (item.etiquetaPrecio.isNotEmpty && item.etiquetaPrecio != 'Público') {
        sb.writeln('  [Nivel: ${item.etiquetaPrecio}]');
      }
      if (data.mostrarDescuentosRedondeo && item.descuentoLinea > 0) {
        sb.writeln(_formatTwoColumns('  (Desc.)', '-\$${item.descuentoLinea.toStringAsFixed(2)}', width));
      }
    }

    sb.writeln('-' * width);
    sb.writeln(_formatTwoColumns('SUBTOTAL:', '\$${data.subtotal.toStringAsFixed(2)}', width));
    if (data.mostrarDescuentosRedondeo && data.descuentoTotal > 0) {
      sb.writeln(_formatTwoColumns('DESCUENTO:', '-\$${data.descuentoTotal.toStringAsFixed(2)}', width));
    }
    if (data.mostrarDescuentosRedondeo && data.ajusteRedondeo != 0.0) {
      final sign = data.ajusteRedondeo < 0 ? '-' : '+';
      sb.writeln(_formatTwoColumns('REDONDEO:', '$sign\$${data.ajusteRedondeo.abs().toStringAsFixed(2)}', width));
    }
    sb.writeln(_formatTwoColumns('TOTAL A PAGAR:', '\$${effectiveTotal.toStringAsFixed(2)}', width));
    if (data.mostrarTotalLetra) {
      for (final line in wrapText('(${numeroALetras(effectiveTotal)})', width)) {
        sb.writeln(line);
      }
    }
    sb.writeln('=' * width);

    for (final p in data.pagos) {
      sb.writeln(_formatTwoColumns('Forma de pago: ${p.metodo.toUpperCase()}', '\$${p.monto.toStringAsFixed(2)}', width));
    }
    final double? efectivoRecibido = _resolveMontoRecibido(data, effectiveTotal);
    if (efectivoRecibido != null && efectivoRecibido > 0) {
      sb.writeln(_formatTwoColumns('RECIBIDO:', '\$${efectivoRecibido.toStringAsFixed(2)}', width));
    }
    if (data.cambio > 0) {
      sb.writeln(_formatTwoColumns('CAMBIO ENTREGADO:', '\$${data.cambio.toStringAsFixed(2)}', width));
    }
    if (data.notasTicket != null && data.notasTicket!.trim().isNotEmpty) {
      sb.writeln('-' * width);
      sb.writeln('--- NOTAS DE LA VENTA ---');
      for (final line in wrapText(data.notasTicket!.trim(), width)) {
        sb.writeln(line);
      }
    }
    sb.writeln('=' * width);
    if (data.garantia != null && data.garantia!.isNotEmpty) {
      addCentered(data.garantia!);
    }
    if (data.piePagina.isNotEmpty) {
      addCentered(data.piePagina);
    }
    sb.writeln('');
    if (data.mostrarCodigoBarras) {
      addCentered('|| |||||| | |||||||| |||||');
    }
    addCentered('* ${data.folio} *');

    return sb.toString();
  }
}

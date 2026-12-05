import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config_service.dart';
import '../../core/utils/responsive_layout.dart';
import '../local/business_config.dart';
import 'esc_pos_ticket_builder.dart';
import '../local/models.dart';

enum PrinterConnectionType {
  windowsSpooler, // Impresora térmica USB instalada en Windows vía Backend Local
  network,        // Impresora de Red Ethernet/Wi-Fi (Socket RAW TCP)
  systemDialog,   // Vista previa térmica / Diálogo del navegador
  disabled,       // Deshabilitada
}

class PrinterConfig {
  final PrinterConnectionType type;
  final String printerName; // Nombre de impresora en Windows (ej: POS-80, EPSON TM-T20)
  final String address;     // IP de impresora de red (ej: 192.168.1.200)
  final int port;           // Puerto de red (por defecto 9100)
  final String backendUrl;  // URL del backend local (por defecto http://127.0.0.1:8080)
  final PaperSize paperSize;

  const PrinterConfig({
    this.type = PrinterConnectionType.windowsSpooler,
    this.printerName = '',
    this.address = '192.168.1.200',
    this.port = 9100,
    this.backendUrl = 'http://127.0.0.1:8080',
    this.paperSize = PaperSize.mm80,
  });

  PrinterConfig copyWith({
    PrinterConnectionType? type,
    String? printerName,
    String? address,
    int? port,
    String? backendUrl,
    PaperSize? paperSize,
  }) {
    return PrinterConfig(
      type: type ?? this.type,
      printerName: printerName ?? this.printerName,
      address: address ?? this.address,
      port: port ?? this.port,
      backendUrl: backendUrl ?? this.backendUrl,
      paperSize: paperSize ?? this.paperSize,
    );
  }
}

class PrintResult {
  final bool success;
  final String message;
  final String? plainTextTicket;

  const PrintResult({
    required this.success,
    required this.message,
    this.plainTextTicket,
  });
}

class PrinterService {
  PrinterConfig _config;
  late EscPosTicketBuilder _builder;

  PrinterConfig get config => _config;

  /// Retorna la URL del backend efectiva conectada a ApiConfigService
  String get effectiveBackendUrl =>
      (_config.backendUrl.isNotEmpty && _config.backendUrl != 'http://127.0.0.1:8080')
          ? _config.backendUrl
          : ApiConfigService.instance.baseUrl;

  void updateBackendUrl(String newUrl) {
    _config = _config.copyWith(backendUrl: newUrl);
  }

  PrinterService({PrinterConfig? config})
      : _config = config ?? const PrinterConfig() {
    _builder = EscPosTicketBuilder(paperSize: _config.paperSize);
    _loadFromPreferences();
  }

  Future<void> _loadFromPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final typeStr = prefs.getString('pos_printer_type') ?? 'windowsSpooler';
      final name = prefs.getString('pos_printer_name') ?? '';
      final address = prefs.getString('pos_printer_address') ?? '192.168.1.200';
      final port = prefs.getInt('pos_printer_port') ?? 9100;
      final paperStr = prefs.getString('pos_printer_paper') ?? 'mm80';

      PrinterConnectionType connType;
      switch (typeStr) {
        case 'network':
          connType = PrinterConnectionType.network;
          break;
        case 'systemDialog':
          connType = PrinterConnectionType.systemDialog;
          break;
        case 'disabled':
          connType = PrinterConnectionType.disabled;
          break;
        case 'windowsSpooler':
        default:
          connType = PrinterConnectionType.windowsSpooler;
          break;
      }

      _config = _config.copyWith(
        type: connType,
        printerName: name,
        address: address,
        port: port,
        paperSize: paperStr == 'mm58' ? PaperSize.mm58 : PaperSize.mm80,
      );
      _builder = EscPosTicketBuilder(paperSize: _config.paperSize);
    } catch (e) {
      debugPrint('[PRINTER_PREFS] Error cargando preferencias de impresora: $e');
    }
  }

  Future<void> saveConfig(PrinterConfig newConfig) async {
    _config = newConfig;
    _builder = EscPosTicketBuilder(paperSize: _config.paperSize);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pos_printer_type', _config.type.name);
      await prefs.setString('pos_printer_name', _config.printerName);
      await prefs.setString('pos_printer_address', _config.address);
      await prefs.setInt('pos_printer_port', _config.port);
      await prefs.setString('pos_printer_paper', _config.paperSize.name);
    } catch (e) {
      debugPrint('[PRINTER_PREFS] Error persistiendo configuración: $e');
    }
  }

  /// Consulta la lista de impresoras físicas de Windows a través del puente Go local
  Future<List<String>> fetchInstalledPrinters() async {
    try {
      final uri = Uri.parse('$effectiveBackendUrl/api/v1/printers');
      final resp = await http.get(uri).timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map && data['printers'] is List) {
          return List<String>.from(data['printers']);
        }
      }
    } catch (e) {
      debugPrint('[PRINTER_API] Backend no disponible para listar impresoras: $e');
    }
    return [];
  }

  /// Despacha la impresión física de un ticket de venta
  Future<PrintResult> printSaleTicketAsync(
    TicketPrintData ticketData, {
    bool openCashDrawer = false,
  }) async {
    // Sincronizar siempre el ancho de papel con la Fuente Única de Verdad (BusinessConfig)
    final PaperSize activePaperSize =
        BusinessConfig.current.ticketAnchoPapel == '58mm' ? PaperSize.mm58 : PaperSize.mm80;
    if (_builder.paperSize != activePaperSize) {
      _builder = EscPosTicketBuilder(paperSize: activePaperSize);
    }

    final plainText = _builder.buildPlainText(ticketData);

    if (_config.type == PrinterConnectionType.disabled) {
      return PrintResult(
        success: false,
        message: 'Impresora deshabilitada',
        plainTextTicket: plainText,
      );
    }

    if (_config.type == PrinterConnectionType.systemDialog) {
      return PrintResult(
        success: true,
        message: 'Vista previa lista',
        plainTextTicket: plainText,
      );
    }

    // Impresión física vía Backend en Go
    try {
      final bytes = _builder.buildTicket(ticketData, openCashDrawer: openCashDrawer);
      final rawBase64 = base64Encode(bytes);

      final payload = {
        'printer_type': _config.type == PrinterConnectionType.windowsSpooler ? 'windows_spooler' : 'network',
        'printer_name': _config.printerName,
        'address': _config.address,
        'port': _config.port,
        'raw_bytes_base64': rawBase64,
        'plain_text': plainText,
      };

      final uri = Uri.parse('$effectiveBackendUrl/api/v1/print');
      final resp = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 6));

      if (resp.statusCode == 200) {
        final target = _config.type == PrinterConnectionType.windowsSpooler
            ? _config.printerName
            : '${_config.address}:${_config.port}';
        return PrintResult(
          success: true,
          message: 'Ticket enviado a $target',
          plainTextTicket: plainText,
        );
      } else {
        final errBody = jsonDecode(resp.body);
        final msg = errBody['message'] ?? 'Impresora desconectada';
        return PrintResult(
          success: false,
          message: 'Impresora desconectada ($msg)',
          plainTextTicket: plainText,
        );
      }
    } catch (e) {
      return PrintResult(
        success: false,
        message: 'Impresora desconectada',
        plainTextTicket: plainText,
      );
    }
  }

  /// Consulta el puente local en Go para listar impresoras instaladas en Windows
  Future<List<String>> getDetectedPrinters() async {
    try {
      final res = await http.get(Uri.parse('$effectiveBackendUrl/api/v1/printers')).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final list = (data['printers'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
        return list;
      }
    } catch (e) {
      debugPrint('[PrinterService] Error consultando /api/v1/printers: $e');
    }
    return [];
  }

  /// Consulta el inventario de hardware POS (impresoras y puertos serie)
  Future<Map<String, dynamic>> getDetectedDevices() async {
    try {
      final res = await http.get(Uri.parse('$effectiveBackendUrl/api/v1/devices')).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[PrinterService] Error consultando /api/v1/devices: $e');
    }
    return {'success': false, 'printers': <String>[], 'serial_ports': <String>[]};
  }

  /// Imprime una página de prueba con los datos reales configurados del negocio
  Future<PrintResult> printTestPage() async {
    final cfg = await BusinessConfig.ensureLoaded();
    final testData = TicketPrintData.fromBusinessConfig(
      config: cfg,
      mensajeSuperiorOverride: cfg.ticketHeader.isNotEmpty
          ? cfg.ticketHeader
          : 'PRUEBA DE IMPRESORA TÉRMICA',
      folio: 'TEST-${DateTime.now().millisecondsSinceEpoch % 10000}',
      fecha: DateTime.now(),
      cajero: 'Administrador',
      turnoId: 'PRUEBA',
      items: [
        SaleDetailItem(
          id: 'test-1',
          productoId: 'LLV-TEST',
          nombre: 'Prueba Llave Térmica ${cfg.ticketAnchoPapel}',
          descripcion: 'Artículo de verificación de formato',
          cantidad: 1.0,
          precioHistorico: 25.0,
          costoHistorico: 10.0,
          descuentoLinea: 0.0,
          totalLinea: 25.0,
        ),
      ],
      subtotal: 25.0,
      descuentoTotal: 0.0,
      total: 25.0,
      pagos: [PaymentMethodBreakdown(metodo: 'Prueba', monto: 25.0)],
      cambio: 0.0,
    );

    return await printSaleTicketAsync(testData, openCashDrawer: false);
  }

  /// Muestra una notificación sutil y discreta del resultado de impresión sin banners intrusivos
  static void showPrintResultFeedback(
    BuildContext context,
    PrintResult res, {
    VoidCallback? onRetry,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    messenger.hideCurrentSnackBar();
    if (res.success) {
      messenger.showSnackBar(
        SnackBar(
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.print_rounded, color: Colors.white, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  res.message,
                  style: const TextStyle(fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF2E7D32),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      return;
    }

    final shortMsg = res.message.toLowerCase().contains('desconect') ||
            res.message.toLowerCase().contains('inalcanzable')
        ? 'Impresora desconectada'
        : res.message;

    messenger.showSnackBar(
      SnackBar(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.print_disabled_outlined, color: Colors.white70, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                shortMsg,
                style: const TextStyle(fontSize: 13, color: Colors.white),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF37474F),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        action: res.plainTextTicket != null
            ? SnackBarAction(
                label: 'Ver ticket',
                textColor: const Color(0xFF81D4FA),
                onPressed: () {
                  showThermalPreviewDialog(
                    context,
                    res.plainTextTicket!,
                    onPrintDirect: onRetry,
                  );
                },
              )
            : null,
      ),
    );
  }

  /// Abre un modal emergente mostrando la vista previa térmica del ticket con opción de imprimir.
  /// Adaptativo a pantallas chicas (vertical/horizontal) sin romper columnas monoespaciadas.
  static void showThermalPreviewDialog(BuildContext context, String plainText, {VoidCallback? onPrintDirect}) {
    showDialog(
      context: context,
      builder: (ctx) {
        final isCompact = ResponsiveLayout.isCompactScreen(ctx);
        final mediaSize = MediaQuery.sizeOf(ctx);
        final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
        final availableHeight = (mediaSize.height - bottomInset).clamp(240.0, 900.0);

        return AlertDialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: isCompact ? 12 : 24,
            vertical: isCompact ? 12 : 24,
          ),
          titlePadding: EdgeInsets.fromLTRB(isCompact ? 14 : 20, isCompact ? 12 : 18, isCompact ? 8 : 16, 8),
          contentPadding: EdgeInsets.fromLTRB(isCompact ? 12 : 20, 4, isCompact ? 12 : 20, 12),
          actionsPadding: EdgeInsets.fromLTRB(12, 0, 12, isCompact ? 10 : 14),
          title: Row(
            children: [
              Icon(Icons.receipt_long, color: const Color(0xFF1F4E79), size: isCompact ? 20 : 24),
              const SizedBox(width: 8),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Vista Previa de Ticket Térmico',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: isCompact ? 14 : 16,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF1F4E79),
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: 'Cerrar',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.pop(ctx),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isCompact ? (mediaSize.width - 48).clamp(260.0, 440.0) : 420.0,
              maxHeight: availableHeight * (isCompact ? 0.68 : 0.74),
            ),
            child: SizedBox(
              width: isCompact ? (mediaSize.width - 48).clamp(260.0, 440.0) : 420.0,
              child: Container(
                padding: EdgeInsets.all(isCompact ? 8 : 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFDE7),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: SingleChildScrollView(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: Text(
                      plainText,
                      softWrap: false,
                      style: TextStyle(
                        fontFamily: 'Courier',
                        fontFamilyFallback: const ['monospace'],
                        fontSize: isCompact ? 11.5 : 12.0,
                        height: 1.3,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          actions: [
            if (!isCompact)
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cerrar'),
              ),
            if (onPrintDirect != null)
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F4E79)),
                icon: const Icon(Icons.print, size: 16, color: Colors.white),
                label: Text(
                  isCompact ? 'Reintentar' : 'Reintentar Impresión',
                  style: const TextStyle(color: Colors.white),
                ),
                onPressed: () {
                  Navigator.pop(ctx);
                  onPrintDirect();
                },
              ),
          ],
        );
      },
    );
  }
}

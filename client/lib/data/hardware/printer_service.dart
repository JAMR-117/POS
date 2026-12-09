import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config_service.dart';
import '../../core/utils/responsive_layout.dart';
import '../local/business_config.dart';
import 'esc_pos_ticket_builder.dart';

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
  final bool offline;

  const PrintResult({
    required this.success,
    required this.message,
    this.plainTextTicket,
    this.offline = false,
  });
}

/// Representa únicamente el último ticket fallido por impresora desconectada.
class PendingPrintJob {
  final TicketPrintData ticketData;
  final bool openCashDrawer;
  final DateTime failedAt;

  const PendingPrintJob({
    required this.ticketData,
    required this.openCashDrawer,
    required this.failedAt,
  });
}

class PrinterService {
  PrinterConfig _config;
  late EscPosTicketBuilder _builder;
  final http.Client? _injectedHttpClient;
  final Duration reconnectPollInterval;

  PendingPrintJob? _pendingLastFailedTicket;
  Timer? _reconnectTimer;
  bool _isFlushingPending = false;

  PrinterConfig get config => _config;
  bool get hasPendingTicket => _pendingLastFailedTicket != null;
  TicketPrintData? get pendingTicketData => _pendingLastFailedTicket?.ticketData;

  /// Retorna la URL del backend efectiva conectada a ApiConfigService
  String get effectiveBackendUrl =>
      (_config.backendUrl.isNotEmpty && _config.backendUrl != 'http://127.0.0.1:8080')
          ? _config.backendUrl
          : ApiConfigService.instance.baseUrl;

  void updateBackendUrl(String newUrl) {
    _config = _config.copyWith(backendUrl: newUrl);
  }

  PrinterService({
    PrinterConfig? config,
    http.Client? httpClient,
    this.reconnectPollInterval = const Duration(seconds: 5),
  })  : _config = config ?? const PrinterConfig(),
        _injectedHttpClient = httpClient {
    _builder = EscPosTicketBuilder(paperSize: _config.paperSize);
    _loadFromPreferences();
  }

  void dispose() {
    _stopReconnectMonitor();
  }

  void _stopReconnectMonitor() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  void _ensureReconnectMonitor() {
    if (_pendingLastFailedTicket == null) {
      _stopReconnectMonitor();
      return;
    }
    if (_reconnectTimer != null && _reconnectTimer!.isActive) return;
    _reconnectTimer = Timer.periodic(reconnectPollInterval, (_) {
      checkReconnectAndPrintLastPending();
    });
  }

  void _storeOnlyLastFailedTicket(TicketPrintData ticketData, bool openCashDrawer) {
    // Regla estricta: sobrescribe cualquier ticket fallido previo; nunca acumular cola.
    _pendingLastFailedTicket = PendingPrintJob(
      ticketData: ticketData,
      openCashDrawer: openCashDrawer,
      failedAt: DateTime.now(),
    );
    _ensureReconnectMonitor();
  }

  void clearPendingTicket() {
    _pendingLastFailedTicket = null;
    _stopReconnectMonitor();
  }

  Future<http.Response> _httpGet(Uri uri, Duration timeout) {
    final client = _injectedHttpClient;
    if (client != null) {
      return client.get(uri).timeout(timeout);
    }
    return http.get(uri).timeout(timeout);
  }

  Future<http.Response> _httpPost(
    Uri uri, {
    required Map<String, String> headers,
    required Object body,
    required Duration timeout,
  }) {
    final client = _injectedHttpClient;
    if (client != null) {
      return client.post(uri, headers: headers, body: body).timeout(timeout);
    }
    return http.post(uri, headers: headers, body: body).timeout(timeout);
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

  /// Consulta el estado real en línea de la impresora en el backend Go sin encolar trabajos.
  Future<bool> isPrinterOnline() async {
    if (_config.type == PrinterConnectionType.disabled) return false;
    if (_config.type == PrinterConnectionType.systemDialog) return true;

    try {
      final typeParam =
          _config.type == PrinterConnectionType.windowsSpooler ? 'windows_spooler' : 'network';
      final uri = Uri.parse('$effectiveBackendUrl/api/v1/printer/status').replace(
        queryParameters: {
          'type': typeParam,
          'name': _config.printerName,
          'address': _config.address,
          'port': _config.port.toString(),
        },
      );
      final resp = await _httpGet(uri, const Duration(seconds: 3));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is Map && data['online'] == true) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Verifica si la impresora se reconectó; si es así, imprime ÚNICAMENTE el último ticket
  /// pendiente guardado y limpia el estado pendiente.
  Future<PrintResult?> checkReconnectAndPrintLastPending() async {
    if (_isFlushingPending) return null;
    final pending = _pendingLastFailedTicket;
    if (pending == null) {
      _stopReconnectMonitor();
      return null;
    }

    _isFlushingPending = true;
    try {
      final online = await isPrinterOnline();
      if (!online) return null;

      // Extraer y limpiar antes de enviar para evitar reimpresiones concurrentes
      final jobToPrint = _pendingLastFailedTicket;
      if (jobToPrint == null) {
        _stopReconnectMonitor();
        return null;
      }
      _pendingLastFailedTicket = null;
      _stopReconnectMonitor();

      final result = await _sendTicketToBackend(
        jobToPrint.ticketData,
        openCashDrawer: jobToPrint.openCashDrawer,
        skipOnlinePrecheck: true,
      );

      if (!result.success && result.offline && _pendingLastFailedTicket == null) {
        // Si volvió a desconectarse a mitad del envío y no llegó otro ticket más nuevo, reponer solo este
        _storeOnlyLastFailedTicket(jobToPrint.ticketData, jobToPrint.openCashDrawer);
      }
      return result;
    } finally {
      _isFlushingPending = false;
    }
  }

  /// Despacha la impresión física de un ticket de venta.
  /// - Si la impresora está desconectada, NO envía el trabajo al spooler del SO.
  /// - Guarda únicamente el último ticket fallido (sobrescribiendo anteriores) para imprimirlo al reconectar.
  Future<PrintResult> printSaleTicketAsync(
    TicketPrintData ticketData, {
    bool openCashDrawer = false,
  }) async {
    final result = await _sendTicketToBackend(
      ticketData,
      openCashDrawer: openCashDrawer,
      skipOnlinePrecheck: false,
    );

    if (result.success) {
      // Impresión directa exitosa: no dejar tickets viejos pendientes
      clearPendingTicket();
    } else if (result.offline) {
      _storeOnlyLastFailedTicket(ticketData, openCashDrawer);
    }

    return result;
  }

  Future<PrintResult> _sendTicketToBackend(
    TicketPrintData ticketData, {
    required bool openCashDrawer,
    required bool skipOnlinePrecheck,
  }) async {
    // Sincronizar siempre el ancho de papel y tabla de códigos ESC/POS con BusinessConfig
    final PaperSize activePaperSize =
        BusinessConfig.current.ticketAnchoPapel == '58mm' ? PaperSize.mm58 : PaperSize.mm80;
    final EscPosCodePage activeCodePage = EscPosCodePage.fromKey(
      ticketData.codePage ?? BusinessConfig.current.ticketCodePage,
    );
    if (_builder.paperSize != activePaperSize || _builder.codePage != activeCodePage) {
      _builder = EscPosTicketBuilder(
        paperSize: activePaperSize,
        codePage: activeCodePage,
      );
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

    // Regla anti-acumulación: comprobar estado online ANTES de enviar al spooler del SO
    if (!skipOnlinePrecheck) {
      final online = await isPrinterOnline();
      if (!online) {
        return PrintResult(
          success: false,
          offline: true,
          message: 'Impresora desconectada (se guardó solo el último ticket pendiente)',
          plainTextTicket: plainText,
        );
      }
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
      final resp = await _httpPost(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
        timeout: const Duration(seconds: 6),
      );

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
        bool isOffline = resp.statusCode == 503;
        String msg = 'Impresora desconectada';
        try {
          final errBody = jsonDecode(resp.body);
          if (errBody is Map) {
            if (errBody['offline'] == true) isOffline = true;
            if (errBody['message'] != null) msg = errBody['message'].toString();
          }
        } catch (_) {}
        return PrintResult(
          success: false,
          offline: isOffline,
          message: 'Impresora desconectada ($msg)',
          plainTextTicket: plainText,
        );
      }
    } catch (e) {
      return PrintResult(
        success: false,
        offline: true,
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
      final res = await _httpGet(Uri.parse('$effectiveBackendUrl/api/v1/devices'), const Duration(seconds: 4));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[PrinterService] Error consultando /api/v1/devices: $e');
    }
    return {'success': false, 'printers': <String>[], 'serial_ports': <String>[]};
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
                        fontFamily: BusinessConfig.current.ticketFontFamily == 'Consola'
                            ? 'Consolas'
                            : 'Courier',
                        fontFamilyFallback: const ['monospace'],
                        fontSize: _previewFontSize(isCompact),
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
            TextButton.icon(
              icon: const Icon(Icons.copy, size: 16),
              label: const Text('Copiar'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: plainText));
                if (ctx.mounted) {
                  ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                    const SnackBar(
                      content: Text('Ticket copiado al portapapeles'),
                      backgroundColor: Color(0xFF2E7D32),
                      duration: Duration(seconds: 2),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
            ),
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

  static double _previewFontSize(bool isCompact) {
    final sizeCfg = BusinessConfig.current.ticketFontSize;
    switch (sizeCfg) {
      case 'Pequeña':
        return isCompact ? 10.5 : 11.0;
      case 'Mediana':
        return isCompact ? 12.0 : 12.8;
      case 'Grande':
        return isCompact ? 12.5 : 13.5;
      case 'Normal':
      default:
        return isCompact ? 11.5 : 12.0;
    }
  }
}

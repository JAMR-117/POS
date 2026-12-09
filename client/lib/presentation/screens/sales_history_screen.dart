import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/utils/responsive_layout.dart';
import '../../data/hardware/esc_pos_ticket_builder.dart';
import '../../data/hardware/printer_service.dart';
import '../../data/local/business_config.dart';
import '../../data/local/models.dart';
import '../../data/repositories/sales_repository.dart';
import '../controllers/auth_controller.dart';
import '../widgets/admin_auth_dialog.dart';

enum DateFilterPeriod {
  today,
  yesterday,
  last7Days,
  thisMonth,
  custom,
  all,
}

enum AuditMovementType {
  venta,
  ventaCancelada,
  entradaCaja,
  salidaCaja,
  abonoCredito,
}

class AuditMovementItem {
  final String id;
  final DateTime fecha;
  final AuditMovementType tipo;
  final String titulo;
  final String concepto;
  final double monto;
  final String? usuario;
  final String? metodoPago;

  const AuditMovementItem({
    required this.id,
    required this.fecha,
    required this.tipo,
    required this.titulo,
    required this.concepto,
    required this.monto,
    this.usuario,
    this.metodoPago,
  });

  bool get esEntrada =>
      tipo == AuditMovementType.venta ||
      tipo == AuditMovementType.entradaCaja ||
      tipo == AuditMovementType.abonoCredito;
}

/// Centro de Auditoría Integral y Gestión Histórica del POS.
/// Incluye 4 Vistas:
/// 1. Timeline unificado de Todos los Movimientos
/// 2. Ventas y Tickets (Master-Detail con reimpresión, cancelación y devolución)
/// 3. Movimientos de Inventario (Entradas, salidas, mermas, ajustes)
/// 4. Flujo de Efectivo y Abonos de Crédito
class SalesHistoryScreen extends StatefulWidget {
  final AuthController authController;
  final PrinterService? printerService;
  final String? activeShiftId;
  final bool showAppBar;
  final SalesRepository? salesRepository;
  final bool isActive;
  final Listenable? refreshListenable;

  const SalesHistoryScreen({
    super.key,
    required this.authController,
    this.printerService,
    this.activeShiftId,
    this.showAppBar = true,
    this.salesRepository,
    this.isActive = true,
    this.refreshListenable,
  });

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late final SalesRepository _salesRepo;
  final TextEditingController _searchController = TextEditingController();

  bool _isLoading = true;
  bool _mobileKpisExpanded = true;
  bool _needsRefreshOnActivate = false;
  int _loadSequence = 0;

  // Filtros de Auditoría
  DateFilterPeriod _selectedPeriod = DateFilterPeriod.today;
  String _selectedStatus = 'todos'; // 'todos' | 'completado' | 'cancelado'

  // Rango personalizado (Fecha Inicio y Fecha Fin)
  DateTime? _customStartDate;
  DateTime? _customEndDate;

  // Datos
  List<SaleRecord> _sales = [];
  List<Map<String, dynamic>> _inventoryMovements = [];
  List<Map<String, dynamic>> _cashMovements = [];
  List<Map<String, dynamic>> _creditPayments = [];
  List<AuditMovementItem> _timeline = [];

  // Master-Detail Inspector de Ventas
  SaleRecord? _selectedSale;
  List<SaleDetailItem> _selectedDetails = [];
  bool _isLoadingDetails = false;

  @override
  void initState() {
    super.initState();
    _salesRepo = widget.salesRepository ?? SalesRepository();
    _tabController = TabController(length: 4, vsync: this);
    SalesRepository.historyRevision.addListener(_handleExternalHistoryChange);
    widget.refreshListenable?.addListener(_handleExternalHistoryChange);
    _loadAllAuditData();
  }

  @override
  void didUpdateWidget(covariant SalesHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshListenable != widget.refreshListenable) {
      oldWidget.refreshListenable?.removeListener(_handleExternalHistoryChange);
      widget.refreshListenable?.addListener(_handleExternalHistoryChange);
    }
    final becameActive = widget.isActive && !oldWidget.isActive;
    final shiftChangedWhileActive = widget.isActive && widget.activeShiftId != oldWidget.activeShiftId;
    if (becameActive || shiftChangedWhileActive || (widget.isActive && _needsRefreshOnActivate)) {
      _needsRefreshOnActivate = false;
      _loadAllAuditData();
    }
  }

  @override
  void dispose() {
    SalesRepository.historyRevision.removeListener(_handleExternalHistoryChange);
    widget.refreshListenable?.removeListener(_handleExternalHistoryChange);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _handleExternalHistoryChange() {
    if (!mounted) return;
    if (widget.isActive) {
      _needsRefreshOnActivate = false;
      _loadAllAuditData();
    } else {
      _needsRefreshOnActivate = true;
    }
  }

  (DateTime?, DateTime?) _calculateDateBounds() {
    final now = DateTime.now();

    switch (_selectedPeriod) {
      case DateFilterPeriod.all:
        return (null, null);
      case DateFilterPeriod.today:
        return (
          DateTime(now.year, now.month, now.day, 0, 0, 0),
          DateTime(now.year, now.month, now.day, 23, 59, 59, 999),
        );
      case DateFilterPeriod.yesterday:
        final yest = now.subtract(const Duration(days: 1));
        return (
          DateTime(yest.year, yest.month, yest.day, 0, 0, 0),
          DateTime(yest.year, yest.month, yest.day, 23, 59, 59, 999),
        );
      case DateFilterPeriod.last7Days:
        final start = now.subtract(const Duration(days: 6));
        return (
          DateTime(start.year, start.month, start.day, 0, 0, 0),
          DateTime(now.year, now.month, now.day, 23, 59, 59, 999),
        );
      case DateFilterPeriod.thisMonth:
        final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);
        return (
          DateTime(now.year, now.month, 1, 0, 0, 0),
          DateTime(now.year, now.month, daysInMonth, 23, 59, 59, 999),
        );
      case DateFilterPeriod.custom:
        final start = _customStartDate ?? DateTime(now.year, now.month, now.day);
        final end = _customEndDate ?? start;
        return (
          DateTime(start.year, start.month, start.day, 0, 0, 0),
          DateTime(end.year, end.month, end.day, 23, 59, 59, 999),
        );
    }
  }

  void _selectToday() {
    setState(() {
      _selectedPeriod = DateFilterPeriod.today;
    });
    _loadAllAuditData();
  }

  void _selectYesterday() {
    setState(() {
      _selectedPeriod = DateFilterPeriod.yesterday;
    });
    _loadAllAuditData();
  }

  void _selectLast7Days() {
    setState(() {
      _selectedPeriod = DateFilterPeriod.last7Days;
    });
    _loadAllAuditData();
  }

  void _selectThisMonth() {
    setState(() {
      _selectedPeriod = DateFilterPeriod.thisMonth;
    });
    _loadAllAuditData();
  }

  void _selectAllHistory() {
    setState(() {
      _selectedPeriod = DateFilterPeriod.all;
    });
    _loadAllAuditData();
  }

  Future<void> _pickCustomDateRange() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final firstDate = DateTime(2020, 1, 1);

    DateTimeRange initialRange;
    if (_customStartDate != null && _customEndDate != null) {
      final safeStart = _customStartDate!.isBefore(firstDate)
          ? firstDate
          : (_customStartDate!.isAfter(today) ? today : _customStartDate!);
      final safeEnd = _customEndDate!.isAfter(today)
          ? today
          : (_customEndDate!.isBefore(safeStart) ? safeStart : _customEndDate!);
      initialRange = DateTimeRange(start: safeStart, end: safeEnd);
    } else {
      final defaultStart = today.subtract(const Duration(days: 6));
      initialRange = DateTimeRange(
        start: defaultStart.isBefore(firstDate) ? firstDate : defaultStart,
        end: today,
      );
    }

    final picked = await showDateRangePicker(
      context: context,
      firstDate: firstDate,
      lastDate: today,
      initialDateRange: initialRange,
      helpText: 'Seleccionar periodo personalizado',
      cancelText: 'Cancelar',
      confirmText: 'Aplicar',
      saveText: 'Aplicar',
      fieldStartLabelText: 'Fecha inicio',
      fieldEndLabelText: 'Fecha fin',
      builder: (context, child) {
        final baseTheme = Theme.of(context);
        return Theme(
          data: baseTheme.copyWith(
            colorScheme: const ColorScheme.light(
              primary: Color(0xFF1F4E79),
              onPrimary: Colors.white,
              secondary: Color(0xFF2B6CB0),
              onSecondary: Colors.white,
              surface: Colors.white,
              onSurface: Color(0xFF1E293B),
            ),
            appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xFF1F4E79),
              foregroundColor: Colors.white,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );

    if (picked == null || !mounted) return;

    setState(() {
      _customStartDate = DateTime(picked.start.year, picked.start.month, picked.start.day);
      _customEndDate = DateTime(picked.end.year, picked.end.month, picked.end.day);
      _selectedPeriod = DateFilterPeriod.custom;
    });
    _loadAllAuditData();
  }

  String _periodButtonLabel(bool isCompact) {
    switch (_selectedPeriod) {
      case DateFilterPeriod.today:
        return 'Periodo: Hoy';
      case DateFilterPeriod.yesterday:
        return 'Periodo: Ayer';
      case DateFilterPeriod.last7Days:
        return isCompact ? 'Periodo: 7 días' : 'Periodo: Últimos 7 días';
      case DateFilterPeriod.thisMonth:
        return isCompact ? 'Periodo: Mes' : 'Periodo: Este Mes';
      case DateFilterPeriod.all:
        return 'Periodo: Todo';
      case DateFilterPeriod.custom:
        final now = DateTime.now();
        final s = _customStartDate ?? now;
        final e = _customEndDate ?? s;
        final sd = s.day.toString().padLeft(2, '0');
        final sm = s.month.toString().padLeft(2, '0');
        final ed = e.day.toString().padLeft(2, '0');
        final em = e.month.toString().padLeft(2, '0');
        if (isCompact) {
          return '$sd/$sm - $ed/$em';
        }
        return '$sd/$sm/${s.year} - $ed/$em/${e.year}';
    }
  }

  Color _statusSemanticColor(String status) {
    switch (status) {
      case 'completado':
        return const Color(0xFF2E7D32);
      case 'cancelado':
        return const Color(0xFFD32F2F);
      case 'todos':
      default:
        return const Color(0xFF1F4E79);
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'completado':
        return 'Completados';
      case 'cancelado':
        return 'Cancelados';
      case 'todos':
      default:
        return 'Todos';
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'completado':
        return Icons.check_circle_outline;
      case 'cancelado':
        return Icons.cancel_outlined;
      case 'todos':
      default:
        return Icons.filter_list;
    }
  }

  Future<void> _loadAllAuditData() async {
    final int seq = ++_loadSequence;
    if (mounted) {
      setState(() => _isLoading = true);
    }
    final (start, end) = _calculateDateBounds();
    final query = _searchController.text.trim();

    try {
      final sales = await _salesRepo.getSalesHistory(
        query: query,
        startDate: start,
        endDate: end,
        estatus: _selectedStatus,
        limit: 300,
      );

      final inv = await _salesRepo.getInventoryMovements(
        startDate: start,
        endDate: end,
        query: query,
        limit: 300,
      );

      final cash = await _salesRepo.getCashMovements(
        startDate: start,
        endDate: end,
        limit: 300,
      );

      final credit = await _salesRepo.getCreditPayments(
        startDate: start,
        endDate: end,
        limit: 300,
      );

      // Compilar Timeline unificado de auditoría
      final List<AuditMovementItem> items = [];

      for (final s in sales) {
        items.add(
          AuditMovementItem(
            id: s.id,
            fecha: s.fechaVentaLocal,
            tipo: s.isCancelado ? AuditMovementType.ventaCancelada : AuditMovementType.venta,
            titulo: 'Ticket: ${s.folioTicket}',
            concepto: s.isCancelado ? 'Venta Cancelada / Reversada' : 'Venta a ${s.clienteNombre}',
            monto: s.total,
            usuario: s.cajero,
            metodoPago: s.primaryPaymentMethod,
          ),
        );
      }

      for (final m in cash) {
        final tipoStr = (m['tipo'] as String? ?? 'entrada').toLowerCase();
        final isEntrada = tipoStr == 'entrada';
        final monto = (m['monto'] as num?)?.toDouble() ?? 0.0;
        final fechaStr = m['fecha'] as String? ?? DateTime.now().toIso8601String();
        final dt = DateTime.tryParse(fechaStr)?.toLocal() ?? DateTime.now();

        items.add(
          AuditMovementItem(
            id: m['id'] as String? ?? 'mov-${dt.millisecondsSinceEpoch}',
            fecha: dt,
            tipo: isEntrada ? AuditMovementType.entradaCaja : AuditMovementType.salidaCaja,
            titulo: isEntrada ? 'Entrada de Efectivo a Caja' : 'Retiro / Gasto de Caja',
            concepto: m['concepto'] as String? ?? 'Sin concepto',
            monto: monto,
            usuario: 'Caja',
            metodoPago: 'Efectivo',
          ),
        );
      }

      for (final ab in credit) {
        final monto = (ab['monto'] as num?)?.toDouble() ?? 0.0;
        final fechaStr = ab['fecha'] as String? ?? DateTime.now().toIso8601String();
        final dt = DateTime.tryParse(fechaStr)?.toLocal() ?? DateTime.now();
        final clienteNom = ab['cliente_nombre'] as String? ?? 'Cliente';

        items.add(
          AuditMovementItem(
            id: ab['id'] as String? ?? 'ab-${dt.millisecondsSinceEpoch}',
            fecha: dt,
            tipo: AuditMovementType.abonoCredito,
            titulo: 'Abono de Crédito Recibido',
            concepto: 'Cobro de saldo a $clienteNom',
            monto: monto,
            usuario: 'Caja',
            metodoPago: 'Efectivo',
          ),
        );
      }

      items.sort((a, b) => b.fecha.compareTo(a.fecha));

      if (!mounted || seq != _loadSequence) return;

      setState(() {
        _sales = sales;
        _inventoryMovements = inv;
        _cashMovements = cash;
        _creditPayments = credit;
        _timeline = items;

        if (_selectedSale != null) {
          final match = _sales.where((s) => s.id == _selectedSale!.id).toList();
          if (match.isNotEmpty) {
            _selectedSale = match.first;
          } else {
            _selectedSale = null;
            _selectedDetails = [];
          }
        }
      });
    } catch (e) {
      if (mounted && seq == _loadSequence) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error cargando auditoría: $e')));
      }
    } finally {
      if (mounted && seq == _loadSequence) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _selectSale(SaleRecord sale) async {
    setState(() {
      _selectedSale = sale;
      _isLoadingDetails = true;
    });

    try {
      final details = await _salesRepo.getSaleDetails(sale.id);
      if (mounted && _selectedSale?.id == sale.id) {
        setState(() {
          _selectedDetails = details;
          _isLoadingDetails = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingDetails = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al cargar partidas del ticket: $e')),
        );
      }
    }
  }

  List<PaymentMethodBreakdown> _extractSalePayments(SaleRecord sale) {
    final List<PaymentMethodBreakdown> parsed = [];
    for (final entry in sale.pagosDesglose) {
      if (entry is Map) {
        final metodo = (entry['metodo'] ?? '').toString().trim();
        final monto = (entry['monto'] as num?)?.toDouble() ?? 0.0;
        if (metodo.isNotEmpty && monto > 0) {
          parsed.add(PaymentMethodBreakdown(metodo: metodo, monto: monto));
        }
      }
    }
    if (parsed.isNotEmpty) return parsed;
    return [PaymentMethodBreakdown(metodo: sale.primaryPaymentMethod, monto: sale.total)];
  }

  Future<void> _reprintTicket(SaleRecord sale, List<SaleDetailItem> details) async {
    if (widget.printerService == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Servicio de impresión no configurado.'), backgroundColor: Colors.orange),
      );
      return;
    }

    final cfg = await BusinessConfig.ensureLoaded();
    final pagos = _extractSalePayments(sale);
    final totalPagado = pagos.fold<double>(0.0, (acc, p) => acc + p.monto);
    final double cambioReal = totalPagado > sale.total
        ? double.parse((totalPagado - sale.total).toStringAsFixed(2))
        : 0.0;

    final ticketData = TicketPrintData.fromBusinessConfig(
      config: cfg,
      esCopia: true,
      mensajeSuperiorOverride: '*** COPIA DE COMPROBANTE ***',
      folio: sale.folioTicket,
      fecha: sale.fechaVentaLocal,
      cajero: sale.cajero.isNotEmpty ? sale.cajero : (widget.authController.currentUser?.nombre ?? 'Cajero'),
      turnoId: sale.corteCajaId.isNotEmpty ? sale.corteCajaId : 'HISTORIAL',
      clienteNombre: sale.clienteNombre,
      items: details,
      subtotal: sale.subtotal,
      descuentoTotal: sale.descuentoTotal,
      total: sale.total,
      ajusteRedondeo: sale.ajusteRedondeo,
      pagos: pagos,
      montoRecibido: totalPagado > 0 ? totalPagado : null,
      cambio: cambioReal,
      notasTicket: sale.notasTicket,
    );

    final res = await widget.printerService!.printSaleTicketAsync(ticketData);
    if (mounted) {
      PrinterService.showPrintResultFeedback(context, res);
    }
  }

  /// Genera texto estructurado del ticket (negocio, folio, fecha, partidas con Clave/SKU + P.U. + total)
  /// y lo copia al portapapeles tanto en móvil como en escritorio.
  Future<void> _copyTicketToClipboard(SaleRecord sale, List<SaleDetailItem> details) async {
    final cfg = await BusinessConfig.ensureLoaded();
    final pagos = _extractSalePayments(sale);
    final totalPagado = pagos.fold<double>(0.0, (acc, p) => acc + p.monto);
    final double cambioReal = totalPagado > sale.total
        ? double.parse((totalPagado - sale.total).toStringAsFixed(2))
        : 0.0;

    final ticketData = TicketPrintData.fromBusinessConfig(
      config: cfg,
      esCopia: false,
      folio: sale.folioTicket,
      fecha: sale.fechaVentaLocal,
      cajero: sale.cajero.isNotEmpty ? sale.cajero : (widget.authController.currentUser?.nombre ?? 'Cajero'),
      turnoId: sale.corteCajaId.isNotEmpty ? sale.corteCajaId : 'HISTORIAL',
      clienteNombre: sale.clienteNombre,
      items: details,
      subtotal: sale.subtotal,
      descuentoTotal: sale.descuentoTotal,
      total: sale.total,
      ajusteRedondeo: sale.ajusteRedondeo,
      pagos: pagos,
      montoRecibido: totalPagado > 0 ? totalPagado : null,
      cambio: cambioReal,
      notasTicket: sale.notasTicket,
    );
    final paperSize = cfg.ticketAnchoPapel == '58mm' ? PaperSize.mm58 : PaperSize.mm80;
    final plainText = EscPosTicketBuilder(
      paperSize: paperSize,
      codePage: EscPosCodePage.fromKey(cfg.ticketCodePage),
    ).buildPlainText(ticketData);
    await Clipboard.setData(ClipboardData(text: plainText));

    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline, color: Colors.white, size: 16),
                SizedBox(width: 8),
                Text('Ticket copiado', style: TextStyle(fontSize: 13)),
              ],
            ),
            backgroundColor: const Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
    }
  }

  /// Ventana emergente de detalle completo del ticket para pantallas chicas/móvil
  Future<void> _showMobileTicketDetailModal(SaleRecord sale) async {
    await _selectSale(sale);
    if (!mounted) return;

    final details = List<SaleDetailItem>.from(_selectedDetails);
    final fmt = DateFormat('dd/MM/yyyy HH:mm:ss');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.84,
          minChildSize: 0.50,
          maxChildSize: 0.96,
          expand: false,
          builder: (_, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Column(
                children: [
                  // Barra de arrastre
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // Cabecera azul marino con Folio, Estado, Menú Desplegable y X
                  Container(
                    color: const Color(0xFF1F4E79),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.receipt_long, color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                sale.folioTicket,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                sale.isCancelado ? 'CANCELADO' : 'COMPLETADO • ${sale.primaryPaymentMethod}',
                                style: TextStyle(
                                  color: sale.isCancelado ? const Color(0xFFFFCDD2) : const Color(0xFFC8E6C9),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          key: const Key('mobile_ticket_actions_menu'),
                          icon: const Icon(Icons.more_vert, color: Colors.white),
                          tooltip: 'Acciones del ticket',
                          onSelected: (action) async {
                            Navigator.of(sheetCtx).pop();
                            if (action == 'reprint') {
                              await _reprintTicket(sale, details);
                            } else if (action == 'copy') {
                              await _copyTicketToClipboard(sale, details);
                            } else if (action == 'refund') {
                              await _openPartialRefundDialog(sale, details);
                            } else if (action == 'cancel') {
                              await _cancelSale(sale, details);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem<String>(
                              value: 'reprint',
                              child: Row(
                                children: [
                                  Icon(Icons.print, size: 18, color: Color(0xFF1F4E79)),
                                  SizedBox(width: 10),
                                  Flexible(child: Text('Reimprimir ticket', overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                            ),
                            const PopupMenuItem<String>(
                              value: 'copy',
                              child: Row(
                                children: [
                                  Icon(Icons.copy, size: 18, color: Color(0xFF00838F)),
                                  SizedBox(width: 10),
                                  Flexible(child: Text('Copiar ticket', overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                            ),
                            if (!sale.isCancelado) ...[
                              const PopupMenuDivider(),
                              const PopupMenuItem<String>(
                                value: 'refund',
                                child: Row(
                                  children: [
                                    Icon(Icons.undo, size: 18, color: Color(0xFFE65100)),
                                    SizedBox(width: 10),
                                    Flexible(child: Text('Devolución / Cambio', overflow: TextOverflow.ellipsis)),
                                  ],
                                ),
                              ),
                              const PopupMenuItem<String>(
                                value: 'cancel',
                                child: Row(
                                  children: [
                                    Icon(Icons.cancel, size: 18, color: Color(0xFFC62828)),
                                    SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        'Cancelar venta',
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white, size: 20),
                          tooltip: 'Cerrar',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                        ),
                      ],
                    ),
                  ),

                  // Contenido desplazable completo
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(14),
                      children: [
                        // Metadatos del ticket
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F7FA),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFCFD8DC)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildMetaLine(Icons.schedule, 'Fecha y hora', fmt.format(sale.fechaVentaLocal)),
                              const SizedBox(height: 6),
                              _buildMetaLine(Icons.person_outline, 'Cliente', sale.clienteNombre),
                              const SizedBox(height: 6),
                              _buildMetaLine(Icons.badge_outlined, 'Cajero', sale.cajero.isNotEmpty ? sale.cajero : 'Caja'),
                              const SizedBox(height: 6),
                              _buildMetaLine(Icons.payments_outlined, 'Método de pago', sale.primaryPaymentMethod),
                              if (sale.notasTicket != null && sale.notasTicket!.trim().isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF9C4),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFFFFF176)),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Icon(Icons.note_alt_outlined, size: 15, color: Color(0xFFF57F17)),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          sale.notasTicket!.trim(),
                                          style: const TextStyle(fontSize: 12, color: Color(0xFF5D4037), fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Barra rápida de 1 toque (Copiar + Reimprimir)
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF00838F),
                                  side: const BorderSide(color: Color(0xFF00838F)),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                ),
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copiar ticket', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                onPressed: () => _copyTicketToClipboard(sale, details),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1F4E79),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                ),
                                icon: const Icon(Icons.print, size: 16),
                                label: const Text('Reimprimir', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                onPressed: () async {
                                  Navigator.of(sheetCtx).pop();
                                  await _reprintTicket(sale, details);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Partidas
                        Text(
                          'Partidas (${details.length})',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF1F4E79)),
                        ),
                        const SizedBox(height: 6),
                        if (details.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('No hay partidas registradas para este ticket.', style: TextStyle(color: Colors.grey))),
                          )
                        else
                          ...details.map((item) {
                            final isGranel = (item.cantidad % 1 != 0);
                            final qtyStr = item.cantidad.toStringAsFixed(isGranel ? 3 : 0);
                            final sku = (item.sku != null && item.sku!.trim().isNotEmpty)
                                ? item.sku!.trim()
                                : (item.productoId != 'ART-COMUN' && !item.productoId.startsWith('SRV-TEMP-')
                                    ? item.productoId
                                    : null);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.grey.shade200),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if (sku != null)
                                          Container(
                                            margin: const EdgeInsets.only(bottom: 3),
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFE8EEF4),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'SKU: $sku',
                                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79)),
                                            ),
                                          ),
                                        Text(
                                          item.nombre,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '$qtyStr x P.U. \$${item.precioHistorico.toStringAsFixed(2)}',
                                          style: const TextStyle(fontSize: 11.5, color: Colors.black54),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '\$${item.totalLinea.toStringAsFixed(2)}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1F4E79)),
                                  ),
                                ],
                              ),
                            );
                          }),

                        const SizedBox(height: 10),
                        // Resumen Financiero
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE3F2FD).withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF90CAF9)),
                          ),
                          child: Column(
                            children: [
                              _buildSummaryRow('Subtotal', '\$${sale.subtotal.toStringAsFixed(2)}'),
                              if (sale.descuentoTotal > 0)
                                _buildSummaryRow('Descuento', '-\$${sale.descuentoTotal.toStringAsFixed(2)}', valueColor: const Color(0xFFC62828)),
                              if (sale.ajusteRedondeo != 0.0)
                                _buildSummaryRow('Redondeo', '\$${sale.ajusteRedondeo.toStringAsFixed(2)}', valueColor: const Color(0xFF1565C0)),
                              const Divider(height: 14),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF1F4E79))),
                                  Text(
                                    '\$${sale.total.toStringAsFixed(2)}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF1F4E79)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMetaLine(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: const Color(0xFF546E7A)),
        const SizedBox(width: 6),
        Text('$label: ', style: const TextStyle(fontSize: 12, color: Colors.black54)),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: Colors.black87)),
          Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: valueColor ?? Colors.black87)),
        ],
      ),
    );
  }

  Future<void> _showMobileMovementDetailModal(AuditMovementItem item) async {
    final fmt = DateFormat('dd/MM/yyyy HH:mm:ss');
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(item.titulo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79))),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            const Divider(),
            _buildMetaLine(Icons.description_outlined, 'Concepto', item.concepto),
            const SizedBox(height: 6),
            _buildMetaLine(Icons.schedule, 'Fecha y hora', fmt.format(item.fecha)),
            const SizedBox(height: 6),
            _buildMetaLine(Icons.badge_outlined, 'Atendió', item.usuario ?? 'Caja'),
            if (item.metodoPago != null) ...[
              const SizedBox(height: 6),
              _buildMetaLine(Icons.payments_outlined, 'Método', item.metodoPago!),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('MONTO', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                Text(
                  '${item.esEntrada ? '+\$' : '-\$'}${item.monto.toStringAsFixed(2)}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: item.esEntrada ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cancelSale(SaleRecord sale, List<SaleDetailItem> details) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFC62828)),
            const SizedBox(width: 8),
            Text('¿Cancelar Ticket ${sale.folioTicket}?'),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Esta acción anulará la venta por un total de \$${sale.total.toStringAsFixed(2)} y reintegrará inmediatamente las siguientes partidas al inventario:',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              ...details.map((d) {
                final insumoNote = d.hasDynamicInsumo
                    ? ' (+ Reintegra ${d.cantidadInsumoConsumida.toStringAsFixed(d.cantidadInsumoConsumida % 1 == 0 ? 0 : 2)}x insumo ${d.insumoUtilizadoSku ?? d.insumoUtilizadoId})'
                    : '';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• ${d.nombre}$insumoNote', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                );
              }),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB71C1C), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sí, Cancelar Ticket'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    final isAuthorized = await AdminAuthDialog.requestAdminAccess(context, widget.authController);
    if (!isAuthorized || !mounted) return;

    try {
      await _salesRepo.cancelSale(sale.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ticket cancelado y existencias/insumos reintegrados al inventario.'),
            backgroundColor: Color(0xFF2E7D32),
          ),
        );
        _loadAllAuditData();
        if (_selectedSale?.id == sale.id) {
          _selectSale(sale);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al cancelar ticket: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _openPartialRefundDialog(SaleRecord sale, List<SaleDetailItem> details) async {
    final Map<String, double> refundQuantities = {};
    for (final it in details) {
      refundQuantities[it.id] = 0.0;
    }
    final motivoCtrl = TextEditingController(text: 'Cliente solicitó cambio o devolución');

    final bool? confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final double totalADevolver = details.fold(0.0, (acc, it) {
            final qty = refundQuantities[it.id] ?? 0.0;
            return acc + (qty * it.precioHistorico);
          });

          return AlertDialog(
            title: Text('Devolución de Artículos - Folio: ${sale.folioTicket}'),
            content: SizedBox(
              width: 580,
              height: 440,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Selecciona las unidades a devolver para reintegrar automáticamente productos o insumos al inventario:',
                    style: TextStyle(fontSize: 12, color: Colors.black87),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: details.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, idx) {
                        final item = details[idx];
                        final double currentRefund = refundQuantities[item.id] ?? 0.0;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4.0),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item.nombre, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    Text(
                                      'Comprado: ${item.cantidad} | P.U: \$${item.precioHistorico.toStringAsFixed(2)}',
                                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                                    ),
                                    if (item.hasDynamicInsumo)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          '🔑 Insumo vinculado: ${item.cantidadInsumoConsumida.toStringAsFixed(item.cantidadInsumoConsumida % 1 == 0 ? 0 : 2)}x ${item.insumoUtilizadoSku ?? item.insumoUtilizadoId}',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF006064)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Row(
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.remove_circle_outline),
                                    onPressed: currentRefund > 0
                                        ? () => setModalState(() => refundQuantities[item.id] = currentRefund - 1.0)
                                        : null,
                                  ),
                                  Text(
                                    currentRefund.toStringAsFixed(item.cantidad % 1 != 0 ? 1 : 0),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline),
                                    onPressed: currentRefund < item.cantidad
                                        ? () => setModalState(() => refundQuantities[item.id] = currentRefund + 1.0)
                                        : null,
                                  ),
                                ],
                              ),
                              SizedBox(
                                width: 85,
                                child: Text(
                                  '\$${(currentRefund * item.precioHistorico).toStringAsFixed(2)}',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: motivoCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Motivo de la devolución *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(4)),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total a Reembolsar al Cliente:', style: TextStyle(fontWeight: FontWeight.bold)),
                        Text(
                          '\$${totalADevolver.toStringAsFixed(2)}',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.red.shade800),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD32F2F), foregroundColor: Colors.white),
                onPressed: totalADevolver > 0 ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Confirmar Devolución'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed == true && mounted) {
      final List<Map<String, dynamic>> itemsToRefund = [];
      refundQuantities.forEach((detId, qty) {
        if (qty > 0) {
          itemsToRefund.add({'detalle_id': detId, 'cantidad': qty});
        }
      });

      if (itemsToRefund.isEmpty) return;

      final isAuthorized = await AdminAuthDialog.requestAdminAccess(context, widget.authController);
      if (!isAuthorized || !mounted) return;

      try {
        await _salesRepo.refundSaleItems(
          ventaId: sale.id,
          itemsToRefund: itemsToRefund,
          motivo: motivoCtrl.text.trim(),
          usuarioId: widget.authController.currentUser?.nombre ?? 'cajero',
          corteCajaId: widget.activeShiftId,
        );

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Devolución procesada. Stock e insumos reintegrados al inventario con éxito.'),
              backgroundColor: Color(0xFF2E7D32),
            ),
          );
          _loadAllAuditData();
          if (_selectedSale?.id == sale.id) {
            _selectSale(sale);
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error en devolución: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _exportAuditSummary() {
    final (start, end) = _calculateDateBounds();
    final fmt = DateFormat('dd/MM/yyyy HH:mm');
    final startStr = start != null ? fmt.format(start) : 'Inicio';
    final endStr = end != null ? fmt.format(end) : 'Presente';

    final completedSales = _sales.where((s) => !s.isCancelado).toList();
    final totalVendido = completedSales.fold(0.0, (acc, s) => acc + s.total);

    double totalEntradas = 0.0;
    double totalSalidas = 0.0;
    for (final m in _cashMovements) {
      final tipo = (m['tipo'] as String? ?? '').toLowerCase();
      final monto = (m['monto'] as num?)?.toDouble() ?? 0.0;
      if (tipo == 'entrada') {
        totalEntradas += monto;
      } else {
        totalSalidas += monto;
      }
    }

    double totalAbonos = 0.0;
    for (final ab in _creditPayments) {
      totalAbonos += (ab['monto'] as num?)?.toDouble() ?? 0.0;
    }

    final balanceNeto = totalVendido + totalEntradas + totalAbonos - totalSalidas;

    final summaryText = '''
========================================
AUDITORÍA INTEGRAL DE MOVIMIENTOS - POS
Período: $startStr al $endStr
========================================
• Ventas Netas Totales: \$${totalVendido.toStringAsFixed(2)} (${completedSales.length} tickets)
• Ventas Canceladas: ${_sales.where((s) => s.isCancelado).length} tickets
• Entradas de Caja: \$${totalEntradas.toStringAsFixed(2)}
• Abonos a Crédito: \$${totalAbonos.toStringAsFixed(2)}
• Salidas / Retiros / Gastos: -\$${totalSalidas.toStringAsFixed(2)}
----------------------------------------
BALANCE ESTIMADO EN CAJA: \$${balanceNeto.toStringAsFixed(2)}
========================================
Movimientos de Inventario Registrados: ${_inventoryMovements.length}
Total Eventos Cronológicos: ${_timeline.length}
''';

    Clipboard.setData(ClipboardData(text: summaryText));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Resumen de auditoría copiado al portapapeles.'),
        backgroundColor: Color(0xFF2E7D32),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final completedSales = _sales.where((s) => !s.isCancelado).toList();
    final totalVendido = completedSales.fold(0.0, (acc, s) => acc + s.total);

    double totalEntradas = 0.0;
    double totalSalidas = 0.0;
    for (final m in _cashMovements) {
      final tipo = (m['tipo'] as String? ?? '').toLowerCase();
      final monto = (m['monto'] as num?)?.toDouble() ?? 0.0;
      if (tipo == 'entrada') {
        totalEntradas += monto;
      } else {
        totalSalidas += monto;
      }
    }

    double totalAbonos = 0.0;
    for (final ab in _creditPayments) {
      totalAbonos += (ab['monto'] as num?)?.toDouble() ?? 0.0;
    }

    final totalEntradasYAbonos = totalEntradas + totalAbonos;
    final balanceNetoEfectivo = totalVendido + totalEntradasYAbonos - totalSalidas;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: widget.showAppBar
          ? AppBar(
              title: const Text('Auditoría Integral y Movimientos de Caja/Inventario'),
              backgroundColor: const Color(0xFF1F4E79),
              foregroundColor: Colors.white,
              elevation: 2,
              actions: [
                IconButton(
                  icon: const Icon(Icons.copy_all),
                  tooltip: 'Copiar Resumen de Auditoría',
                  onPressed: _exportAuditSummary,
                ),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Refrescar Datos',
                  onPressed: _loadAllAuditData,
                ),
              ],
            )
          : null,
      body: Column(
        children: [
          // 1. Selector de Períodos y Barra de Búsqueda
          _buildFilterBar(),

          // 2. Tarjetas de KPI del Período
          _buildKpiCards(
            totalVendido: totalVendido,
            totalEntradasAbonos: totalEntradasYAbonos,
            totalSalidasGastos: totalSalidas,
            balanceNetoEfectivo: balanceNetoEfectivo,
          ),

          // 3. TabBar de las 4 Vistas de Auditoría
          Material(
            color: Colors.white,
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: const Color(0xFF1F4E79),
              unselectedLabelColor: Colors.black54,
              indicatorColor: const Color(0xFF1F4E79),
              indicatorWeight: 3,
              tabs: [
                Tab(
                  icon: const Icon(Icons.history_toggle_off, size: 18),
                  text: 'Todos los Movimientos (${_timeline.length})',
                ),
                Tab(
                  icon: const Icon(Icons.receipt_long, size: 18),
                  text: 'Ventas y Tickets (${_sales.length})',
                ),
                Tab(
                  icon: const Icon(Icons.inventory_2_outlined, size: 18),
                  text: 'Inventario (${_inventoryMovements.length})',
                ),
                Tab(
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  text: 'Flujo de Efectivo / Abonos (${_cashMovements.length + _creditPayments.length})',
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFCFD8DC)),

          // 4. Contenido de Pestañas
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildTimelineTab(),
                      _buildSalesTab(),
                      _buildInventoryTab(),
                      _buildCashFlowTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    final isCompact = ResponsiveLayout.isCompactScreen(context);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 600;
              if (isNarrow) {
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            decoration: InputDecoration(
                              hintText: 'Buscar por Folio, Cliente o Producto...',
                              prefixIcon: const Icon(Icons.search, color: Color(0xFF1F4E79), size: 20),
                              suffixIcon: _searchController.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear, size: 18),
                                      onPressed: () {
                                        _searchController.clear();
                                        _loadAllAuditData();
                                      },
                                    )
                                  : null,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            ),
                            onSubmitted: (_) => _loadAllAuditData(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF1F4E79),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            minimumSize: const Size(48, 48),
                          ),
                          icon: const Icon(Icons.search, size: 20, color: Colors.white),
                          tooltip: 'Buscar',
                          onPressed: _loadAllAuditData,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 44),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('Exportar Resumen', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        onPressed: _exportAuditSummary,
                      ),
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: 'Buscar por Folio (TK-...), Cliente, Producto o Concepto...',
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF1F4E79), size: 20),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  _loadAllAuditData();
                                },
                              )
                            : null,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      ),
                      onSubmitted: (_) => _loadAllAuditData(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F4E79),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      minimumSize: const Size(48, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    icon: const Icon(Icons.search, size: 16),
                    label: const Text('Buscar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    onPressed: _loadAllAuditData,
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      minimumSize: const Size(48, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Exportar Resumen', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    onPressed: _exportAuditSummary,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),

          // Fila fija 50% / 50%: Periodo (izq.) y Estatus semántico (der.)
          Row(
            children: [
              Expanded(child: _buildPeriodDropdownButton(isCompact: isCompact)),
              const SizedBox(width: 8),
              Expanded(child: _buildStatusDropdownButton(isCompact: isCompact)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodDropdownButton({required bool isCompact}) {
    return PopupMenuButton<String>(
      key: const Key('history_period_filter_button'),
      tooltip: 'Seleccionar período',
      offset: const Offset(0, 44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (value) {
        switch (value) {
          case 'today':
            _selectToday();
            break;
          case 'yesterday':
            _selectYesterday();
            break;
          case 'last7Days':
            _selectLast7Days();
            break;
          case 'thisMonth':
            _selectThisMonth();
            break;
          case 'all':
            _selectAllHistory();
            break;
          case 'custom':
            _pickCustomDateRange();
            break;
        }
      },
      itemBuilder: (_) => [
        _buildPeriodMenuItem(
          value: 'today',
          label: 'Hoy',
          icon: Icons.today,
          isSelected: _selectedPeriod == DateFilterPeriod.today,
        ),
        _buildPeriodMenuItem(
          value: 'yesterday',
          label: 'Ayer',
          icon: Icons.history,
          isSelected: _selectedPeriod == DateFilterPeriod.yesterday,
        ),
        _buildPeriodMenuItem(
          value: 'last7Days',
          label: 'Últimos 7 días',
          icon: Icons.date_range,
          isSelected: _selectedPeriod == DateFilterPeriod.last7Days,
        ),
        _buildPeriodMenuItem(
          value: 'thisMonth',
          label: 'Este Mes',
          icon: Icons.calendar_view_month,
          isSelected: _selectedPeriod == DateFilterPeriod.thisMonth,
        ),
        _buildPeriodMenuItem(
          value: 'all',
          label: 'Todo el historial',
          icon: Icons.all_inclusive,
          isSelected: _selectedPeriod == DateFilterPeriod.all,
        ),
        const PopupMenuDivider(),
        _buildPeriodMenuItem(
          value: 'custom',
          label: 'Personalizado (Elegir fechas)',
          icon: Icons.calendar_today,
          isSelected: _selectedPeriod == DateFilterPeriod.custom,
        ),
      ],
      child: Container(
        key: const Key('history_period_filter_container'),
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF0F4F8),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF1F4E79).withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const Icon(Icons.calendar_month, size: 17, color: Color(0xFF1F4E79)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _periodButtonLabel(isCompact),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1F4E79),
                ),
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, size: 18, color: Color(0xFF1F4E79)),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildPeriodMenuItem({
    required String value,
    required String label,
    required IconData icon,
    required bool isSelected,
  }) {
    return PopupMenuItem<String>(
      key: Key('period_option_$value'),
      value: value,
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: isSelected ? const Color(0xFF1F4E79) : const Color(0xFF546E7A),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? const Color(0xFF1F4E79) : const Color(0xFF263238),
              ),
            ),
          ),
          if (isSelected)
            const Icon(Icons.check, size: 16, color: Color(0xFF1F4E79)),
        ],
      ),
    );
  }

  Widget _buildStatusDropdownButton({required bool isCompact}) {
    final activeColor = _statusSemanticColor(_selectedStatus);
    final buttonText = isCompact
        ? _statusLabel(_selectedStatus)
        : 'Estatus: ${_statusLabel(_selectedStatus)}';

    return PopupMenuButton<String>(
      key: const Key('history_status_filter_button'),
      tooltip: 'Filtrar por estatus',
      offset: const Offset(0, 44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (status) {
        setState(() => _selectedStatus = status);
        _loadAllAuditData();
      },
      itemBuilder: (_) => [
        _buildStatusMenuItem(
          value: 'todos',
          label: 'Todos',
          color: const Color(0xFF1F4E79),
          icon: Icons.filter_list,
        ),
        _buildStatusMenuItem(
          value: 'completado',
          label: 'Completados',
          color: const Color(0xFF2E7D32),
          icon: Icons.check_circle_outline,
        ),
        _buildStatusMenuItem(
          value: 'cancelado',
          label: 'Cancelados',
          color: const Color(0xFFD32F2F),
          icon: Icons.cancel_outlined,
        ),
      ],
      child: Container(
        key: const Key('history_status_filter_container'),
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: activeColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(_statusIcon(_selectedStatus), size: 17, color: Colors.white),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                buttonText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, size: 18, color: Colors.white),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildStatusMenuItem({
    required String value,
    required String label,
    required Color color,
    required IconData icon,
  }) {
    final isSelected = _selectedStatus == value;
    return PopupMenuItem<String>(
      key: Key('status_option_$value'),
      value: value,
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? color : const Color(0xFF263238),
              ),
            ),
          ),
          if (isSelected)
            Icon(Icons.check, size: 16, color: color),
        ],
      ),
    );
  }

  Widget _buildKpiCards({
    required double totalVendido,
    required double totalEntradasAbonos,
    required double totalSalidasGastos,
    required double balanceNetoEfectivo,
  }) {
    final isCompact = ResponsiveLayout.isCompactScreen(context);
    final balanceColor = balanceNetoEfectivo >= 0 ? const Color(0xFF1F4E79) : const Color(0xFFD32F2F);

    if (isCompact) {
      return Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => setState(() => _mobileKpisExpanded = !_mobileKpisExpanded),
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: Row(
                  children: [
                    const Icon(Icons.analytics_outlined, size: 16, color: Color(0xFF1F4E79)),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'Resumen del Período',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!_mobileKpisExpanded)
                      Text(
                        'Balance: \$${balanceNetoEfectivo.toStringAsFixed(2)}',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: balanceColor),
                      ),
                    const SizedBox(width: 4),
                    Icon(
                      _mobileKpisExpanded ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: const Color(0xFF1F4E79),
                    ),
                  ],
                ),
              ),
            ),
            if (_mobileKpisExpanded) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  _buildCompactKpiTile('Ventas Totales', '\$${totalVendido.toStringAsFixed(2)}', Icons.point_of_sale, const Color(0xFF2E7D32)),
                  const SizedBox(width: 6),
                  _buildCompactKpiTile('Entradas', '+\$${totalEntradasAbonos.toStringAsFixed(2)}', Icons.arrow_downward, const Color(0xFF00838F)),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _buildCompactKpiTile('Salidas', '-\$${totalSalidasGastos.toStringAsFixed(2)}', Icons.arrow_upward, const Color(0xFFC62828)),
                  const SizedBox(width: 6),
                  _buildCompactKpiTile('Balance', '\$${balanceNetoEfectivo.toStringAsFixed(2)}', Icons.account_balance_wallet, balanceColor),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Row(
        children: [
          _buildKpiCard('Ventas Netas Totales', '\$${totalVendido.toStringAsFixed(2)}', Icons.point_of_sale, const Color(0xFF2E7D32)),
          const SizedBox(width: 8),
          _buildKpiCard('Entradas / Abonos', '+\$${totalEntradasAbonos.toStringAsFixed(2)}', Icons.arrow_downward, const Color(0xFF00838F)),
          const SizedBox(width: 8),
          _buildKpiCard('Salidas / Gastos', '-\$${totalSalidasGastos.toStringAsFixed(2)}', Icons.arrow_upward, const Color(0xFFC62828)),
          const SizedBox(width: 8),
          _buildKpiCard(
            'Balance Neto en Caja',
            '\$${balanceNetoEfectivo.toStringAsFixed(2)}',
            Icons.account_balance_wallet,
            balanceColor,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactKpiTile(String title, String val, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 15),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 10, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    val,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(String title, String val, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
              child: Icon(icon, color: Colors.white, size: 16),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    val,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- TAB 1: TIMELINE DE TODOS LOS MOVIMIENTOS ---
  Widget _buildTimelineTab() {
    if (_timeline.isEmpty) {
      return const Center(child: Text('No hay movimientos registrados en el período seleccionado.'));
    }

    final fmt = DateFormat('dd/MM/yyyy HH:mm:ss');

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _timeline.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final item = _timeline[idx];

        Color badgeColor;
        IconData icon;
        switch (item.tipo) {
          case AuditMovementType.venta:
            badgeColor = const Color(0xFF2E7D32);
            icon = Icons.receipt;
            break;
          case AuditMovementType.ventaCancelada:
            badgeColor = const Color(0xFFC62828);
            icon = Icons.cancel;
            break;
          case AuditMovementType.entradaCaja:
            badgeColor = const Color(0xFF00838F);
            icon = Icons.arrow_downward;
            break;
          case AuditMovementType.salidaCaja:
            badgeColor = const Color(0xFFE65100);
            icon = Icons.arrow_upward;
            break;
          case AuditMovementType.abonoCredito:
            badgeColor = const Color(0xFF4A148C);
            icon = Icons.credit_score;
            break;
        }

        return Card(
          elevation: 0.5,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () {
              if (item.tipo == AuditMovementType.venta || item.tipo == AuditMovementType.ventaCancelada) {
                SaleRecord? match;
                for (final s in _sales) {
                  if (s.id == item.id || item.titulo.contains(s.folioTicket)) {
                    match = s;
                    break;
                  }
                }
                if (match != null) {
                  final isWide = MediaQuery.sizeOf(context).width >= 800 && !ResponsiveLayout.isCompactScreen(context);
                  if (isWide) {
                    _tabController.animateTo(1);
                    _selectSale(match);
                  } else {
                    _showMobileTicketDetailModal(match);
                  }
                  return;
                }
              }
              if (ResponsiveLayout.isCompactScreen(context)) {
                _showMobileMovementDetailModal(item);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: badgeColor, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.titulo,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (item.metodoPago != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade200,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  item.metodoPago!,
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(item.concepto, style: const TextStyle(fontSize: 12, color: Colors.black87)),
                        const SizedBox(height: 2),
                        Text(
                          '${fmt.format(item.fecha)} • Atendió: ${item.usuario ?? "Caja"}',
                          style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    (item.esEntrada ? '+\$' : '-\$') + item.monto.toStringAsFixed(2),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: item.esEntrada ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // --- TAB 2: VENTAS Y TICKETS (MASTER-DETAIL) ---
  Widget _buildSalesTab() {
    if (_sales.isEmpty) {
      return _buildEmptyState();
    }

    final isWide = MediaQuery.sizeOf(context).width >= 800;

    return isWide
        ? Row(
            children: [
              SizedBox(
                width: MediaQuery.sizeOf(context).width * 0.42,
                child: _buildGroupedSalesList(),
              ),
              const VerticalDivider(width: 1, color: Color(0xFFCFD8DC)),
              Expanded(
                child: _buildTicketInspector(),
              ),
            ],
          )
        : _buildGroupedSalesList();
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.receipt_outlined, size: 54, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          const Text('No se encontraron ventas para este período o búsqueda.', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text('Prueba ampliando el rango de fechas en la barra superior.', style: TextStyle(fontSize: 12, color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildGroupedSalesList() {
    final Map<String, List<SaleRecord>> grouped = {};
    for (final sale in _sales) {
      final header = _formatDateHeader(sale.fechaVentaLocal);
      grouped.putIfAbsent(header, () => []).add(sale);
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: grouped.keys.length,
      itemBuilder: (context, idx) {
        final dayHeader = grouped.keys.elementAt(idx);
        final daySales = grouped[dayHeader]!;
        final dayTotal = daySales.where((s) => !s.isCancelado).fold(0.0, (acc, s) => acc + s.total);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      dayHeader,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF1F4E79)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('\$${dayTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF2E7D32))),
                ],
              ),
            ),
            ...daySales.map((sale) => _buildSaleRow(sale)),
          ],
        );
      },
    );
  }

  Widget _buildSaleRow(SaleRecord sale) {
    final isSelected = _selectedSale?.id == sale.id;
    final timeStr = DateFormat('HH:mm').format(sale.fechaVentaLocal);

    return InkWell(
      onTap: () {
        final isWide = MediaQuery.sizeOf(context).width >= 800 && !ResponsiveLayout.isCompactScreen(context);
        if (isWide) {
          _selectSale(sale);
        } else {
          _showMobileTicketDetailModal(sale);
        }
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE3F2FD) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? const Color(0xFF1F4E79) : Colors.grey.shade300,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: sale.isCancelado ? const Color(0xFFFFEBEE) : const Color(0xFFE8F5E9),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                timeStr,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                  color: sale.isCancelado ? const Color(0xFFC62828) : const Color(0xFF2E7D32),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sale.folioTicket,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      decoration: sale.isCancelado ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  Text(
                    sale.clienteNombre,
                    style: const TextStyle(fontSize: 11.5, color: Colors.black87),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sale.notasTicket != null && sale.notasTicket!.isNotEmpty)
                    Text(
                      '📝 ${sale.notasTicket}',
                      style: const TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, color: Colors.black54),
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '\$${sale.total.toStringAsFixed(2)}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: sale.isCancelado ? Colors.grey : const Color(0xFF1F4E79),
                    decoration: sale.isCancelado ? TextDecoration.lineThrough : null,
                  ),
                ),
                Text(
                  sale.isCancelado ? 'CANCELADO' : sale.primaryPaymentMethod,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: sale.isCancelado ? const Color(0xFFC62828) : const Color(0xFF2E7D32),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTicketInspector() {
    final sale = _selectedSale;
    if (sale == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.touch_app_outlined, size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 10),
            const Text('Selecciona una venta de la lista para ver partidas y comprobante.', style: TextStyle(color: Colors.grey, fontSize: 13)),
          ],
        ),
      );
    }

    final fmt = DateFormat('dd/MM/yyyy HH:mm:ss');

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Detalle del Ticket: ${sale.folioTicket}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79))),
                  Text('${fmt.format(sale.fechaVentaLocal)} • Cajero: ${sale.cajero}', style: const TextStyle(fontSize: 11, color: Colors.black54)),
                  Text('Cliente: ${sale.clienteNombre}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F4E79),
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.print, size: 16),
                    label: const Text('Reimprimir'),
                    onPressed: () => _reprintTicket(sale, _selectedDetails),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF00838F),
                      side: const BorderSide(color: Color(0xFF00838F)),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copiar ticket'),
                    onPressed: () => _copyTicketToClipboard(sale, _selectedDetails),
                  ),
                  if (!sale.isCancelado) ...[
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFC62828),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.undo, size: 16),
                      label: const Text('Devolución'),
                      onPressed: () => _openPartialRefundDialog(sale, _selectedDetails),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFC62828),
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.cancel, size: 16),
                      label: const Text('Cancelar Ticket'),
                      onPressed: () => _cancelSale(sale, _selectedDetails),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (sale.notasTicket != null && sale.notasTicket!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF9C4),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFFFFF176)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.note_alt_outlined, size: 16, color: Color(0xFFF57F17)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Notas del Ticket: ${sale.notasTicket}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF5D4037), fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const Divider(height: 16),
          Expanded(
            child: _isLoadingDetails
                ? const Center(child: CircularProgressIndicator())
                : _selectedDetails.isEmpty
                    ? const Center(child: Text('No hay partidas registradas para este comprobante.'))
                    : ListView.separated(
                        itemCount: _selectedDetails.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, idx) {
                          final item = _selectedDetails[idx];
                          final isGranel = (item.cantidad % 1 != 0);
                          final qtyStr = item.cantidad.toStringAsFixed(isGranel ? 3 : 0);
                          final sku = (item.sku != null && item.sku!.trim().isNotEmpty)
                              ? item.sku!.trim()
                              : (item.productoId != 'ART-COMUN' && !item.productoId.startsWith('SRV-TEMP-')
                                  ? item.productoId
                                  : null);
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              sku != null ? '[$sku] ${item.nombre}' : item.nombre,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            subtitle: Text(
                              '$qtyStr x P.U. \$${item.precioHistorico.toStringAsFixed(2)} | Subtotal: \$${(item.cantidad * item.precioHistorico).toStringAsFixed(2)}',
                              style: const TextStyle(fontSize: 11),
                            ),
                            trailing: Text(
                              '\$${item.totalLinea.toStringAsFixed(2)}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          );
                        },
                      ),
          ),
          const Divider(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Subtotal: \$${sale.subtotal.toStringAsFixed(2)}', style: const TextStyle(color: Colors.black54)),
              if (sale.descuentoTotal > 0)
                Text('Descuento: -\$${sale.descuentoTotal.toStringAsFixed(2)}', style: const TextStyle(color: Colors.red)),
              if (sale.ajusteRedondeo != 0.0)
                Text('Redondeo: \$${sale.ajusteRedondeo.toStringAsFixed(2)}', style: const TextStyle(color: Colors.blue)),
              Text('TOTAL: \$${sale.total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79))),
            ],
          ),
        ],
      ),
    );
  }

  // --- TAB 3: MOVIMIENTOS DE INVENTARIO ---
  Widget _buildInventoryTab() {
    if (_inventoryMovements.isEmpty) {
      return const Center(child: Text('No hay movimientos de inventario en el período seleccionado.'));
    }

    final fmt = DateFormat('dd/MM/yyyy HH:mm');

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _inventoryMovements.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, idx) {
        final mov = _inventoryMovements[idx];
        final tipo = (mov['tipo'] as String? ?? 'VENTA').toUpperCase();
        final cant = (mov['cantidad'] as num?)?.toDouble() ?? 0.0;
        final stockAnt = (mov['stock_anterior'] as num?)?.toDouble() ?? 0.0;
        final stockNuevo = (mov['stock_nuevo'] as num?)?.toDouble() ?? 0.0;
        final fechaStr = mov['fecha'] as String? ?? '';
        final dt = DateTime.tryParse(fechaStr)?.toLocal() ?? DateTime.now();

        Color badgeColor;
        switch (tipo) {
          case 'VENTA':
            badgeColor = const Color(0xFF1565C0);
            break;
          case 'ENTRADA':
            badgeColor = const Color(0xFF2E7D32);
            break;
          case 'AJUSTE':
            badgeColor = const Color(0xFFE65100);
            break;
          case 'DEVOLUCION':
            badgeColor = const Color(0xFF6A1B9A);
            break;
          default:
            badgeColor = Colors.grey;
        }

        return Card(
          elevation: 0.5,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: badgeColor, borderRadius: BorderRadius.circular(4)),
                  child: Text(tipo, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(mov['producto_desc'] as String? ?? 'Producto', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      Text(
                        'ID/SKU: ${mov['producto_id']} • Motivo: ${mov['motivo'] ?? "N/A"}',
                        style: const TextStyle(fontSize: 11, color: Colors.black87),
                      ),
                      Text(
                        '${fmt.format(dt)} • Usuario: ${mov['usuario_id'] ?? "Cajero"}',
                        style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${cant >= 0 ? "+" : ""}$cant',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: cant >= 0 ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                      ),
                    ),
                    Text(
                      'Stock: $stockAnt -> $stockNuevo',
                      style: const TextStyle(fontSize: 10.5, color: Colors.black54),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // --- TAB 4: FLUJO DE EFECTIVO Y ABONOS ---
  Widget _buildCashFlowTab() {
    final List<Map<String, dynamic>> combined = [
      ..._cashMovements.map((m) => {...m, 'source': 'caja'}),
      ..._creditPayments.map((ab) => {...ab, 'source': 'credito'}),
    ];

    if (combined.isEmpty) {
      return const Center(child: Text('No hay movimientos de caja ni abonos en el período seleccionado.'));
    }

    final fmt = DateFormat('dd/MM/yyyy HH:mm');

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: combined.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, idx) {
        final item = combined[idx];
        final source = item['source'] as String;
        final monto = (item['monto'] as num?)?.toDouble() ?? 0.0;
        final fechaStr = item['fecha'] as String? ?? '';
        final dt = DateTime.tryParse(fechaStr)?.toLocal() ?? DateTime.now();

        if (source == 'credito') {
          return Card(
            elevation: 0.5,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0xFFE8EAF6), borderRadius: BorderRadius.circular(6)),
                child: const Icon(Icons.credit_score, color: Color(0xFF3F51B5), size: 20),
              ),
              title: Text('Abono a Crédito - ${item['cliente_nombre'] ?? "Cliente"}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: Text('${fmt.format(dt)} • Registro contable de cobranza', style: const TextStyle(fontSize: 11)),
              trailing: Text('+\$${monto.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF2E7D32))),
            ),
          );
        } else {
          final tipo = (item['tipo'] as String? ?? 'entrada').toLowerCase();
          final isEntrada = tipo == 'entrada';
          return Card(
            elevation: 0.5,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: isEntrada ? const Color(0xFFE0F2F1) : const Color(0xFFFFEBEE),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  isEntrada ? Icons.arrow_downward : Icons.arrow_upward,
                  color: isEntrada ? const Color(0xFF00796B) : const Color(0xFFC62828),
                  size: 20,
                ),
              ),
              title: Text(item['concepto'] as String? ?? 'Movimiento de caja', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              subtitle: Text('${fmt.format(dt)} • ${isEntrada ? "Entrada de dinero" : "Salida / Retiro"}', style: const TextStyle(fontSize: 11)),
              trailing: Text(
                (isEntrada ? '+\$' : '-\$') + monto.toStringAsFixed(2),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: isEntrada ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                ),
              ),
            ),
          );
        }
      },
    );
  }

  String _formatDateHeader(DateTime dt) {
    final now = DateTime.now();
    final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final yest = now.subtract(const Duration(days: 1));
    final isYesterday = dt.year == yest.year && dt.month == yest.month && dt.day == yest.day;

    final months = ['Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio', 'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre'];
    final days = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];

    final dayName = days[dt.weekday - 1];
    final monthName = months[dt.month - 1];

    if (isToday) {
      return 'Hoy • ${dt.day} de $monthName ${dt.year}';
    } else if (isYesterday) {
      return 'Ayer • ${dt.day} de $monthName ${dt.year}';
    } else {
      return '$dayName, ${dt.day} de $monthName ${dt.year}';
    }
  }
}

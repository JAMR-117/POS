import 'dart:async';
import 'dart:convert';
import '../../data/local/database_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// Modelos y Repositorios Locales
import '../../core/string_utils.dart';
import '../../core/utils/responsive_layout.dart';
import '../../data/local/models.dart';
import '../../data/local/business_config.dart';
import '../../data/sync/sync_worker.dart';
import '../../data/inventory/inventory_api_client.dart';
import '../../data/hardware/printer_service.dart';
import '../../data/hardware/esc_pos_ticket_builder.dart';
import '../../data/repositories/product_repository.dart';
import '../../data/repositories/user_repository.dart';

// Controladores
import '../controllers/cart_controller.dart';
import '../controllers/alerts_controller.dart';
import '../controllers/shift_controller.dart';
import '../controllers/auth_controller.dart';

// Pantallas y Widgets
import 'inventory_screen.dart';
import 'sales_history_screen.dart';
import 'clients_screen.dart';
import 'settings_screen.dart';
import '../widgets/checkout_dialog.dart';
import '../widgets/quote_dialog.dart';
import '../widgets/sync_status_badge.dart';
import '../widgets/stock_alerts_button.dart';
import '../widgets/shift_cut_dialog.dart';
import '../widgets/open_shift_dialog.dart';
import '../widgets/common_article_dialog.dart';
import '../widgets/quick_product_form_dialog.dart';
import '../widgets/client_selection_dialog.dart';
import '../widgets/advanced_product_search_dialog.dart';
import '../widgets/cash_movement_dialog.dart';
import '../widgets/insufficient_stock_dialog.dart';
import '../widgets/product_or_service_action_dialog.dart';
import '../widgets/edit_service_line_dialog.dart';
import '../widgets/unified_pricing_dialog.dart';

// ---------------------------------------------------------------------------
// DECLARACIÓN DE INTENCIONES PARA ATAJOS DE TECLADO
// ---------------------------------------------------------------------------
class FocusSearchIntent extends Intent { const FocusSearchIntent(); }
class AdvancedSearchIntent extends Intent { const AdvancedSearchIntent(); }
class CheckoutIntent extends Intent { const CheckoutIntent(); }
class HoldSaleIntent extends Intent { const HoldSaleIntent(); }
class ViewHeldSalesIntent extends Intent { const ViewHeldSalesIntent(); }
class ClearCartIntent extends Intent { const ClearCartIntent(); }
class OpenInventoryIntent extends Intent { const OpenInventoryIntent(); }
class ShiftCutIntent extends Intent { const ShiftCutIntent(); }
class QuoteIntent extends Intent { const QuoteIntent(); }
class CommonArticleIntent extends Intent { const CommonArticleIntent(); }
class CashMovementIntent extends Intent { const CashMovementIntent(); }
class SalesHistoryIntent extends Intent { const SalesHistoryIntent(); }
class ModuleVentasIntent extends Intent { const ModuleVentasIntent(); }
class ModuleClientesIntent extends Intent { const ModuleClientesIntent(); }
class ModuleProductosIntent extends Intent { const ModuleProductosIntent(); }
class ModuleInventarioIntent extends Intent { const ModuleInventarioIntent(); }
class ModuleHistorialIntent extends Intent { const ModuleHistorialIntent(); }

class PosScreen extends StatefulWidget {
  final CartController cartController;
  final SyncWorker syncWorker;
  final AlertsController alertsController;
  final ShiftController shiftController;
  final InventoryApiClient inventoryApiClient;
  final PrinterService printerService;
  final AuthController authController;
  final String usuarioId;
  final String nombreNegocio;
  final DatabaseHelper? dbHelper;
  final UserRepository? userRepository;

  const PosScreen({
    super.key,
    required this.cartController,
    required this.syncWorker,
    required this.alertsController,
    required this.shiftController,
    required this.inventoryApiClient,
    required this.printerService,
    required this.authController,
    this.usuarioId = 'cajero-principal',
    this.nombreNegocio = 'CERRAJERÍA Y ELECTRÓNICA AUTOMOTRIZ',
    this.dbHelper,
    this.userRepository,
  });

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _activeModuleIndex = 0; // 0: Ventas (F1), 1: Clientes (F2), 2: Productos (F3), 3: Inventario (F4), 4: Historial (F10), 5: Configuración
  final Set<int> _loadedModules = {0}; // Carga diferida (lazy load) para evitar bloqueos SQLite concurrentes en inicio
  String _currentBusinessName = 'CARprog';
  String _currentBusinessSubtitle = 'Cerrajería y Electrónica';
  String? _currentLogoBase64;
  String _pdfSaveDirectory = r'C:\POS\Cotizaciones';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  // Búfer para capturar ráfagas de lector de código de barras USB/HID
  final StringBuffer _globalBarcodeBuffer = StringBuffer();
  DateTime _lastGlobalKeyTime = DateTime.now();

  // Ciclo de vida y verificación periódica de cierre automático diario
  AppLifecycleListener? _lifecycleListener;
  Timer? _autoCloseTimer;
  bool _isCheckingAutoCloseUi = false;

  bool _handleHardwareScanWedge(KeyEvent event) {
    if (_activeModuleIndex != 0) return false;
    if (_searchFocusNode.hasFocus) return false;

    if (event is KeyDownEvent) {
      final now = DateTime.now();
      final diff = now.difference(_lastGlobalKeyTime).inMilliseconds;
      _lastGlobalKeyTime = now;

      if (diff > 120) {
        _globalBarcodeBuffer.clear();
      }

      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter) {
        if (_globalBarcodeBuffer.isNotEmpty) {
          final code = _globalBarcodeBuffer.toString().trim();
          _globalBarcodeBuffer.clear();
          if (code.length >= 3) {
            _handleBarcodeScan(code);
            return true;
          }
        }
      } else if (event.character != null &&
          event.character!.isNotEmpty &&
          event.character!.codeUnitAt(0) >= 32 &&
          event.character!.codeUnitAt(0) <= 126) {
        _globalBarcodeBuffer.write(event.character);
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleHardwareScanWedge);
    BusinessConfig.notifier.addListener(_onBusinessConfigChanged);
    _loadBusinessBranding();
    widget.alertsController.loadAlerts(silent: true);

    // Disparador 2: Al volver de segundo plano (NO cerrar al minimizar en el mismo día)
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        _runAutoCloseCheckIfNeeded(promptOpenShift: true);
      },
    );

    // Disparador 3: Verificación ligera cada 60s por si la terminal cruza medianoche encendida
    _autoCloseTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _runAutoCloseCheckIfNeeded(promptOpenShift: true);
    });

    // Disparador 1: Al iniciar / entrar a PosScreen (antes de validar si hay turno activo)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _refocusSearch();
      await _runAutoCloseCheckIfNeeded(promptOpenShift: false);
      await widget.shiftController.checkActiveShift();
      if (!widget.shiftController.hasActiveShift && mounted) {
        await OpenShiftDialog.show(
          context,
          widget.shiftController,
          usuarioId: _currentCashierLabel,
        );
        if (mounted) _refocusSearch();
      }
    });
  }

  String get _currentCashierLabel {
    final authName = widget.authController.currentUser?.nombre.trim() ?? '';
    if (authName.isNotEmpty) return authName;
    final propUser = widget.usuarioId.trim();
    if (propUser.isNotEmpty && propUser.toLowerCase() != 'cajero-principal') {
      return propUser;
    }
    return 'Cajero Principal';
  }

  Future<bool> _runAutoCloseCheckIfNeeded({required bool promptOpenShift}) async {
    if (!mounted || _isCheckingAutoCloseUi) return false;
    _isCheckingAutoCloseUi = true;
    try {
      final result = await widget.shiftController.checkAndRunAutoCloseIfNeeded();
      if (result != null && mounted) {
        final openLocal = result.closedShift.fechaApertura.toLocal();
        final dd = openLocal.day.toString().padLeft(2, '0');
        final mm = openLocal.month.toString().padLeft(2, '0');
        final yyyy = openLocal.year;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'El turno del $dd/$mm/$yyyy se cerró automáticamente al cambiar de día (Corte Z en teórico)',
              ),
              backgroundColor: const Color(0xFF1F4E79),
              duration: const Duration(seconds: 6),
              behavior: SnackBarBehavior.floating,
            ),
          );

        if (promptOpenShift && mounted) {
          await OpenShiftDialog.show(
            context,
            widget.shiftController,
            usuarioId: _currentCashierLabel,
          );
          if (mounted) _refocusSearch();
        }
        return true;
      }
      return false;
    } finally {
      _isCheckingAutoCloseUi = false;
    }
  }

  void _onBusinessConfigChanged() {
    if (!mounted) return;
    final cfg = BusinessConfig.current;
    setState(() {
      _currentBusinessName = cfg.negocioNombre.isNotEmpty ? cfg.negocioNombre : widget.nombreNegocio;
      _currentBusinessSubtitle = cfg.negocioLeyenda;
      _currentLogoBase64 = cfg.logoBase64;
      _pdfSaveDirectory = cfg.rutaGuardadoPdf;
    });
  }

  Future<void> _loadBusinessBranding() async {
    try {
      final cfg = await BusinessConfig.load(dbHelper: widget.dbHelper);
      if (mounted) {
        setState(() {
          _currentBusinessName = cfg.negocioNombre.isNotEmpty ? cfg.negocioNombre : widget.nombreNegocio;
          _currentBusinessSubtitle = cfg.negocioLeyenda;
          _currentLogoBase64 = cfg.logoBase64;
          _pdfSaveDirectory = cfg.rutaGuardadoPdf;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    _lifecycleListener?.dispose();
    BusinessConfig.notifier.removeListener(_onBusinessConfigChanged);
    HardwareKeyboard.instance.removeHandler(_handleHardwareScanWedge);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _switchModule(int index) {
    if (_activeModuleIndex == index) return;
    if (index == 5 && !widget.authController.canAccessSettings) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Se requieren permisos de Administrador para acceder a Configuración.'),
          backgroundColor: Color(0xFFC62828),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }
    setState(() {
      _loadedModules.add(index);
      _activeModuleIndex = index;
    });
    if (index == 0) {
      _refocusSearch();
    }
  }

  void _openSalesHistory() => _switchModule(4);

  /// Mantiene anclado el foco en la barra de búsqueda / escáner en escritorio.
  /// En pantallas compactas/táctiles omite el auto-enfoque para no levantar el teclado virtual.
  void _refocusSearch() {
    if (!mounted) return;
    if (ResponsiveLayout.isCompactScreen(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ResponsiveLayout.isCompactScreen(context)) return;
      if (_activeModuleIndex != 0) return;
      final modalRoute = ModalRoute.of(context);
      if (modalRoute != null && !modalRoute.isCurrent) return;
      if (_searchFocusNode.canRequestFocus && !_searchFocusNode.hasFocus) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  /// Flujo interactivo Fase 4: Al seleccionar cualquier artículo del catálogo o [F1],
  /// si es un Producto Físico despliega `ProductOrServiceActionDialog` ("Solo Producto [Enter]" vs "Aplicar Servicio").
  Future<void> _handleSelectedCatalogItem(Product product) async {
    if (product.esServicio || product.id == 'ART-COMUN') {
      await _tryAddProduct(product);
      return;
    }

    final double reservedInCart = widget.cartController.getReservedQuantityInCart(product.id);
    if (!mounted) return;

    final result = await ProductOrServiceActionDialog.show(
      context: context,
      product: product,
      salesRepository: widget.cartController.salesRepository,
      initialClientTier: widget.cartController.selectedClientTier,
      reservedInCart: reservedInCart,
    );

    if (result == null || !mounted) {
      _refocusSearch();
      return;
    }

    if (result.isDirectProduct) {
      await _tryAddProduct(product, quantity: 1.0);
      return;
    }

    final service = result.selectedService;
    if (service == null) {
      _refocusSearch();
      return;
    }

    final double insumoQty = result.insumoQuantityToDeduct;
    final double totalRequired = reservedInCart + insumoQty;

    // Validación Soft-Stop del stock físico de la llave/insumo utilizado
    if (insumoQty > 0 && totalRequired > product.stockActual) {
      if (!mounted) return;
      final decision = await InsufficientStockDialog.show(
        context: context,
        productName: '${product.nombre} (Insumo para ${service.nombre})',
        currentStock: product.stockActual,
        requestedQuantity: totalRequired,
        location: product.ubicacion,
      );

      if (decision == InsufficientStockDecision.allowNegative) {
        widget.cartController.addDynamicServiceItem(
          service: service,
          insumo: product,
          precioCobrado: result.servicePrice,
          etiquetaPrecio: result.priceTierLabel,
          cantidadInsumoConsumida: insumoQty,
        );
      } else if (decision == InsufficientStockDecision.adjustToLimit) {
        final double remaining = product.stockActual - reservedInCart;
        if (remaining <= 0) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Operación cancelada: Sin existencias disponibles de "${product.nombre}" para el servicio.'),
                backgroundColor: Colors.orange.shade800,
                duration: const Duration(seconds: 2),
              ),
            );
          }
        } else {
          widget.cartController.addDynamicServiceItem(
            service: service,
            insumo: product,
            precioCobrado: result.servicePrice,
            etiquetaPrecio: result.priceTierLabel,
            cantidadInsumoConsumida: remaining,
          );
        }
      }
    } else {
      widget.cartController.addDynamicServiceItem(
        service: service,
        insumo: product,
        precioCobrado: result.servicePrice,
        etiquetaPrecio: result.priceTierLabel,
        cantidadInsumoConsumida: insumoQty,
      );
    }

    _refocusSearch();
  }

  Future<void> _tryAddProduct(Product product, {double quantity = 1.0}) async {
    // Consultar existencia fresca en SQLite local para garantizar Soft-Stop exacto en modo offline
    final freshProd = await widget.cartController.salesRepository.findProductById(product.id) ?? product;
    widget.cartController.cacheProduct(freshProd);

    final existingIndex = widget.cartController.items.indexWhere(
      (i) => i.productoId == freshProd.id && !i.hasDynamicInsumo,
    );
    final double currentInCart = freshProd.esServicio
        ? (existingIndex != -1 ? widget.cartController.items[existingIndex].cantidad : 0.0)
        : widget.cartController.getReservedQuantityInCart(freshProd.id);
    final double targetTotal = currentInCart + quantity;

    final effectiveStock = await widget.cartController.getEffectiveStockForProduct(freshProd);

    if (effectiveStock != double.infinity && targetTotal > effectiveStock) {
      if (!mounted) return;
      final decision = await InsufficientStockDialog.show(
        context: context,
        productName: freshProd.nombre,
        currentStock: effectiveStock,
        requestedQuantity: targetTotal,
        location: freshProd.ubicacion,
      );

      if (decision == InsufficientStockDecision.allowNegative) {
        widget.cartController.addProduct(freshProd, quantity: quantity);
      } else if (decision == InsufficientStockDecision.adjustToLimit) {
        final double otherReserved = !freshProd.esServicio
            ? (currentInCart - (existingIndex != -1 ? widget.cartController.items[existingIndex].cantidad : 0.0))
            : 0.0;
        final double maxDirectAllowed = effectiveStock - otherReserved;

        if (maxDirectAllowed <= 0) {
          if (existingIndex != -1) {
            widget.cartController.removeItem(widget.cartController.items[existingIndex].id);
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Operación cancelada: No se agregó "${freshProd.nombre}" por falta de existencias.'),
                backgroundColor: Colors.orange.shade800,
                duration: const Duration(seconds: 2),
              ),
            );
          }
        } else {
          if (existingIndex != -1) {
            widget.cartController.updateQuantity(widget.cartController.items[existingIndex].id, maxDirectAllowed);
          } else {
            widget.cartController.addProduct(freshProd, quantity: maxDirectAllowed);
          }
        }
      }
    } else {
      widget.cartController.addProduct(freshProd, quantity: quantity);
    }
    _refocusSearch();
  }

  Future<void> _tryUpdateQuantity(SaleDetailItem item, double newQuantity) async {
    if (newQuantity <= 0) {
      widget.cartController.removeItem(item.id);
      _refocusSearch();
      return;
    }

    // Si es un servicio con insumo dinámico vinculado, validar el stock físico fresco en SQLite
    if (item.hasDynamicInsumo) {
      final insumoId = item.insumoUtilizadoId!;
      Product? insumo = await widget.cartController.salesRepository.findProductById(insumoId);
      if (insumo != null) {
        widget.cartController.cacheProduct(insumo);
      } else {
        insumo = widget.cartController.getProductFromCache(insumoId);
      }
      final double stockInsumo = insumo?.stockActual ?? item.stockDisponible;
      final double factor = item.cantidad > 0 ? (item.cantidadInsumoConsumida / item.cantidad) : 1.0;
      final double projectedLineInsumo = newQuantity * factor;
      final double otherReserved =
          widget.cartController.getReservedQuantityInCart(insumoId) - item.cantidadInsumoConsumida;
      final double totalRequired = otherReserved + projectedLineInsumo;

      if (factor > 0 && totalRequired > stockInsumo) {
        if (!mounted) return;
        final decision = await InsufficientStockDialog.show(
          context: context,
          productName: '${item.insumoUtilizadoNombre ?? insumoId} (Insumo)',
          currentStock: stockInsumo,
          requestedQuantity: totalRequired,
          location: item.ubicacion,
        );

        if (decision == InsufficientStockDecision.allowNegative) {
          widget.cartController.updateQuantity(item.id, newQuantity);
        } else if (decision == InsufficientStockDecision.adjustToLimit) {
          final double maxInsumoForLine = stockInsumo - otherReserved;
          final double maxServiceQty = factor > 0 ? (maxInsumoForLine / factor).floorToDouble() : newQuantity;
          if (maxServiceQty <= 0) {
            widget.cartController.removeItem(item.id);
          } else {
            widget.cartController.updateQuantity(item.id, maxServiceQty);
          }
        }
      } else {
        widget.cartController.updateQuantity(item.id, newQuantity);
      }
      _refocusSearch();
      return;
    }

    Product? prod = await widget.cartController.salesRepository.findProductById(item.productoId);
    if (prod != null) {
      widget.cartController.cacheProduct(prod);
    } else {
      prod = widget.cartController.getProductFromCache(item.productoId);
    }

    final double effectiveStock = prod != null
        ? await widget.cartController.getEffectiveStockForProduct(prod)
        : item.stockDisponible;

    final double otherReserved = (prod != null && !prod.esServicio)
        ? (widget.cartController.getReservedQuantityInCart(item.productoId) - item.cantidad).clamp(0.0, double.infinity)
        : 0.0;
    final double totalRequired = otherReserved + newQuantity;

    if (effectiveStock != double.infinity && totalRequired > effectiveStock) {
      if (!mounted) return;
      final decision = await InsufficientStockDialog.show(
        context: context,
        productName: item.nombre,
        currentStock: effectiveStock,
        requestedQuantity: totalRequired,
        location: item.ubicacion,
      );

      if (decision == InsufficientStockDecision.allowNegative) {
        widget.cartController.updateQuantity(item.id, newQuantity);
      } else if (decision == InsufficientStockDecision.adjustToLimit) {
        final double maxAllowedForLine = effectiveStock - otherReserved;
        if (maxAllowedForLine <= 0) {
          widget.cartController.removeItem(item.id);
        } else {
          widget.cartController.updateQuantity(item.id, maxAllowedForLine);
        }
      }
    } else {
      widget.cartController.updateQuantity(item.id, newQuantity);
    }
    _refocusSearch();
  }

  Future<void> _tryIncrementQuantity(SaleDetailItem item) async {
    await _tryUpdateQuantity(item, item.cantidad + 1.0);
  }

  Future<void> _tryIncrementLastItem() async {
    if (widget.cartController.items.isNotEmpty) {
      await _tryIncrementQuantity(widget.cartController.items.last);
    }
  }

  Future<void> _handleBarcodeScan(String input) async {
    final text = input.trim();
    if (text.isEmpty) return;

    _searchController.clear();

    // Consulta inteligente por código exacto, SKU o coincidencia con comodín %
    final results = await widget.cartController.scanOrSearchProduct(text);

    if (!mounted) return;

    if (results.length == 1) {
      await _handleSelectedCatalogItem(results.first);
    } else if (results.length > 1) {
      await _openAdvancedProductSearch(initialQuery: text);
    } else if (results.isEmpty) {
      final wantsToAdd = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Producto no encontrado'),
          content: Text('El término o código "$text" no existe en el catálogo local.\n\n¿Deseas darlo de alta rápidamente?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F4E79), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true), 
              child: const Text('Agregar Producto'),
            ),
          ],
        ),
      );

      if (wantsToAdd == true && mounted) {
        final productRepo = ProductRepository(); 
        final newProduct = await QuickProductFormDialog.show(context, text, productRepo);
        
        if (newProduct != null && mounted) {
          await _handleSelectedCatalogItem(newProduct);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Producto guardado y agregado al ticket.'), backgroundColor: Colors.green),
            );
          }
        }
      }
    }
    
    _refocusSearch();
  }

  void _openShiftCutModal() {
    ShiftCutDialog.show(
      context,
      widget.shiftController,
      printerService: widget.printerService,
      currentUserName: _currentCashierLabel,
    );
  }

  void _openInventoryView() {
    _switchModule(3);
  }

  /// Abre el modal de cotización digital (F8)
  void _openQuoteDialog() {
    if (widget.cartController.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El ticket está vacío. Agrega artículos antes de cotizar.'),
          duration: Duration(seconds: 2),
        ),
      );
      _refocusSearch();
      return;
    }

    QuoteDialog.show(
      context,
      items: widget.cartController.items,
      subtotal: widget.cartController.subtotal,
      descuentoTotal: widget.cartController.descuentoTotal,
      total: widget.cartController.total,
      nombreNegocio: _currentBusinessName,
      leyendaNegocio: _currentBusinessSubtitle,
      logoBase64: _currentLogoBase64,
      pdfSaveDirectory: _pdfSaveDirectory,
      clienteNombre: widget.cartController.selectedClientName,
      printerService: widget.printerService,
    ).then((_) => _refocusSearch());
  }

  /// Diálogo ágil para edición manual exacta de cantidades
  Future<void> _showQuantityDialog(SaleDetailItem item) async {
    final controller = TextEditingController(
      text: item.cantidad.toStringAsFixed(item.cantidad % 1 == 0 ? 0 : 3),
    );

    final newQty = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        title: Text('Modificar Cantidad: ${item.nombre}', style: const TextStyle(fontSize: 16)),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 320,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
          ),
          child: SingleChildScrollView(
            child: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,3}'))],
            decoration: const InputDecoration(
              labelText: 'Nueva Cantidad',
              border: OutlineInputBorder(),
              suffixText: 'piezas',
            ),
            onSubmitted: (val) {
              final parsed = double.tryParse(val);
              Navigator.pop(ctx, parsed);
            },
          ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F4E79), foregroundColor: Colors.white),
            onPressed: () {
              final parsed = double.tryParse(controller.text);
              Navigator.pop(ctx, parsed);
            },
            child: const Text('Aceptar'),
          ),
        ],
      ),
    );

    if (newQty != null) {
      await _tryUpdateQuantity(item, newQty);
    }
    _refocusSearch();
  }

  void _triggerCheckout() async {
    if (widget.cartController.isEmpty) return;

    // Disparador 4: Validar cierre automático por cambio de día antes de abrir cobro
    await _runAutoCloseCheckIfNeeded(promptOpenShift: false);
    if (!mounted) return;

    if (!widget.shiftController.hasActiveShift) {
      final opened = await OpenShiftDialog.show(
        context,
        widget.shiftController,
        usuarioId: _currentCashierLabel,
      );
      if (!opened) return;
    }

    if (!mounted) return;

    final currentItemsSnapshot = List<SaleDetailItem>.from(widget.cartController.items);
    final currentClientNameSnapshot = widget.cartController.selectedClientName;
    final currentSubtotal = widget.cartController.subtotal;
    final currentDescuento = widget.cartController.descuentoTotal;
    final currentTotalBeforeCheckout = widget.cartController.total;
    final activeShiftId = widget.shiftController.activeShiftId;

    final checkoutResult = await showDialog<CheckoutResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CheckoutDialog(
        cartController: widget.cartController,
        corteCajaId: activeShiftId,
      ),
    );

    if (checkoutResult != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cobro Exitoso. Cambio: \$${checkoutResult.cambio.toStringAsFixed(2)}'),
          backgroundColor: const Color(0xFF2E7D32),
          duration: const Duration(seconds: 3),
        ),
      );

      final folioTicket = (checkoutResult.folioTicket != null && checkoutResult.folioTicket!.trim().isNotEmpty)
          ? checkoutResult.folioTicket!.trim()
          : 'TK-${DateTime.now().millisecondsSinceEpoch.toString().safeSub(7)}';

      final cfg = await BusinessConfig.ensureLoaded(dbHelper: widget.dbHelper);
      final double resolvedTotal = checkoutResult.totalFinal > 0
          ? checkoutResult.totalFinal
          : (currentTotalBeforeCheckout + checkoutResult.ajusteRedondeo);
      final ticketData = TicketPrintData.fromBusinessConfig(
        config: cfg,
        fallbackNegocioNombre: widget.nombreNegocio,
        esCopia: false,
        folio: folioTicket,
        fecha: DateTime.now(),
        cajero: _currentCashierLabel,
        turnoId: activeShiftId,
        clienteNombre: currentClientNameSnapshot,
        items: currentItemsSnapshot,
        subtotal: currentSubtotal,
        descuentoTotal: currentDescuento,
        total: resolvedTotal,
        ajusteRedondeo: checkoutResult.ajusteRedondeo,
        pagos: checkoutResult.pagos.isNotEmpty
            ? checkoutResult.pagos
            : [
                PaymentMethodBreakdown(metodo: 'Liquidado', monto: resolvedTotal),
              ],
        montoRecibido: checkoutResult.montoRecibido,
        cambio: checkoutResult.cambio,
        notasTicket: checkoutResult.notasTicket,
      );

      final res = await widget.printerService.printSaleTicketAsync(
        ticketData,
        openCashDrawer: cfg.ticketAbrirCajon,
      );

      if (mounted) {
        PrinterService.showPrintResultFeedback(context, res);
      }

      // Disparar sincronización inmediata de la venta y actualizar alertas
      widget.syncWorker.triggerSyncNow();
      widget.alertsController.loadAlerts(silent: true);
    }

    _refocusSearch();
  }

  Future<void> _handleHoldSaleWithAlias() async {
    if (widget.cartController.isEmpty) return;

    final defaultAlias = 'Ticket #${widget.cartController.heldSales.length + 1} - ${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}';
    final aliasController = TextEditingController(text: defaultAlias);
    aliasController.selection = TextSelection(baseOffset: 0, extentOffset: defaultAlias.length);

    final alias = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        title: const Row(
          children: [
            Icon(Icons.pause_circle_outline, color: Color(0xFF1F4E79)),
            SizedBox(width: 8),
            Text('Pausar Ticket [F6]', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 420,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
          ),
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Nombre o referencia del ticket:\n(ej. Sr. Juan - Jetta Rojo, Mostrador 2)',
              style: TextStyle(fontSize: 13, color: Colors.black87),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: aliasController,
              autofocus: true,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                hintText: 'Referencia / Nombre del cliente',
              ),
              onSubmitted: (val) {
                Navigator.of(ctx).pop(val.trim().isEmpty ? defaultAlias : val.trim());
              },
            ),
          ],
        ),
      ),
      ),
      actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar [Esc]'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1F4E79),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final val = aliasController.text.trim();
              Navigator.of(ctx).pop(val.isEmpty ? defaultAlias : val);
            },
            child: const Text('Pausar Ticket [Enter]'),
          ),
        ],
      ),
    );

    if (alias != null && alias.isNotEmpty) {
      widget.cartController.holdCurrentSale(alias: alias);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Venta pausada como "$alias". Presiona F7 para reanudar.'),
            backgroundColor: const Color(0xFFE65100),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
    _refocusSearch();
  }

  void _showHeldSalesModal() {
    final held = widget.cartController.heldSales;
    if (held.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay ventas en espera.'), duration: Duration(seconds: 2)),
      );
      _refocusSearch();
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: SizedBox(
          width: 580,
          child: AnimatedBuilder(
            animation: widget.cartController,
            builder: (ctx, _) {
              final heldList = widget.cartController.heldSales;
              if (heldList.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_circle_outline, color: Colors.green, size: 48),
                      const SizedBox(height: 12),
                      const Text('No hay tickets en espera', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      const Text('Todos los tickets aparcados han sido atendidos o descartados.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cerrar'),
                      ),
                    ],
                  ),
                );
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    decoration: const BoxDecoration(
                      color: Color(0xFFE65100),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.pause_circle_outline, color: Colors.white, size: 24),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Tickets en Espera [F7] (${heldList.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white, size: 20),
                          tooltip: 'Cerrar [ESC]',
                          onPressed: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: heldList.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (c, idx) {
                        final sale = heldList[idx];
                        final total = sale.items.fold<double>(0.0, (acc, it) => acc + it.totalLinea);
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          leading: CircleAvatar(
                            radius: 18,
                            backgroundColor: const Color(0xFFE65100).withValues(alpha: 0.15),
                            child: Text(
                              '${idx + 1}',
                              style: const TextStyle(
                                color: Color(0xFFE65100),
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  sale.alias,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '\$${total.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: Color(0xFF2E7D32),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4.0),
                            child: Row(
                              children: [
                                const Icon(Icons.access_time, size: 13, color: Colors.blueGrey),
                                const SizedBox(width: 4),
                                Text(
                                  'Pausado: ${sale.heldAt.hour.toString().padLeft(2, '0')}:${sale.heldAt.minute.toString().padLeft(2, '0')}',
                                  style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                                ),
                                const SizedBox(width: 10),
                                const Icon(Icons.person_outline, size: 13, color: Colors.blueGrey),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    '${sale.clientName} (${sale.clientTier}) · ${sale.items.length} arts.',
                                    style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1F4E79),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  elevation: 0,
                                ),
                                icon: const Icon(Icons.play_arrow, size: 16),
                                label: const Text('Reanudar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                onPressed: () {
                                  widget.cartController.resumeSale(idx);
                                  Navigator.of(ctx).pop();
                                  _refocusSearch();
                                },
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                                tooltip: 'Descartar ticket en espera',
                                onPressed: () async {
                                  final confirm = await showDialog<bool>(
                                    context: ctx,
                                    builder: (confirmCtx) => AlertDialog(
                                      title: const Text('¿Descartar Ticket?'),
                                      content: Text('Se eliminará "${sale.alias}" con ${sale.items.length} artículos por \$${total.toStringAsFixed(2)}. Esta acción no se puede deshacer.'),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.of(confirmCtx).pop(false),
                                          child: const Text('Conservar'),
                                        ),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.red,
                                            foregroundColor: Colors.white,
                                          ),
                                          onPressed: () => Navigator.of(confirmCtx).pop(true),
                                          child: const Text('Descartar'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    widget.cartController.discardHeldSale(idx);
                                  }
                                },
                              ),
                            ],
                          ),
                          onTap: () {
                            widget.cartController.resumeSale(idx);
                            Navigator.of(ctx).pop();
                            _refocusSearch();
                          },
                        );
                      },
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                      border: Border(top: BorderSide(color: Colors.grey.shade200)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close, size: 18),
                          label: const Text('Cerrar [ESC]'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ).then((_) => _refocusSearch());
  }

  Future<void> _openAdvancedProductSearch({String initialQuery = ''}) async {
    final selectedProduct = await AdvancedProductSearchDialog.show(
      context: context,
      salesRepository: widget.cartController.salesRepository,
      initialQuery: initialQuery,
    );
    if (selectedProduct != null && mounted) {
      await _handleSelectedCatalogItem(selectedProduct);
    }
    _refocusSearch();
  }

  Future<void> _openCashMovement() async {
    if (!widget.shiftController.hasActiveShift) {
      final opened = await OpenShiftDialog.show(
        context,
        widget.shiftController,
        usuarioId: _currentCashierLabel,
      );
      if (!opened) return;
    }
    if (mounted) {
      await CashMovementDialog.show(context, widget.shiftController);
      _refocusSearch();
    }
  }



  Future<void> _showPriceTierMenu(SaleDetailItem item) async {
    if (item.productoId == 'ART-COMUN') return;

    final prod = await widget.cartController.salesRepository.findProductById(item.productoId) ??
        await widget.cartController.salesRepository.findProductByBarcodeOrSku(item.sku ?? item.productoId);
    if (!mounted) return;

    await UnifiedPricingDialog.show(
      context: context,
      cartController: widget.cartController,
      item: item,
      product: prod,
      isGlobal: false,
    );
    _refocusSearch();
  }

  void _handleLogout() {
    widget.authController.logout();
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.f1): ModuleVentasIntent(),
        SingleActivator(LogicalKeyboardKey.f2): ModuleClientesIntent(),
        SingleActivator(LogicalKeyboardKey.f3): ModuleProductosIntent(),
        SingleActivator(LogicalKeyboardKey.f4): ModuleInventarioIntent(),
        SingleActivator(LogicalKeyboardKey.f5): ModuleHistorialIntent(),
        SingleActivator(LogicalKeyboardKey.f6): HoldSaleIntent(),
        SingleActivator(LogicalKeyboardKey.f7): ViewHeldSalesIntent(),
        SingleActivator(LogicalKeyboardKey.f8): QuoteIntent(),
        SingleActivator(LogicalKeyboardKey.f9): CashMovementIntent(),
        SingleActivator(LogicalKeyboardKey.f10): CommonArticleIntent(),
        SingleActivator(LogicalKeyboardKey.f11): ShiftCutIntent(),
        SingleActivator(LogicalKeyboardKey.f12): CheckoutIntent(),
        SingleActivator(LogicalKeyboardKey.delete, alt: true): ClearCartIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          ModuleVentasIntent: CallbackAction<ModuleVentasIntent>(onInvoke: (_) {
            if (_activeModuleIndex != 0) {
              _switchModule(0);
            } else {
              _openAdvancedProductSearch();
            }
            return null;
          }),
          ModuleClientesIntent: CallbackAction<ModuleClientesIntent>(onInvoke: (_) {
            _switchModule(1);
            return null;
          }),
          ModuleProductosIntent: CallbackAction<ModuleProductosIntent>(onInvoke: (_) {
            _switchModule(2);
            return null;
          }),
          ModuleInventarioIntent: CallbackAction<ModuleInventarioIntent>(onInvoke: (_) {
            _openInventoryView();
            return null;
          }),
          ModuleHistorialIntent: CallbackAction<ModuleHistorialIntent>(onInvoke: (_) {
            _openSalesHistory();
            return null;
          }),
          ShiftCutIntent: CallbackAction<ShiftCutIntent>(onInvoke: (_) {
            _openShiftCutModal();
            return null;
          }),
          HoldSaleIntent: CallbackAction<HoldSaleIntent>(onInvoke: (_) {
            _handleHoldSaleWithAlias();
            return null;
          }),
          ViewHeldSalesIntent: CallbackAction<ViewHeldSalesIntent>(onInvoke: (_) {
            _showHeldSalesModal();
            return null;
          }),
          QuoteIntent: CallbackAction<QuoteIntent>(onInvoke: (_) {
            _openQuoteDialog();
            return null;
          }),
          CashMovementIntent: CallbackAction<CashMovementIntent>(onInvoke: (_) {
            _openCashMovement();
            return null;
          }),
          CommonArticleIntent: CallbackAction<CommonArticleIntent>(onInvoke: (_) {
            CommonArticleDialog.show(context, widget.cartController).then((_) => _refocusSearch());
            return null;
          }),
          CheckoutIntent: CallbackAction<CheckoutIntent>(onInvoke: (_) {
            if (_activeModuleIndex != 0) _switchModule(0);
            _triggerCheckout();
            return null;
          }),
          ClearCartIntent: CallbackAction<ClearCartIntent>(onInvoke: (_) {
            widget.cartController.clearCart();
            _refocusSearch();
            return null;
          }),
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (node, event) {
            if (_activeModuleIndex != 0) return KeyEventResult.ignored;
            // Manejo de teclas '+' y '-' para modificar ágilmente el último ítem
            if (event is KeyDownEvent) {
              if (event.logicalKey == LogicalKeyboardKey.numpadAdd ||
                  (event.character == '+' && _searchController.text.isEmpty)) {
                _tryIncrementLastItem();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.numpadSubtract ||
                  (event.character == '-' && _searchController.text.isEmpty)) {
                widget.cartController.decrementLastItem();
                return KeyEventResult.handled;
              }
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            key: _scaffoldKey,
            drawer: _buildAppDrawer(),
            backgroundColor: const Color(0xFFECEFF1),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isMobile = constraints.maxWidth < 600;
                  final isWide = constraints.maxWidth >= 900;
                  return Column(
                    children: [
                      // Barra Superior de Módulos (App Shell estilo Eleventa Modernizado)
                      _buildTopAppShellBar(isMobile: isMobile),
                      Expanded(
                        child: IndexedStack(
                          index: _activeModuleIndex,
                          children: [
                            // 0: Ventas (F1)
                            _buildVentasWorkspace(isWide, isMobile, constraints),
                            // 1: Clientes (F2)
                            _loadedModules.contains(1)
                                ? ClientsScreen(
                                    shiftController: widget.shiftController,
                                    showAppBar: false,
                                  )
                                : const SizedBox.shrink(),
                            // 2: Productos (F3)
                            _loadedModules.contains(2)
                                ? InventoryScreen(
                                    apiClient: widget.inventoryApiClient,
                                    authController: widget.authController,
                                    initialTabIndex: 0,
                                    showAppBar: false,
                                  )
                                : const SizedBox.shrink(),
                            // 3: Inventario (F4)
                            _loadedModules.contains(3)
                                ? InventoryScreen(
                                    apiClient: widget.inventoryApiClient,
                                    authController: widget.authController,
                                    initialTabIndex: 1,
                                    showAppBar: false,
                                  )
                                : const SizedBox.shrink(),
                            // 4: Historial / Facturas
                            _loadedModules.contains(4)
                                ? SalesHistoryScreen(
                                    authController: widget.authController,
                                    printerService: widget.printerService,
                                    activeShiftId: widget.shiftController.activeShiftId,
                                    isActive: _activeModuleIndex == 4,
                                    showAppBar: false,
                                  )
                                : const SizedBox.shrink(),
                            // 5: Configuración
                            _loadedModules.contains(5)
                                ? SettingsScreen(
                                    authController: widget.authController,
                                    printerService: widget.printerService,
                                    cartController: widget.cartController,
                                    showAppBar: false,
                                    onSettingsSaved: _loadBusinessBranding,
                                    dbHelper: widget.dbHelper,
                                    userRepository: widget.userRepository,
                                  )
                                : const SizedBox.shrink(),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVentasWorkspace(bool isWide, bool isMobile, BoxConstraints constraints) {
    if (isMobile) {
      return _buildMobileVentasWorkspace();
    }
    return Column(
      children: [
        _buildHeaderBar(),
        Expanded(
          child: isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 7, child: _buildActiveTicketTable()),
                    SizedBox(
                      width: (constraints.maxWidth * 0.28).clamp(300.0, 360.0),
                      child: SingleChildScrollView(
                        child: _buildRightLiquidationPanel(),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    Expanded(child: _buildActiveTicketTable()),
                    _buildCompactLiquidationBar(),
                  ],
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // BARRA SUPERIOR DE MÓDULOS PRINCIPALES (APP SHELL ESTILO ELEVENTA)
  // ---------------------------------------------------------------------------
  Widget _buildTopAppShellBar({bool isMobile = false}) {
    if (isMobile) {
      return Container(
        height: 52,
        color: const Color(0xFF1F4E79),
        padding: const EdgeInsets.symmetric(horizontal: 4.0),
        child: Row(
          children: [
            Builder(
              builder: (ctx) => IconButton(
                icon: const Icon(Icons.menu, color: Colors.white, size: 24),
                tooltip: 'Menú de navegación',
                onPressed: () {
                  if (_scaffoldKey.currentState != null) {
                    _scaffoldKey.currentState!.openDrawer();
                  } else {
                    Scaffold.of(ctx).openDrawer();
                  }
                },
              ),
            ),
            if (_currentLogoBase64 != null && _currentLogoBase64!.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.memory(
                  base64Decode(_currentLogoBase64!),
                  width: 26,
                  height: 26,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 20),
                ),
              )
            else
              const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _currentBusinessName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  letterSpacing: 0.5,
                ),
              ),
            ),
            SyncStatusBadge(syncWorker: widget.syncWorker, onDarkBackground: true),
            IconButton(
              icon: const Icon(Icons.lock_outline, color: Color(0xFFFF8A80), size: 20),
              tooltip: 'Bloquear Terminal / Salir',
              onPressed: _handleLogout,
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 950;

        return Container(
          height: 52,
          color: const Color(0xFF1F4E79),
          padding: const EdgeInsets.symmetric(horizontal: 12.0),
          child: Row(
            children: [
              // Logo + Nombre y Leyenda del Negocio (a la izquierda, compacto)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_currentLogoBase64 != null && _currentLogoBase64!.isNotEmpty)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.memory(
                        base64Decode(_currentLogoBase64!),
                        width: 30,
                        height: 30,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 22),
                      ),
                    )
                  else
                    const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 22),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isCompact ? 140 : 250),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _currentBusinessName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            letterSpacing: 0.5,
                          ),
                        ),
                        if (!isCompact)
                          Text(
                            _currentBusinessSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFFFB74D),
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 10),
              const VerticalDivider(color: Colors.white24, indent: 12, endIndent: 12),
              const SizedBox(width: 6),

              // Pestañas Principales (Ventas, Productos, Historial, Configuración, Corte)
              // Protegido con SingleChildScrollView para garantizar que JAMÁS se oculte Configuración
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _buildModuleNavButton(
                        index: 0,
                        icon: Icons.shopping_cart_outlined,
                        label: 'F1 Ventas',
                      ),
                      const SizedBox(width: 4),
                      _buildModuleNavButton(
                        index: 2,
                        icon: Icons.sell_outlined,
                        label: 'F3 Productos',
                      ),
                      const SizedBox(width: 4),
                      _buildModuleNavButton(
                        index: 4,
                        icon: Icons.receipt_long_outlined,
                        label: 'Historial',
                      ),
                      const SizedBox(width: 4),
                      _buildModuleNavButton(
                        index: 5,
                        icon: Icons.settings_outlined,
                        label: 'Configuración',
                      ),
                      const SizedBox(width: 4),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFFFB74D),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.monetization_on_outlined, size: 16),
                        label: const Text(
                          '🧮 Corte',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        onPressed: _openShiftCutModal,
                      ),
                    ],
                  ),
                ),
              ),

              // Indicadores del Extremo Derecho
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Usuario activo (👤 Sesión: Nombre sin redundancias)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.person, size: 15, color: Colors.white70),
                        const SizedBox(width: 5),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: isCompact ? 90 : 160),
                          child: Text(
                            widget.authController.currentUser?.nombre ?? widget.usuarioId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),

                  // Alertas Predictivas
                  StockAlertsButton(alertsController: widget.alertsController),
                  const SizedBox(width: 6),

                  // Sincronización Outbox
                  SyncStatusBadge(syncWorker: widget.syncWorker, onDarkBackground: true),
                  const SizedBox(width: 4),

                  // Bloqueo / Salir
                  IconButton(
                    icon: const Icon(Icons.lock_outline, color: Color(0xFFFF8A80), size: 20),
                    tooltip: 'Bloquear Terminal / Salir',
                    onPressed: _handleLogout,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildModuleNavButton({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _activeModuleIndex == index;
    final isLocked = index == 5 && !widget.authController.canAccessSettings;
    return Material(
      color: isSelected ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _switchModule(index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isLocked ? Icons.lock_outline : icon,
                size: 18,
                color: isSelected
                    ? const Color(0xFF1F4E79)
                    : (isLocked ? Colors.white54 : Colors.white),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: isSelected
                      ? const Color(0xFF1F4E79)
                      : (isLocked ? Colors.white54 : Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // BARRA DE VENTAS DESATURADA (F1 VENTAS)
  // ---------------------------------------------------------------------------
  Widget _buildHeaderBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 1150;

        Widget clientButton = AnimatedBuilder(
          animation: widget.cartController,
          builder: (context, _) {
            final isPublic = widget.cartController.selectedClientId == 'PUBLICO-GRAL';
            final tier = widget.cartController.selectedClientTier;
            final isSpecialTier = tier != 'Público';

            return ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isCompact ? 140 : 160, minWidth: 90),
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isPublic ? Colors.white : const Color(0xFFE8F5E9),
                  foregroundColor: const Color(0xFF1F4E79),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  side: BorderSide(
                    color: isPublic ? const Color(0xFFCFD8DC) : const Color(0xFF2E7D32),
                    width: isPublic ? 1.0 : 1.5,
                  ),
                  elevation: 0,
                ),
                onPressed: () async {
                  final selectedClient = await ClientSelectionDialog.show(
                    context,
                    onNavigateToClientsModule: () {
                      _switchModule(1);
                    },
                  );
                  if (!mounted) return;
                  if (selectedClient != null) {
                    widget.cartController.setClient(
                      selectedClient.id,
                      selectedClient.nombre,
                      tier: selectedClient.tarifaPreferencial,
                    );
                  }
                  await Future.delayed(const Duration(milliseconds: 100));
                  if (mounted) _refocusSearch();
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isPublic ? Icons.storefront : Icons.person,
                      size: 18,
                      color: isPublic ? const Color(0xFF1F4E79) : const Color(0xFF2E7D32),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.cartController.selectedClientName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (isSpecialTier)
                            Text(
                              'Tarifa: $tier',
                              style: const TextStyle(fontSize: 10, color: Color(0xFF0D47A1), fontWeight: FontWeight.bold),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.arrow_drop_down, size: 18, color: Colors.blueGrey),
                  ],
                ),
              ),
            );
          },
        );

        Widget searchField = TextField(
          controller: _searchController,
          focusNode: _searchFocusNode,
          textInputAction: TextInputAction.go,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          decoration: InputDecoration(
            isDense: true,
            hintText: isCompact
                ? context.buttonLabel(desktop: 'Buscar por clave, barra o nombre... [F1]', compact: 'Buscar por clave, barra o nombre...')
                : context.buttonLabel(desktop: 'Clave/SKU, Barra, Nombre o con % (ej. %jetta, %phillips)... [F1]', compact: 'Clave/SKU, Barra o Nombre...'),
            prefixIcon: const Icon(Icons.search, color: Color(0xFF1F4E79)),
            border: const OutlineInputBorder(),
            filled: true,
            fillColor: const Color(0xFFF9FAFB),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      _refocusSearch();
                    },
                  )
                : null,
          ),
          onSubmitted: _handleBarcodeScan,
        );

        Widget quickButtons = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Buscar [F1]
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1F4E79),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  elevation: 0,
                ),
                icon: const Icon(Icons.search, size: 15),
                label: Text(
                  context.buttonLabel(desktop: 'Buscar [F1]', compact: 'Buscar'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
                onPressed: _openAdvancedProductSearch,
              ),
              const SizedBox(width: 4),

              // Art. Común
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1F4E79),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  side: const BorderSide(color: Color(0xFFCFD8DC)),
                ),
                icon: const Icon(Icons.add_shopping_cart, size: 15),
                label: Text(
                  context.buttonLabel(desktop: '[F10] Común', compact: 'Art. Común'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
                onPressed: () {
                  CommonArticleDialog.show(context, widget.cartController).then((_) => _refocusSearch());
                },
              ),
              const SizedBox(width: 4),

              // Entradas / Salidas
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1F4E79),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  side: const BorderSide(color: Color(0xFFCFD8DC)),
                ),
                icon: const Icon(Icons.swap_horiz, size: 15),
                label: Text(
                  context.buttonLabel(desktop: '[F9] E/S Caja', compact: 'E/S Caja'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
                onPressed: _openCashMovement,
              ),
              const SizedBox(width: 4),

              // Pausar [F6]
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFE65100),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  side: const BorderSide(color: Color(0xFFFFCC80)),
                ),
                icon: const Icon(Icons.pause_circle_outline, size: 15),
                label: Text(
                  context.buttonLabel(desktop: 'Pausar [F6]', compact: 'Pausar'),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
                onPressed: _handleHoldSaleWithAlias,
              ),
              const SizedBox(width: 4),

              // Pausados (N) [F7]
              AnimatedBuilder(
                animation: widget.cartController,
                builder: (context, _) {
                  final count = widget.cartController.heldSalesCount;
                  return ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: count > 0 ? const Color(0xFFE65100) : Colors.grey.shade200,
                      foregroundColor: count > 0 ? Colors.white : Colors.black54,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      elevation: count > 0 ? 1 : 0,
                    ),
                    icon: const Icon(Icons.folder_open, size: 15),
                    label: Text(
                      context.buttonLabel(desktop: 'Pausados ($count) [F7]', compact: 'Pausados ($count)'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                    ),
                    onPressed: _showHeldSalesModal,
                  );
                },
              ),
            ],
          ),
        );

        if (isCompact) {
          return Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    clientButton,
                    const SizedBox(width: 8),
                    Expanded(child: searchField),
                  ],
                ),
                const SizedBox(height: 6),
                quickButtons,
              ],
            ),
          );
        }

        return Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
          child: Row(
            children: [
              clientButton,
              const SizedBox(width: 12),
              Expanded(child: searchField),
              const SizedBox(width: 10),
              quickButtons,
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TABLA VISOR DEL TICKET ACTIVO (CONTROL RÁPIDO DE CANTIDADES Y UBICACIÓN)
  // ---------------------------------------------------------------------------
  Widget _buildActiveTicketTable() {
    return AnimatedBuilder(
      animation: widget.cartController,
      builder: (context, _) {
        final items = widget.cartController.items;

        if (items.isEmpty) {
          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.shopping_cart_outlined, size: 64, color: Color(0xFF9E9E9E)),
                SizedBox(height: 12),
                Text(
                  'El ticket está vacío\nEscanea o busca por clave de llave, transponder o servicio.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF757575), fontSize: 15),
                ),
              ],
            ),
          );
        }

        return Container(
          margin: const EdgeInsets.all(12.0),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFCFD8DC)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            children: [
              // Encabezado de la Tabla
              Container(
                color: const Color(0xFF1F4E79),
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                child: Row(
                  children: [
                    const SizedBox(width: 130, child: Text('CANT.', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                    const Expanded(child: Text('PRODUCTO / SERVICIO', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                    SizedBox(
                      width: 130,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: PopupMenuButton<String>(
                          tooltip: 'Cambiar nivel de precio a todo el ticket',
                          padding: EdgeInsets.zero,
                          onSelected: (tier) {
                            widget.cartController.applyGlobalPriceTier(tier);
                          },
                          itemBuilder: (ctx) => [
                            const PopupMenuItem(
                              value: 'Público',
                              child: Row(
                                children: [
                                  Icon(Icons.people, size: 16, color: Color(0xFF2E7D32)),
                                  SizedBox(width: 8),
                                  Text('Público (Normal)'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'Cerrajero',
                              child: Row(
                                children: [
                                  Icon(Icons.vpn_key, size: 16, color: Color(0xFF0D47A1)),
                                  SizedBox(width: 8),
                                  Text('Colega Cerrajero'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'Taller',
                              child: Row(
                                children: [
                                  Icon(Icons.build, size: 16, color: Color(0xFF4A148C)),
                                  SizedBox(width: 8),
                                  Text('Taller Automotriz'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'Mayoreo',
                              child: Row(
                                children: [
                                  Icon(Icons.layers, size: 16, color: Color(0xFFE65100)),
                                  SizedBox(width: 8),
                                  Text('Precio Mayoreo'),
                                ],
                              ),
                            ),
                          ],
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'P. UNIT ',
                                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                                  ),
                                  Text(
                                    '[${widget.cartController.currentGlobalTier} ▾]',
                                    style: const TextStyle(color: Color(0xFFFFD54F), fontWeight: FontWeight.bold, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 100, child: Text('TOTAL', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                    SizedBox(
                      width: 40,
                      child: IconButton(
                        icon: const Icon(Icons.delete_sweep_outlined, color: Color(0xFFFF8A80), size: 18),
                        tooltip: 'Limpiar ticket completo [Alt+Supr]',
                        onPressed: () {
                          if (widget.cartController.isNotEmpty) {
                            showDialog(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('¿Limpiar ticket?'),
                                content: const Text('Se eliminarán todos los artículos del ticket actual.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                                    onPressed: () {
                                      widget.cartController.clear();
                                      Navigator.pop(ctx);
                                      _refocusSearch();
                                    },
                                    child: const Text('Limpiar'),
                                  ),
                                ],
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
              // Barra de Utilidades Rápidas de la Tabla (Mayoreo Auto ON/OFF)
              Container(
                color: const Color(0xFFF1F5F9),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: () => widget.cartController.toggleMayoreoAuto(),
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: widget.cartController.mayoreoAutoEnabled ? const Color(0xFFE8F5E9) : const Color(0xFFEEEEEE),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: widget.cartController.mayoreoAutoEnabled ? const Color(0xFFA5D6A7) : Colors.grey.shade400,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              widget.cartController.mayoreoAutoEnabled ? Icons.bolt : Icons.flash_off,
                              size: 14,
                              color: widget.cartController.mayoreoAutoEnabled ? const Color(0xFF2E7D32) : Colors.grey.shade600,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Mayoreo Auto: ${widget.cartController.mayoreoAutoEnabled ? 'ENCENDIDO' : 'APAGADO'}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: widget.cartController.mayoreoAutoEnabled ? const Color(0xFF1B5E20) : Colors.grey.shade700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${items.length} partida${items.length == 1 ? "" : "s"} en ticket | Alt+Supr para limpiar',
                        style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

              // Filas de Partidas
              Expanded(
                child: ListView.separated(
                  controller: _scrollController,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFEEEEEE)),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final isGranel = (item.cantidad % 1 != 0);

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Control Rápido de Cantidad: [-] [ 1.0 ] [+]
                          SizedBox(
                            width: 130,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  borderRadius: BorderRadius.circular(4),
                                  onTap: () => widget.cartController.decrementQuantity(item.id),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: Colors.grey.shade200,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Icon(Icons.remove, size: 16, color: Colors.black87),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(4),
                                    onTap: () => _showQuantityDialog(item),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: Colors.grey.shade300),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        item.cantidad.toStringAsFixed(isGranel ? 3 : 0),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                InkWell(
                                  borderRadius: BorderRadius.circular(4),
                                  onTap: () => _tryIncrementQuantity(item),
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: Colors.grey.shade200,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Icon(Icons.add, size: 16, color: Colors.black87),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),

                          // Descripción + Subtítulos Operativos (Ubicación y Costo)
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.nombre,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    if (item.marca != null && item.marca!.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                        margin: const EdgeInsets.only(left: 4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFCFD8DC),
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                        child: Text(
                                          item.marca!,
                                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF263238)),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  children: [
                                    // UBICACIÓN FÍSICA (EXCLUSIVA DE PANTALLA)
                                    if (item.ubicacion != null && item.ubicacion!.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFF3E0),
                                          borderRadius: BorderRadius.circular(3),
                                          border: Border.all(color: const Color(0xFFFFB74D)),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Text('📍 ', style: TextStyle(fontSize: 9)),
                                            Text(
                                              item.ubicacion!,
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE65100)),
                                            ),
                                          ],
                                        ),
                                      ),

                                    if (item.sku != null && item.sku!.isNotEmpty)
                                      Text('SKU: ${item.sku}', style: const TextStyle(fontSize: 11, color: Colors.black54)),

                                    // BADGE DE DISPONIBILIDAD Y DESCUENTO DINÁMICO DE INSUMO (Nunca mostrar costo interno aquí)
                                    if (item.esServicio) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFE0F7FA),
                                          borderRadius: BorderRadius.circular(3),
                                          border: Border.all(color: const Color(0xFF80DEEA)),
                                        ),
                                        child: const Text(
                                          '🛠️ Servicio',
                                          style: TextStyle(fontSize: 10, color: Color(0xFF006064), fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                      if (item.hasDynamicInsumo)
                                        InkWell(
                                          borderRadius: BorderRadius.circular(4),
                                          onTap: () {
                                            EditServiceLineDialog.show(
                                              context: context,
                                              item: item,
                                              cartController: widget.cartController,
                                            );
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: item.stockDisponible <= 0
                                                  ? Colors.red.shade50
                                                  : const Color(0xFFE8F5E9),
                                              borderRadius: BorderRadius.circular(3),
                                              border: Border.all(
                                                color: item.stockDisponible <= 0
                                                    ? Colors.red.shade300
                                                    : const Color(0xFF81C784),
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(Icons.edit, size: 10, color: Color(0xFF1B5E20)),
                                                const SizedBox(width: 3),
                                                Text(
                                                  '🔧 ✏️ Insumo ocupado: ${(item.cantidadInsumoConsumida % 1 == 0 ? item.cantidadInsumoConsumida.toInt() : item.cantidadInsumoConsumida)} pza${(item.insumoUtilizadoNombre != null && item.insumoUtilizadoNombre!.isNotEmpty) ? " (${item.insumoUtilizadoNombre})" : ""} [Cambiar]',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                    color: item.stockDisponible <= 0
                                                        ? Colors.red.shade800
                                                        : const Color(0xFF1B5E20),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ] else
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: item.stockDisponible <= 0
                                              ? Colors.red.shade50
                                              : (item.stockDisponible <= 5 ? Colors.orange.shade50 : Colors.green.shade50),
                                          borderRadius: BorderRadius.circular(3),
                                          border: Border.all(
                                            color: item.stockDisponible <= 0
                                                ? Colors.red.shade300
                                                : (item.stockDisponible <= 5 ? Colors.orange.shade300 : Colors.green.shade300),
                                          ),
                                        ),
                                        child: Text(
                                          item.stockDisponible <= 0
                                              ? 'Agotado (0)'
                                              : 'Stock: ${item.stockDisponible.toStringAsFixed(0)}',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: item.stockDisponible <= 0
                                                ? Colors.red.shade800
                                                : (item.stockDisponible <= 5 ? Colors.orange.shade900 : Colors.green.shade800),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          // P. Unitario con Gestor Unificado PopOver
                          SizedBox(
                            width: 110,
                            child: InkWell(
                              onTap: () => _showPriceTierMenu(item),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.blueGrey.shade50,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.blueGrey.shade200),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.end,
                                        children: [
                                          Text(
                                            '\$${(item.cantidad > 0 ? (item.totalLinea / item.cantidad) : item.precioHistorico).toStringAsFixed(2)}',
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                                          ),
                                          const SizedBox(width: 2),
                                          const Icon(Icons.arrow_drop_down, size: 14, color: Colors.blueGrey),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: item.etiquetaPrecio.contains('Cerrajero')
                                            ? const Color(0xFF0D47A1)
                                            : item.etiquetaPrecio.contains('Taller')
                                                ? const Color(0xFF4A148C)
                                                : item.etiquetaPrecio.contains('Mayoreo')
                                                    ? const Color(0xFFE65100)
                                                    : item.etiquetaPrecio.contains('Manual')
                                                        ? const Color(0xFF37474F)
                                                        : const Color(0xFF2E7D32),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                      child: Text(
                                        item.etiquetaPrecio,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // Total Línea
                          SizedBox(
                            width: 100,
                            child: Text(
                              '\$${item.totalLinea.toStringAsFixed(2)}',
                              textAlign: TextAlign.right,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),

                          // Botón Eliminar Fila (Touch target >= 44x44)
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              icon: const Icon(Icons.close, size: 20, color: Color(0xFFE53935)),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                              tooltip: 'Quitar del ticket',
                              onPressed: () {
                                widget.cartController.removeItem(item.id);
                                _refocusSearch();
                              },
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // BARRA COMPACTA INFERIOR PARA TABLET VERTICAL / COMPACTA (< 900px)
  // ---------------------------------------------------------------------------
  Widget _buildCompactLiquidationBar() {
    return AnimatedBuilder(
      animation: widget.cartController,
      builder: (context, _) {
        final total = widget.cartController.total;
        final subtotal = widget.cartController.subtotal;
        final descuento = widget.cartController.descuentoTotal;

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.08),
                blurRadius: 6,
                offset: const Offset(0, -3),
              ),
            ],
            border: const Border(top: BorderSide(color: Color(0xFFCFD8DC))),
          ),
          child: Row(
            children: [
              // Total y desglose
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Subtotal: \$${subtotal.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        if (descuento > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            '-Desc: \$${descuento.toStringAsFixed(2)}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFF2E7D32), fontWeight: FontWeight.bold),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'TOTAL: \$${total.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1F4E79),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Botón Cotizar
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1F4E79),
                  side: const BorderSide(color: Color(0xFF1F4E79)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  minimumSize: const Size(44, 44),
                ),
                icon: const Icon(Icons.request_quote_outlined, size: 18),
                label: Text(
                  context.buttonLabel(desktop: 'COTIZAR [F8]', compact: 'COTIZAR'),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: widget.cartController.isEmpty ? null : _openQuoteDialog,
              ),
              const SizedBox(width: 8),
              // Botón Cobrar
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  minimumSize: const Size(110, 44),
                ),
                icon: const Icon(Icons.point_of_sale, size: 20),
                label: Text(
                  context.buttonLabel(desktop: 'COBRAR [F12]', compact: 'COBRAR'),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                onPressed: widget.cartController.isEmpty ? null : _triggerCheckout,
              ),
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // PANEL DE LIQUIDACIÓN Y BOTÓN DE COTIZACIÓN [F8]
  // ---------------------------------------------------------------------------
  Widget _buildRightLiquidationPanel() {
    return AnimatedBuilder(
      animation: widget.cartController,
      builder: (context, _) {
        final total = widget.cartController.total;
        final subtotal = widget.cartController.subtotal;
        final descuento = widget.cartController.descuentoTotal;

        return Container(
          margin: const EdgeInsets.only(top: 12.0, right: 12.0, bottom: 12.0),
          padding: const EdgeInsets.all(16.0),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFFCFD8DC)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('RESUMEN DE VENTA', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF607D8B))),
              const Divider(),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Subtotal:', style: TextStyle(fontSize: 15)),
                  Text('\$${subtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Descuento:', style: TextStyle(fontSize: 15, color: Color(0xFF2E7D32))),
                  Text('-\$${descuento.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, color: Color(0xFF2E7D32))),
                ],
              ),
              const SizedBox(height: 20),

              // Botón de Cotización / Ticket Digital [F8]
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF1F4E79),
                  side: const BorderSide(color: Color(0xFF1F4E79), width: 1.5),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                icon: const Icon(Icons.request_quote_outlined),
                label: Text(
                  context.buttonLabel(desktop: 'COTIZAR / TICKET DIGITAL [F8]', compact: 'COTIZAR / TICKET'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                onPressed: widget.cartController.isEmpty ? null : _openQuoteDialog,
              ),
              const SizedBox(height: 12),

              // Totalizador Grande
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 12.0),
                decoration: BoxDecoration(
                  color: const Color(0xFF1F4E79),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  children: [
                    const Text('TOTAL A COBRAR', style: TextStyle(color: Colors.white70, fontSize: 13, letterSpacing: 1.0)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '\$${calcularRedondeoEfectivo(total).toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Exacto: \$${total.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Botón Principal de Cobro [F12]
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                onPressed: widget.cartController.isEmpty ? null : _triggerCheckout,
                child: Text(
                  context.buttonLabel(desktop: 'COBRAR [F12]', compact: 'COBRAR'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 1),
                ),
              ),
            ],
          ),
        );
      },
    );
  }


  // ---------------------------------------------------------------------------
  // BARRA INFERIOR NO REDUNDANTE DE ACCESOS RÁPIDAS
  // ---------------------------------------------------------------------------
  // ignore: unused_element
  Widget _buildNonRedundantBottomBar() {
    return Container(
      height: 38,
      color: const Color(0xFF263238),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildBottomActionItem(
              keyLabel: 'F2',
              actionLabel: 'Clientes',
              icon: Icons.people_outline,
              onTap: () => _switchModule(1),
            ),
            const SizedBox(width: 8),
            _buildBottomActionItem(
              keyLabel: 'F4',
              actionLabel: 'Inventario',
              icon: Icons.inventory_2_outlined,
              onTap: _openInventoryView,
            ),
            const SizedBox(width: 8),
            _buildBottomActionItem(
              keyLabel: 'F8',
              actionLabel: 'Cotizar',
              icon: Icons.request_quote_outlined,
              onTap: _openQuoteDialog,
            ),
            const SizedBox(width: 8),
            _buildBottomActionItem(
              keyLabel: 'Alt+Supr',
              actionLabel: 'Limpiar Ticket',
              icon: Icons.delete_sweep_outlined,
              onTap: () {
                if (widget.cartController.isNotEmpty) {
                  showDialog(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('¿Limpiar ticket?'),
                      content: const Text('Se eliminarán todos los artículos del ticket actual.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                          onPressed: () {
                            widget.cartController.clear();
                            Navigator.pop(ctx);
                            _refocusSearch();
                          },
                          child: const Text('Limpiar'),
                        ),
                      ],
                    ),
                  );
                }
              },
            ),
            const SizedBox(width: 8),
            _buildBottomActionItem(
              keyLabel: 'F12',
              actionLabel: 'Cobrar',
              icon: Icons.check_circle_outline,
              backgroundColor: const Color(0xFF2E7D32),
              onTap: _triggerCheckout,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActionItem({
    required String keyLabel,
    required String actionLabel,
    required IconData icon,
    required VoidCallback onTap,
    Color? backgroundColor,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: backgroundColor ?? const Color(0xFF37474F),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
              child: Text(
                keyLabel,
                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Icon(icon, size: 14, color: Colors.white),
            const SizedBox(width: 4),
            Text(
              actionLabel,
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // COMPONENTES RESPONSIVOS MÓVILES (< 600px)
  // ---------------------------------------------------------------------------

  Widget _buildAppDrawer() {
    final cashier = widget.authController.currentUser?.nombre ?? widget.usuarioId;
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          DrawerHeader(
            decoration: const BoxDecoration(
              color: Color(0xFF1F4E79),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Row(
                  children: [
                    if (_currentLogoBase64 != null && _currentLogoBase64!.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Image.memory(
                          base64Decode(_currentLogoBase64!),
                          width: 28,
                          height: 28,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 24),
                        ),
                      )
                    else
                      const Icon(Icons.point_of_sale, color: Color(0xFFFFB74D), size: 24),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _currentBusinessName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _currentBusinessSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFFFB74D), fontSize: 11),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person, color: Colors.white, size: 14),
                      const SizedBox(width: 6),
                      Text(
                        'Cajero: $cashier',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.shopping_cart_outlined, color: Color(0xFF1F4E79)),
            title: const Text('F1 Ventas', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 0,
            onTap: () {
              Navigator.pop(context);
              _switchModule(0);
            },
          ),
          ListTile(
            leading: const Icon(Icons.people_alt_outlined, color: Color(0xFF1F4E79)),
            title: const Text('F2 Clientes', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 1,
            onTap: () {
              Navigator.pop(context);
              _switchModule(1);
            },
          ),
          ListTile(
            leading: const Icon(Icons.sell_outlined, color: Color(0xFF1F4E79)),
            title: const Text('F3 Productos', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 2,
            onTap: () {
              Navigator.pop(context);
              _switchModule(2);
            },
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined, color: Color(0xFF1F4E79)),
            title: const Text('F4 Inventario', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 3,
            onTap: () {
              Navigator.pop(context);
              _switchModule(3);
            },
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined, color: Color(0xFF1F4E79)),
            title: const Text('Historial de Ventas', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 4,
            onTap: () {
              Navigator.pop(context);
              _switchModule(4);
            },
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined, color: Color(0xFF1F4E79)),
            title: const Text('Configuración', style: TextStyle(fontWeight: FontWeight.bold)),
            selected: _activeModuleIndex == 5,
            onTap: () {
              Navigator.pop(context);
              _switchModule(5);
            },
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.monetization_on_outlined, color: Color(0xFF2E7D32)),
            title: Text(
              context.buttonLabel(desktop: '🧮 Corte de Caja [F11]', compact: '🧮 Corte de Caja'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            onTap: () {
              Navigator.pop(context);
              _openShiftCutModal();
            },
          ),
          ListTile(
            leading: const Icon(Icons.swap_horiz, color: Color(0xFF1F4E79)),
            title: Text(
              context.buttonLabel(desktop: '💵 Movimiento de Caja [F9]', compact: '💵 Movimiento de Caja'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            onTap: () {
              Navigator.pop(context);
              _openCashMovement();
            },
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline, color: Colors.deepOrange),
            title: const Text('🔒 Bloquear Terminal / Salir', style: TextStyle(fontWeight: FontWeight.bold)),
            onTap: () {
              Navigator.pop(context);
              _handleLogout();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMobileVentasWorkspace() {
    return Column(
      children: [
        _buildMobileHeaderBar(),
        Expanded(
          child: _buildMobileTicketList(),
        ),
        _buildMobileBottomBar(),
      ],
    );
  }

  Widget _buildMobileHeaderBar() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: Column(
        children: [
          Row(
            children: [
              AnimatedBuilder(
                animation: widget.cartController,
                builder: (context, _) {
                  final isPublic = widget.cartController.selectedClientId == 'PUBLICO-GRAL';
                  return InkWell(
                    onTap: () async {
                      final selectedClient = await ClientSelectionDialog.show(
                        context,
                        onNavigateToClientsModule: () => _switchModule(1),
                      );
                      if (!mounted) return;
                      if (selectedClient != null) {
                        widget.cartController.setClient(
                          selectedClient.id,
                          selectedClient.nombre,
                          tier: selectedClient.tarifaPreferencial,
                        );
                      }
                      _refocusSearch();
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 130),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      decoration: BoxDecoration(
                        color: isPublic ? const Color(0xFFF1F5F9) : const Color(0xFFE8F5E9),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isPublic ? const Color(0xFFCFD8DC) : const Color(0xFF2E7D32),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isPublic ? Icons.storefront : Icons.person,
                            size: 16,
                            color: isPublic ? const Color(0xFF1F4E79) : const Color(0xFF2E7D32),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              widget.cartController.selectedClientName,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.arrow_drop_down, size: 16, color: Colors.blueGrey),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    textInputAction: TextInputAction.go,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      hintText: 'Clave, barra o nombre...',
                      prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFF1F4E79)),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                      filled: true,
                      fillColor: const Color(0xFFF9FAFB),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                _searchController.clear();
                                _refocusSearch();
                              },
                            )
                          : null,
                    ),
                    onSubmitted: _handleBarcodeScan,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F4E79),
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    minimumSize: const Size(44, 34),
                  ),
                  icon: const Icon(Icons.search, size: 14),
                  label: Text(
                    context.buttonLabel(desktop: 'Buscar [F1]', compact: 'Buscar'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  onPressed: _openAdvancedProductSearch,
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF1F4E79),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(44, 34),
                    side: const BorderSide(color: Color(0xFFCFD8DC)),
                  ),
                  icon: const Icon(Icons.add_shopping_cart, size: 14),
                  label: Text(
                    context.buttonLabel(desktop: 'Art. Común [F10]', compact: 'Art. Común'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  onPressed: () => CommonArticleDialog.show(context, widget.cartController).then((_) => _refocusSearch()),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF1F4E79),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(44, 34),
                    side: const BorderSide(color: Color(0xFFCFD8DC)),
                  ),
                  icon: const Icon(Icons.swap_horiz, size: 14),
                  label: Text(
                    context.buttonLabel(desktop: 'Caja [F9]', compact: 'Caja'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  onPressed: _openCashMovement,
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF1F4E79),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(44, 34),
                    side: const BorderSide(color: Color(0xFFCFD8DC)),
                  ),
                  icon: const Icon(Icons.pause_circle_outline, size: 14),
                  label: Text(
                    context.buttonLabel(
                      desktop: 'Pendientes (${widget.cartController.heldSalesCount}) [F7]',
                      compact: 'Pendientes (${widget.cartController.heldSalesCount})',
                    ),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  onPressed: _showHeldSalesModal,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileTicketList() {
    return AnimatedBuilder(
      animation: widget.cartController,
      builder: (context, _) {
        final items = widget.cartController.items;

        if (items.isEmpty) {
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.shopping_cart_outlined, size: 64, color: Color(0xFF9E9E9E)),
                  const SizedBox(height: 12),
                  const Text(
                    'El ticket está vacío',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF616161)),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Busca un producto por clave, código de barras o servicio con el botón superior.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF757575), fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F4E79),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Buscar en Catálogo'),
                    onPressed: _openAdvancedProductSearch,
                  ),
                ],
              ),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final item = items[index];
            final isGranel = (item.cantidad % 1 != 0);

            return Card(
              elevation: 1.5,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: Color(0xFFCFD8DC)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Fila 1: Nombre, Marca, y Botón de Eliminar (48x48)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.nombre,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (item.marca != null && item.marca!.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  margin: const EdgeInsets.only(top: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFCFD8DC),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: Text(
                                    item.marca!,
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF263238)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          style: IconButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.all(12),
                          ),
                          icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935), size: 22),
                          tooltip: 'Eliminar partida',
                          onPressed: () => widget.cartController.removeItem(item.id),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),

                    // Fila 2: Chips informativos (Clave/SKU, Insumo, Ubicación, Tarifa)
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if ((item.sku != null && item.sku!.trim().isNotEmpty) ||
                            (item.productoId.isNotEmpty &&
                                item.productoId != 'ART-COMUN' &&
                                !item.productoId.startsWith('SRV-TEMP-')))
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE8EEF4),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: const Color(0xFFB0BEC5)),
                            ),
                            child: Text(
                              'SKU: ${(item.sku != null && item.sku!.trim().isNotEmpty) ? item.sku!.trim() : item.productoId}',
                              style: const TextStyle(fontSize: 10, color: Color(0xFF1F4E79), fontWeight: FontWeight.bold),
                            ),
                          ),
                        if (item.hasDynamicInsumo &&
                            (item.insumoUtilizadoSku != null && item.insumoUtilizadoSku!.trim().isNotEmpty))
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEDE7F6),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: const Color(0xFFB39DDB)),
                            ),
                            child: Text(
                              'Insumo: ${item.insumoUtilizadoSku!.trim()}',
                              style: const TextStyle(fontSize: 10, color: Color(0xFF4527A0), fontWeight: FontWeight.bold),
                            ),
                          ),
                        if (item.ubicacion != null && item.ubicacion!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF3E0),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: const Color(0xFFFFB74D)),
                            ),
                            child: Text(
                              '📍 ${item.ubicacion}',
                              style: const TextStyle(fontSize: 10, color: Color(0xFFE65100), fontWeight: FontWeight.bold),
                            ),
                          ),
                        InkWell(
                          onTap: () => _showPriceTierMenu(item),
                          borderRadius: BorderRadius.circular(3),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE3F2FD),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: const Color(0xFF90CAF9)),
                            ),
                            child: Text(
                              'Tarifa: ${item.etiquetaPrecio} ▾',
                              style: const TextStyle(fontSize: 10, color: Color(0xFF0D47A1), fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 12),

                    // Fila 3: Controles de Cantidad + Precios
                    Row(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade300),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                  padding: EdgeInsets.zero,
                                ),
                                icon: const Icon(Icons.remove, size: 18),
                                onPressed: () => widget.cartController.decrementQuantity(item.id),
                              ),
                              InkWell(
                                onTap: () => _showQuantityDialog(item),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  constraints: const BoxConstraints(minWidth: 40),
                                  child: Text(
                                    item.cantidad.toStringAsFixed(isGranel ? 2 : 0),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                              ),
                              IconButton(
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                  padding: EdgeInsets.zero,
                                ),
                                icon: const Icon(Icons.add, size: 18),
                                onPressed: () => _tryIncrementQuantity(item),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'P.U. \$${item.precioHistorico.toStringAsFixed(2)}',
                              style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                            ),
                            Text(
                              '\$${item.totalLinea.toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1F4E79),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMobileBottomBar() {
    return AnimatedBuilder(
      animation: widget.cartController,
      builder: (context, _) {
        final total = widget.cartController.total;
        final count = widget.cartController.items.length;
        final isEmpty = widget.cartController.isEmpty;

        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, -3),
              ),
            ],
            border: const Border(top: BorderSide(color: Color(0xFFCFD8DC))),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isEmpty ? Colors.grey.shade400 : const Color(0xFF2E7D32),
                  foregroundColor: Colors.white,
                  elevation: 2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: isEmpty ? null : _showMobileTicketSummaryBottomSheet,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.point_of_sale, size: 20),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Ver Ticket ($count)',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Cobrar \$${total.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showMobileTicketSummaryBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.70,
          minChildSize: 0.40,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: AnimatedBuilder(
                animation: widget.cartController,
                builder: (context, _) {
                  final total = widget.cartController.total;
                  final subtotal = widget.cartController.subtotal;
                  final descuento = widget.cartController.descuentoTotal;
                  final items = widget.cartController.items;

                  return ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: Text(
                              'Resumen de Ticket',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Subtotal:', style: TextStyle(fontSize: 14, color: Colors.black54)),
                          Text('\$${subtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, color: Colors.black87)),
                        ],
                      ),
                      if (descuento > 0) ...[
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Descuento Total:', style: TextStyle(fontSize: 14, color: Color(0xFF2E7D32))),
                            Text('-\$${descuento.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, color: Color(0xFF2E7D32), fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F5E9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFA5D6A7)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Flexible(
                              child: Text(
                                'TOTAL A COBRAR:',
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF1B5E20)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '\$${total.toStringAsFixed(2)}',
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1B5E20)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2E7D32),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          icon: const Icon(Icons.point_of_sale, size: 22),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              context.buttonLabel(
                                desktop: 'COBRAR AHORA (\$${total.toStringAsFixed(2)}) [F12]',
                                compact: 'COBRAR AHORA (\$${total.toStringAsFixed(2)})',
                              ),
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _triggerCheckout();
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                side: const BorderSide(color: Color(0xFF1F4E79)),
                                foregroundColor: const Color(0xFF1F4E79),
                              ),
                              icon: const Icon(Icons.request_quote_outlined, size: 18),
                              label: Text(
                                context.buttonLabel(desktop: 'Cotizar [F8]', compact: 'Cotizar'),
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: () {
                                Navigator.pop(ctx);
                                _openQuoteDialog();
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                side: const BorderSide(color: Colors.orange),
                                foregroundColor: Colors.orange.shade900,
                              ),
                              icon: const Icon(Icons.pause_circle_outline, size: 18),
                              label: Text(
                                context.buttonLabel(desktop: 'En Espera [F6]', compact: 'En Espera'),
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: () {
                                Navigator.pop(ctx);
                                _handleHoldSaleWithAlias();
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          foregroundColor: const Color(0xFF1F4E79),
                        ),
                        icon: const Icon(Icons.sell_outlined, size: 18),
                        label: Text('Cambiar Tarifa Global: ${widget.cartController.currentGlobalTier}'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          UnifiedPricingDialog.show(
                            context: context,
                            cartController: widget.cartController,
                            isGlobal: true,
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Partidas del Ticket (${items.length}):',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey),
                      ),
                      const SizedBox(height: 8),
                      ...items.map((it) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Text('${it.cantidad.toStringAsFixed(it.cantidad % 1 == 0 ? 0 : 2)}x ', style: const TextStyle(fontWeight: FontWeight.bold)),
                            Expanded(child: Text(it.nombre, maxLines: 1, overflow: TextOverflow.ellipsis)),
                            Text('\$${it.totalLinea.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                      )),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }
}

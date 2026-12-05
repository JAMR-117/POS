import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/config/api_config_service.dart';
import '../../core/config/shift_auto_close_config.dart';
import '../../data/hardware/esc_pos_ticket_builder.dart';
import '../../data/hardware/printer_service.dart';
import '../../data/local/business_config.dart';
import '../../data/local/database_helper.dart';
import '../../data/repositories/user_repository.dart';
import '../controllers/auth_controller.dart';
import '../controllers/cart_controller.dart';
import '../widgets/server_connection_dialog.dart';

class SettingsScreen extends StatefulWidget {
  final PrinterService? printerService;
  final CartController? cartController;
  final AuthController? authController;
  final UserRepository? userRepository;
  final DatabaseHelper? dbHelper;
  final bool showAppBar;
  final VoidCallback? onSettingsSaved;
  final int initialTabIndex;

  const SettingsScreen({
    super.key,
    this.printerService,
    this.cartController,
    this.authController,
    this.userRepository,
    this.dbHelper,
    this.showAppBar = true,
    this.onSettingsSaved,
    this.initialTabIndex = 0,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late final DatabaseHelper _dbHelper;
  bool _isLoading = true;

  // 1. Negocio y Marca
  String? _logoBase64;
  final TextEditingController _businessNameCtrl = TextEditingController();
  final TextEditingController _businessSubtitleCtrl = TextEditingController();
  final TextEditingController _businessSloganCtrl = TextEditingController();
  final TextEditingController _businessRfcCtrl = TextEditingController();
  final TextEditingController _businessPhoneCtrl = TextEditingController();
  final TextEditingController _businessEmailCtrl = TextEditingController();
  final TextEditingController _businessAddressCtrl = TextEditingController();
  final TextEditingController _pdfDirectoryCtrl = TextEditingController(text: r'C:\POS\Cotizaciones');

  // 2. Reglas de Venta, Mayoreo y Crédito
  bool _mayoreoAutoEnabled = true;
  final TextEditingController _mayoreoUmbralCtrl = TextEditingController(text: '5.0');
  bool _creditoClientesHabilitado = true;
  bool _redondeoHabilitado = true;
  bool _autoCloseShiftEnabled = true;
  int _autoCloseCutoffHour = 0;

  // 3. Diseño de Ticket y Cotización
  final TextEditingController _ticketHeaderCtrl = TextEditingController();
  final TextEditingController _ticketFooterCtrl = TextEditingController();
  final TextEditingController _ticketGarantiaCtrl = TextEditingController();
  String _paperWidth = '80mm'; // '58mm' o '80mm'
  String _ticketFontFamily = 'Fuente A';
  String _ticketFontSize = 'Normal';
  bool _ticketMostrarLogo = true;
  bool _ticketMostrarNombre = true;
  bool _ticketMostrarContacto = true;
  bool _ticketMostrarFolioFecha = true;
  bool _ticketMostrarCajero = true;
  bool _ticketMostrarCliente = true;
  bool _ticketMostrarDescuentosRedondeo = true;
  bool _ticketMostrarTotalLetra = true;
  bool _ticketMostrarCodigoBarras = true;
  bool _ticketPrintTax = false;
  bool _ticketAutoDrawer = true;
  String _previewMode = 'ticket'; // 'ticket' o 'cotizacion'

  // 4. Impresoras y Hardware
  PrinterConnectionType _printerType = PrinterConnectionType.windowsSpooler;
  String _selectedPrinterName = '';
  final TextEditingController _printerAddressCtrl = TextEditingController(text: '192.168.1.200');
  final TextEditingController _printerPortCtrl = TextEditingController(text: '9100');
  List<String> _detectedPrinters = [];
  bool _isDetectingPrinters = false;
  bool _isTestingPrinter = false;

  // Lector de código de barras
  final TextEditingController _barcodeTestCtrl = TextEditingController();
  final FocusNode _barcodeTestFocus = FocusNode();
  String _lastBarcodeRead = '';
  int _barcodeCharCount = 0;
  int _barcodeDurationMs = 0;
  DateTime? _barcodeStartTime;

  // 5. Cajeros y Permisos (RBAC)
  bool _permisoDescuentos = true;
  bool _permisoCancelarTickets = false;
  bool _permisoDarCredito = false;
  bool _permisoVerCostosCompra = false;
  bool _permisoMovimientosCaja = true;
  bool _permisoEjecutarCorteZ = false;
  bool _permisoEditarPrecios = false;
  bool _permisoModificarStock = false;

  // 5. Cajeros y Permisos (RBAC según estándar POS / Cajeros.png)
  late final UserRepository _userRepo;
  List<UserModel> _users = [];
  UserModel? _selectedUser;
  bool _isCreatingNewUser = false;
  final TextEditingController _userSearchCtrl = TextEditingController();
  final TextEditingController _userIdCtrl = TextEditingController();
  final TextEditingController _userNameCtrl = TextEditingController();
  final TextEditingController _userPinCtrl = TextEditingController();
  Map<String, bool> _userPermissions = {};
  bool _isLoadingUsers = false;
  bool _isCashierPasswordVisible = false;

  // 6. Facturación CFDI
  final TextEditingController _cfdiRegimenCtrl = TextEditingController();
  final TextEditingController _cfdiLugarExpedicionCtrl = TextEditingController();
  final TextEditingController _cfdiSerieCtrl = TextEditingController();
  final TextEditingController _cfdiFolioCtrl = TextEditingController();

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _dbHelper = widget.dbHelper ?? DatabaseHelper.instance;
    _userRepo = widget.userRepository ?? UserRepository(dbHelper: _dbHelper);
    // 6 pestañas especializadas, limpias y ordenadas
    _tabController = TabController(length: 6, vsync: this, initialIndex: widget.initialTabIndex.clamp(0, 5));

    _businessNameCtrl.addListener(_onFieldChanged);
    _businessSubtitleCtrl.addListener(_onFieldChanged);
    _businessAddressCtrl.addListener(_onFieldChanged);
    _businessRfcCtrl.addListener(_onFieldChanged);
    _businessPhoneCtrl.addListener(_onFieldChanged);
    _ticketHeaderCtrl.addListener(_onFieldChanged);
    _ticketFooterCtrl.addListener(_onFieldChanged);
    _ticketGarantiaCtrl.addListener(_onFieldChanged);
    _tabController.addListener(_onFieldChanged);

    _loadSettings();
    _loadUsers();
  }

  @override
  void dispose() {
    _tabController.removeListener(_onFieldChanged);
    _businessNameCtrl.removeListener(_onFieldChanged);
    _businessSubtitleCtrl.removeListener(_onFieldChanged);
    _businessAddressCtrl.removeListener(_onFieldChanged);
    _businessRfcCtrl.removeListener(_onFieldChanged);
    _businessPhoneCtrl.removeListener(_onFieldChanged);
    _ticketHeaderCtrl.removeListener(_onFieldChanged);
    _ticketFooterCtrl.removeListener(_onFieldChanged);
    _ticketGarantiaCtrl.removeListener(_onFieldChanged);

    _tabController.dispose();
    _barcodeTestCtrl.dispose();
    _barcodeTestFocus.dispose();
    _userSearchCtrl.dispose();
    _userIdCtrl.dispose();
    _userNameCtrl.dispose();
    _userPinCtrl.dispose();
    _businessNameCtrl.dispose();
    _businessSubtitleCtrl.dispose();
    _businessSloganCtrl.dispose();
    _businessRfcCtrl.dispose();
    _businessPhoneCtrl.dispose();
    _businessEmailCtrl.dispose();
    _businessAddressCtrl.dispose();
    _pdfDirectoryCtrl.dispose();
    _mayoreoUmbralCtrl.dispose();
    _ticketHeaderCtrl.dispose();
    _ticketFooterCtrl.dispose();
    _ticketGarantiaCtrl.dispose();
    _printerAddressCtrl.dispose();
    _printerPortCtrl.dispose();
    _cfdiRegimenCtrl.dispose();
    _cfdiLugarExpedicionCtrl.dispose();
    _cfdiSerieCtrl.dispose();
    _cfdiFolioCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    if (!mounted) return;
    setState(() => _isLoadingUsers = true);
    try {
      final list = await _userRepo.getAllUsers(
        query: _userSearchCtrl.text,
        requester: widget.authController?.currentUser,
      );
      if (!mounted) return;
      setState(() {
        _users = list;
        if (_selectedUser == null && _users.isNotEmpty) {
          _selectUser(_users.first);
        } else if (_selectedUser != null) {
          final idx = _users.indexWhere((u) => u.id == _selectedUser!.id);
          if (idx != -1) {
            _selectUser(_users[idx]);
          } else if (_users.isNotEmpty) {
            _selectUser(_users.first);
          }
        }
      });
    } catch (_) {} finally {
      if (mounted) setState(() => _isLoadingUsers = false);
    }
  }

  void _selectUser(UserModel user) {
    _selectedUser = user;
    _isCreatingNewUser = false;
    _isCashierPasswordVisible = false; // Privacidad por defecto: contraseña enmascarada
    _userIdCtrl.text = user.id;
    _userNameCtrl.text = user.nombre;
    _userPinCtrl.text = user.pinAcceso;
    _userPermissions = Map<String, bool>.from(
      user.isAdmin ? UserModel.adminPermissions : user.permisos,
    );
  }

  void _startNewCashier() {
    if (widget.authController != null && !widget.authController!.isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Acceso denegado: solo el Administrador puede crear nuevos cajeros.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    setState(() {
      _isCreatingNewUser = true;
      _isCashierPasswordVisible = false;
      _selectedUser = null;
      _userIdCtrl.text = 'cajero-${DateTime.now().millisecondsSinceEpoch % 10000}';
      _userNameCtrl.text = '';
      _userPinCtrl.text = '';
      _userPermissions = Map<String, bool>.from(UserModel.defaultCashierPermissions);
    });
  }

  Future<void> _saveCurrentCashier({bool silent = false}) async {
    if (widget.authController != null && !widget.authController!.isAdmin) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Acceso denegado: solo un Administrador puede crear o modificar cajeros.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    final nombre = _userNameCtrl.text.trim();
    final pin = _userPinCtrl.text.trim();
    final id = _userIdCtrl.text.trim();

    if (nombre.isEmpty) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El nombre del cajero no puede estar vacío.'), backgroundColor: Colors.orange),
        );
      }
      return;
    }

    if (pin.length < 4 || pin.length > 16) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('La clave / contraseña debe tener entre 4 y 16 caracteres.'), backgroundColor: Colors.orange),
        );
      }
      return;
    }

    try {
      final isSelectedAdmin = _selectedUser?.isAdmin == true || id == 'admin-001';
      final userToSave = UserModel(
        id: id.isEmpty ? 'cajero-${DateTime.now().millisecondsSinceEpoch % 10000}' : id,
        nombre: nombre,
        pinAcceso: pin,
        rol: isSelectedAdmin ? 'admin' : 'cajero',
        activo: true,
        permisos: isSelectedAdmin ? UserModel.adminPermissions : _userPermissions,
      );

      await _userRepo.saveUser(userToSave, requester: widget.authController?.currentUser);
      if (widget.authController?.currentUser?.id == userToSave.id) {
        widget.authController?.refreshCurrentUser(userToSave);
      }
      await _loadUsers();
      _selectUser(userToSave);

      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cajero "$nombre" guardado exitosamente.'),
            backgroundColor: const Color(0xFF2E7D32),
          ),
        );
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al guardar cajero: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  /// Diálogo seguro para cambiar la propia contraseña exigiendo obligatoriamente la clave anterior
  Future<void> _showChangePasswordDialog(BuildContext context, UserModel user) async {
    final oldPasswordCtrl = TextEditingController();
    final newPasswordCtrl = TextEditingController();
    final confirmPasswordCtrl = TextEditingController();
    bool isSaving = false;
    String? localError;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dlgContext) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              title: Row(
                children: [
                  const Icon(Icons.password, color: Color(0xFF1F4E79)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Cambiar Contraseña - ${user.nombre}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Para garantizar la seguridad del sistema, debe ingresar su contraseña actual antes de registrar una nueva.',
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                      const SizedBox(height: 16),
                      if (localError != null)
                        Container(
                          padding: const EdgeInsets.all(8),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Text(
                            localError!,
                            style: const TextStyle(color: Colors.red, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      TextField(
                        controller: oldPasswordCtrl,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: 'Contraseña Actual (Obligatoria)',
                          hintText: 'Ingrese su contraseña actual',
                          isDense: true,
                          prefixIcon: const Icon(Icons.lock_clock),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: newPasswordCtrl,
                        obscureText: true,
                        maxLength: 16,
                        decoration: InputDecoration(
                          labelText: 'Nueva Contraseña (4 a 16 caracteres)',
                          hintText: 'Mínimo 4, máximo 16',
                          isDense: true,
                          counterText: '',
                          prefixIcon: const Icon(Icons.lock_reset),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: confirmPasswordCtrl,
                        obscureText: true,
                        maxLength: 16,
                        decoration: InputDecoration(
                          labelText: 'Confirmar Nueva Contraseña',
                          hintText: 'Repita la nueva contraseña',
                          isDense: true,
                          counterText: '',
                          prefixIcon: const Icon(Icons.check_circle_outline),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dlgContext).pop(),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                  ),
                  icon: isSaving
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.check, size: 16),
                  label: const Text('Actualizar Contraseña'),
                  onPressed: isSaving
                      ? null
                      : () async {
                          final oldP = oldPasswordCtrl.text.trim();
                          final newP = newPasswordCtrl.text.trim();
                          final confP = confirmPasswordCtrl.text.trim();

                          if (oldP.isEmpty) {
                            setDlgState(() => localError = 'Debe ingresar la contraseña actual obligatoriamente.');
                            return;
                          }
                          if (newP.length < 4 || newP.length > 16) {
                            setDlgState(() => localError = 'La nueva contraseña debe tener entre 4 y 16 caracteres.');
                            return;
                          }
                          if (newP != confP) {
                            setDlgState(() => localError = 'Las nuevas contraseñas no coinciden.');
                            return;
                          }
                          if (oldP == newP) {
                            setDlgState(() => localError = 'La nueva contraseña no puede ser idéntica a la anterior.');
                            return;
                          }

                          setDlgState(() {
                            isSaving = true;
                            localError = null;
                          });

                          final scaffoldMessenger = ScaffoldMessenger.of(context);
                          final nav = Navigator.of(dlgContext);

                          try {
                            if (widget.authController?.currentUser?.id == user.id && widget.authController != null) {
                              await widget.authController!.changePassword(
                                oldPassword: oldP,
                                newPassword: newP,
                              );
                            } else {
                              await _userRepo.changePassword(
                                userId: user.id,
                                oldPassword: oldP,
                                newPassword: newP,
                                requester: widget.authController?.currentUser,
                              );
                            }

                            if (mounted) {
                              await _loadUsers();
                              nav.pop();
                              scaffoldMessenger.showSnackBar(
                                const SnackBar(
                                  content: Text('✅ Contraseña actualizada exitosamente.'),
                                  backgroundColor: Color(0xFF2E7D32),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } catch (e) {
                            setDlgState(() {
                              isSaving = false;
                              localError = e.toString().replaceFirst('Exception: ', '').replaceFirst('SecurityException: ', '');
                            });
                          }
                        },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _deleteCurrentCashier() async {
    if (widget.authController != null && !widget.authController!.isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Acceso denegado: solo un Administrador puede dar de baja cajeros.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    if (_selectedUser == null || _selectedUser!.isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El Administrador posee permisos irrevocables y no puede ser dado de baja.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final targetId = _selectedUser!.id;
    final targetName = _selectedUser!.nombre;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dar de baja Cajero'),
        content: Text('¿Está seguro de que desea dar de baja al cajero "$targetName"? Ya no podrá acceder al sistema.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Dar de baja'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await _userRepo.deleteUser(targetId, requester: widget.authController?.currentUser);
      await _loadUsers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cajero "$targetName" dado de baja correctamente.'),
            backgroundColor: Colors.blueGrey,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _loadSettings() async {
    try {
      final cfg = await BusinessConfig.load(dbHelper: _dbHelper);

      _logoBase64 = cfg.logoBase64;
      _businessNameCtrl.text = cfg.negocioNombre;
      _businessSubtitleCtrl.text = cfg.negocioLeyenda;
      _businessSloganCtrl.text = cfg.negocioSlogan;
      _businessRfcCtrl.text = cfg.negocioRfc;
      _businessPhoneCtrl.text = cfg.negocioTelefono;
      _businessEmailCtrl.text = cfg.negocioEmail;
      _businessAddressCtrl.text = cfg.negocioDireccion;
      _pdfDirectoryCtrl.text = cfg.rutaGuardadoPdf;

      _mayoreoAutoEnabled = cfg.mayoreoAutoEnabled;
      _mayoreoUmbralCtrl.text = cfg.mayoreoUmbralGlobal.toString();
      _creditoClientesHabilitado = cfg.creditoClientesHabilitado;
      _redondeoHabilitado = cfg.redondeoHabilitado;

      final autoCloseCfg = await ShiftAutoCloseConfigService.load();
      _autoCloseShiftEnabled = autoCloseCfg.enabled;
      _autoCloseCutoffHour = autoCloseCfg.cutoffHour;

      _ticketHeaderCtrl.text = cfg.ticketHeader;
      _ticketFooterCtrl.text = cfg.ticketFooter;
      _ticketGarantiaCtrl.text = cfg.ticketGarantia;
      _paperWidth = cfg.ticketAnchoPapel;
      _ticketFontFamily = cfg.ticketFontFamily;
      _ticketFontSize = cfg.ticketFontSize;
      _ticketMostrarLogo = cfg.ticketMostrarLogo;
      _ticketMostrarNombre = cfg.ticketMostrarNombre;
      _ticketMostrarContacto = cfg.ticketMostrarContacto;
      _ticketMostrarFolioFecha = cfg.ticketMostrarFolioFecha;
      _ticketMostrarCajero = cfg.ticketMostrarCajero;
      _ticketMostrarCliente = cfg.ticketMostrarCliente;
      _ticketMostrarDescuentosRedondeo = cfg.ticketMostrarDescuentosRedondeo;
      _ticketMostrarTotalLetra = cfg.ticketMostrarTotalLetra;
      _ticketMostrarCodigoBarras = cfg.ticketMostrarCodigoBarras;
      _ticketPrintTax = cfg.ticketImprimirImpuestos;
      _ticketAutoDrawer = cfg.ticketAbrirCajon;

      _permisoDescuentos = cfg.permisoDescuentos;
      _permisoCancelarTickets = cfg.permisoCancelarTickets;
      _permisoDarCredito = cfg.permisoDarCredito;
      _permisoVerCostosCompra = cfg.permisoVerCostosCompra;
      _permisoMovimientosCaja = cfg.permisoMovimientosCaja;
      _permisoEjecutarCorteZ = cfg.permisoEjecutarCorteZ;
      _permisoEditarPrecios = cfg.permisoEditarPrecios;
      _permisoModificarStock = cfg.permisoModificarStock;

      _cfdiRegimenCtrl.text = cfg.cfdiRegimenFiscal;
      _cfdiLugarExpedicionCtrl.text = cfg.cfdiLugarExpedicion;
      _cfdiSerieCtrl.text = cfg.cfdiSerie;
      _cfdiFolioCtrl.text = cfg.cfdiFolio;

      if (widget.printerService != null) {
        final pCfg = widget.printerService!.config;
        _printerType = pCfg.type;
        _selectedPrinterName = pCfg.printerName;
        _printerAddressCtrl.text = pCfg.address;
        _printerPortCtrl.text = pCfg.port.toString();
      }
    } catch (e, st) {
      debugPrint('ERROR AL CARGAR CONFIGURACIÓN: $e\n$st');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Guarda todos los parámetros de las 6 pestañas de forma atómica y centralizada
  Future<void> _saveSettings() async {
    // 1. Verificación de seguridad RBAC
    if (widget.authController != null && !widget.authController!.canAccessSettings) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Acceso denegado: solo el Administrador puede modificar la configuración del sistema.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      throw const SecurityException(
        'Acceso denegado: se requieren permisos de Administrador para modificar la configuración del sistema.',
      );
    }

    setState(() => _isLoading = true);

    final parsedUmbral = double.tryParse(_mayoreoUmbralCtrl.text.trim()) ?? 5.0;

    final newConfig = BusinessConfig(
      negocioNombre: _businessNameCtrl.text.trim().isEmpty ? 'CARprog' : _businessNameCtrl.text.trim(),
      negocioLeyenda: _businessSubtitleCtrl.text.trim(),
      negocioSlogan: _businessSloganCtrl.text.trim(),
      negocioRfc: _businessRfcCtrl.text.trim(),
      negocioTelefono: _businessPhoneCtrl.text.trim(),
      negocioDireccion: _businessAddressCtrl.text.trim(),
      negocioEmail: _businessEmailCtrl.text.trim(),
      logoBase64: _logoBase64,
      rutaGuardadoPdf: _pdfDirectoryCtrl.text.trim().isEmpty ? r'C:\POS\Cotizaciones' : _pdfDirectoryCtrl.text.trim(),
      mayoreoAutoEnabled: _mayoreoAutoEnabled,
      mayoreoUmbralGlobal: parsedUmbral,
      creditoClientesHabilitado: _creditoClientesHabilitado,
      redondeoHabilitado: _redondeoHabilitado,
      ticketHeader: _ticketHeaderCtrl.text.trim(),
      ticketFooter: _ticketFooterCtrl.text.trim(),
      ticketGarantia: _ticketGarantiaCtrl.text.trim(),
      ticketAnchoPapel: _paperWidth,
      ticketFontFamily: _ticketFontFamily,
      ticketFontSize: _ticketFontSize,
      ticketMostrarLogo: _ticketMostrarLogo,
      ticketMostrarNombre: _ticketMostrarNombre,
      ticketMostrarContacto: _ticketMostrarContacto,
      ticketMostrarFolioFecha: _ticketMostrarFolioFecha,
      ticketMostrarCajero: _ticketMostrarCajero,
      ticketMostrarCliente: _ticketMostrarCliente,
      ticketMostrarDescuentosRedondeo: _ticketMostrarDescuentosRedondeo,
      ticketMostrarTotalLetra: _ticketMostrarTotalLetra,
      ticketMostrarCodigoBarras: _ticketMostrarCodigoBarras,
      ticketImprimirImpuestos: _ticketPrintTax,
      ticketAbrirCajon: _ticketAutoDrawer,
      permisoDescuentos: _permisoDescuentos,
      permisoCancelarTickets: _permisoCancelarTickets,
      permisoDarCredito: _permisoDarCredito,
      permisoVerCostosCompra: _permisoVerCostosCompra,
      permisoMovimientosCaja: _permisoMovimientosCaja,
      permisoEjecutarCorteZ: _permisoEjecutarCorteZ,
      permisoEditarPrecios: _permisoEditarPrecios,
      permisoModificarStock: _permisoModificarStock,
      cfdiRegimenFiscal: _cfdiRegimenCtrl.text.trim(),
      cfdiLugarExpedicion: _cfdiLugarExpedicionCtrl.text.trim(),
      cfdiSerie: _cfdiSerieCtrl.text.trim(),
      cfdiFolio: _cfdiFolioCtrl.text.trim(),
    );

    await newConfig.save(dbHelper: _dbHelper);
    await ShiftAutoCloseConfigService.save(
      enabled: _autoCloseShiftEnabled,
      cutoffHour: _autoCloseCutoffHour,
    );

    if (widget.printerService != null) {
      final pCfg = widget.printerService!.config.copyWith(
        type: _printerType,
        printerName: _selectedPrinterName,
        address: _printerAddressCtrl.text.trim(),
        port: int.tryParse(_printerPortCtrl.text.trim()) ?? 9100,
        paperSize: _paperWidth == '58mm' ? PaperSize.mm58 : PaperSize.mm80,
      );
      await widget.printerService!.saveConfig(pCfg);
    }

    if (widget.cartController != null) {
      widget.cartController!.setMayoreoConfig(
        autoEnabled: _mayoreoAutoEnabled,
        umbral: parsedUmbral,
      );
      widget.cartController!.setRedondeoConfig(
        habilitado: _redondeoHabilitado,
      );
    }

    widget.onSettingsSaved?.call();

    if (mounted) {
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Configuración guardada y sincronizada en todo el sistema.'),
          backgroundColor: Color(0xFF2E7D32),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // --- BOTÓN MAESTRO DE GUARDAR CONFIGURACIÓN ---
  Widget _buildUnifiedSaveButton({bool compact = false, bool? iconOnly}) {
    final isMobile = iconOnly ?? (MediaQuery.sizeOf(context).width < 600);
    if (isMobile) {
      return IconButton.filled(
        style: IconButton.styleFrom(
          backgroundColor: const Color(0xFF2E7D32),
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        icon: _isLoading
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
            : const Icon(Icons.save, size: 20),
        tooltip: 'Guardar Configuración',
        onPressed: _isLoading ? null : _saveSettings,
      );
    }
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF2E7D32),
        foregroundColor: Colors.white,
        elevation: 2,
        minimumSize: const Size(48, 44),
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 22, vertical: compact ? 10 : 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      icon: _isLoading
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
          : const Icon(Icons.save, size: 18),
      label: Text(
        compact ? 'Guardar' : '💾 Guardar Configuración',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: compact ? 12 : 14),
      ),
      onPressed: _isLoading ? null : _saveSettings,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canAccessFullSettings = widget.authController == null || widget.authController!.canAccessSettings;

    // Si el cajero no cuenta con permiso general pero accede a gestionar su propia cuenta
    if (!canAccessFullSettings && (_tabController.index == 4 || widget.initialTabIndex == 4)) {
      return Scaffold(
        backgroundColor: const Color(0xFFF5F7FA),
        appBar: widget.showAppBar
            ? AppBar(
                title: const Text('Mi Cuenta de Cajero', style: TextStyle(fontWeight: FontWeight.bold)),
                backgroundColor: const Color(0xFF1F4E79),
                foregroundColor: Colors.white,
              )
            : null,
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _buildCashierPermissionsTab(),
      );
    }

    if (!canAccessFullSettings) {
      return Scaffold(
        backgroundColor: const Color(0xFFF5F7FA),
        appBar: widget.showAppBar
            ? AppBar(
                title: const Text('Configuración Protegida'),
                backgroundColor: const Color(0xFF1F4E79),
                foregroundColor: Colors.white,
              )
            : null,
        body: Center(
          child: Card(
            elevation: 3,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 480),
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_person, size: 72, color: Colors.red.shade700),
                  const SizedBox(height: 16),
                  const Text(
                    'Acceso Denegado a Configuración',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79)),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Su cuenta de cajero no cuenta con el permiso "otros_config" para modificar la configuración del sistema ni acceder al módulo de cajeros.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Colors.black87),
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F4E79),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    ),
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      }
                    },
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Volver'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    const tabsList = [
      Tab(icon: Icon(Icons.store, size: 18), text: '1. Negocio y Marca'),
      Tab(icon: Icon(Icons.price_change, size: 18), text: '2. Reglas y Mayoreo'),
      Tab(icon: Icon(Icons.receipt_long, size: 18), text: '3. Ticket y Cotización'),
      Tab(icon: Icon(Icons.print, size: 18), text: '4. Impresoras y Hardware'),
      Tab(icon: Icon(Icons.admin_panel_settings, size: 18), text: '5. Cajeros y Permisos'),
      Tab(icon: Icon(Icons.description, size: 18), text: '6. Facturación CFDI'),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: widget.showAppBar
          ? AppBar(
              title: const Text('Configuración del Sistema', style: TextStyle(fontWeight: FontWeight.bold)),
              backgroundColor: const Color(0xFF1F4E79),
              foregroundColor: Colors.white,
              bottom: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white70,
                indicatorColor: const Color(0xFFFFB74D),
                indicatorWeight: 3,
                tabs: tabsList,
              ),
              actions: [
                if (_tabController.index != 4)
                  Padding(
                    padding: const EdgeInsets.only(right: 12.0),
                    child: Center(child: _buildUnifiedSaveButton(compact: true)),
                  ),
              ],
            )
          : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (!widget.showAppBar)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border(bottom: BorderSide(color: Colors.grey.shade300)),
                      boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 2, offset: Offset(0, 1))],
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: TabBar(
                            controller: _tabController,
                            isScrollable: true,
                            tabAlignment: TabAlignment.start,
                            labelColor: const Color(0xFF1F4E79),
                            unselectedLabelColor: Colors.black54,
                            indicatorColor: const Color(0xFF1F4E79),
                            indicatorWeight: 3,
                            tabs: tabsList,
                          ),
                        ),
                        if (_tabController.index != 4) ...[
                          const SizedBox(width: 12),
                          _buildUnifiedSaveButton(compact: true),
                        ],
                      ],
                    ),
                  ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildBusinessDataTab(),
                      _buildSalesAndWholesaleRulesTab(),
                      _buildTicketAndQuoteDesignerTab(),
                      _buildHardwareAndPrintersTab(),
                      _buildCashierPermissionsTab(),
                      _buildCfdiTab(),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  // --- SELECCIÓN DE ARCHIVOS Y LOGO ---

  Future<void> _pickLogoImage() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final bytes = result.files.first.bytes;
        if (bytes != null) {
          setState(() {
            _logoBase64 = base64Encode(bytes);
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('✅ Imagen de logo seleccionada. Presione "Guardar Configuración" para aplicar.'),
                backgroundColor: Color(0xFF2E7D32),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error seleccionando imagen: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _resetDefaultLogo() {
    setState(() {
      _logoBase64 = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Se ha restablecido el logo al valor por defecto.')),
    );
  }

  Future<void> _pickPdfDirectory() async {
    try {
      final dir = await FilePicker.platform.getDirectoryPath();
      if (dir != null && dir.isNotEmpty) {
        setState(() {
          _pdfDirectoryCtrl.text = dir;
        });
      }
    } catch (_) {}
  }

  // ===========================================================================
  // PESTAÑA 1: NEGOCIO Y MARCA
  // ===========================================================================
  Widget _buildBusinessDataTab() {
    return ListView(
      padding: const EdgeInsets.all(24.0),
      children: [
        // Identidad Visual y Logo
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: _logoBase64 != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            base64Decode(_logoBase64!),
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, size: 40, color: Colors.grey),
                          ),
                        )
                      : const Center(
                          child: Icon(Icons.business, size: 44, color: Color(0xFF1F4E79)),
                        ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Logo del Negocio',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Aparece en el encabezado azul, tickets térmicos, cotizaciones PDF y comprobantes.',
                        style: TextStyle(color: Colors.black54, fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1F4E79),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            ),
                            icon: const Icon(Icons.upload_file, size: 16),
                            label: const Text('Subir Imagen PNG/JPG'),
                            onPressed: _pickLogoImage,
                          ),
                          if (_logoBase64 != null)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.red.shade700,
                                side: BorderSide(color: Colors.red.shade300),
                              ),
                              icon: const Icon(Icons.delete_outline, size: 16),
                              label: const Text('Quitar Logo'),
                              onPressed: _resetDefaultLogo,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Datos Generales de la Empresa
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Datos Generales de la Empresa',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _businessNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre Comercial del Negocio *',
                          hintText: 'Ej. CARprog',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _businessSubtitleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Giro o Leyenda Comercial',
                          hintText: 'Ej. Cerrajería y Electrónica Automotriz',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _businessSloganCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Slogan o Mensaje Comercial',
                    hintText: 'Ej. Especialistas en Llaves con Chip, Controles y Aperturas',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _businessRfcCtrl,
                        decoration: const InputDecoration(labelText: 'RFC del Negocio', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _businessPhoneCtrl,
                        decoration: const InputDecoration(labelText: 'Teléfono / WhatsApp', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _businessEmailCtrl,
                        decoration: const InputDecoration(labelText: 'Correo Electrónico', border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _businessAddressCtrl,
                  decoration: const InputDecoration(labelText: 'Dirección Comercial Física', border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
        ),

        // Ruta de Guardado de PDFs
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Carpeta de Exportación de Cotizaciones y Facturas PDF',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Los archivos PDF generados desde el módulo de Cotizaciones se guardarán automáticamente en esta ruta local de su PC.',
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _pdfDirectoryCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Ruta en Disco Duro',
                          hintText: r'C:\POS\Cotizaciones',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1F4E79),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                      ),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('Examinar...'),
                      onPressed: _pickPdfDirectory,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Preferencias Generales
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.tune, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Preferencias Generales del Sistema',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const Key('settings_tab1_redondeo_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Activar función de redondeo en cobros en efectivo', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Aplica el redondeo comercial a cobros en efectivo en caja (desactivable para centavos exactos).'),
                  value: _redondeoHabilitado,
                  activeThumbColor: const Color(0xFF2E7D32),
                  onChanged: (val) => setState(() => _redondeoHabilitado = val),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        // Cierre Automático de Turno por Cambio de Día (Offline-First)
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.schedule_send_outlined, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Cierre Automático de Turno Diario',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const Key('settings_auto_close_shift_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Cierre automático de turno al finalizar el día',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Si un turno quedó abierto de un día operativo anterior, el sistema ejecutará automáticamente un Corte Z en teórico (discrepancia \$0.00) al cambiar de día sin requerir internet.',
                  ),
                  value: _autoCloseShiftEnabled,
                  activeThumbColor: const Color(0xFF1F4E79),
                  onChanged: (val) => setState(() => _autoCloseShiftEnabled = val),
                ),
                if (_autoCloseShiftEnabled) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Hora de corte diario (cambio de día operativo):',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Elige 00:00 para medianoche, o una hora posterior (01:00 - 05:00) si tu negocio opera hasta madrugada.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: 280,
                    child: DropdownButtonFormField<int>(
                      key: const Key('settings_auto_close_cutoff_dropdown'),
                      initialValue: ShiftAutoCloseConfigService.availableCutoffHours.contains(_autoCloseCutoffHour)
                          ? _autoCloseCutoffHour
                          : 0,
                      decoration: const InputDecoration(
                        labelText: 'Hora de corte diario',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.access_time),
                        isDense: true,
                      ),
                      items: ShiftAutoCloseConfigService.availableCutoffHours
                          .map(
                            (hour) => DropdownMenuItem<int>(
                              value: hour,
                              child: Text(ShiftAutoCloseConfigService.formatHourLabel(hour)),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _autoCloseCutoffHour = val);
                        }
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // PESTAÑA 2: REGLAS DE VENTA, MAYOREO Y CRÉDITO
  // ===========================================================================
  Widget _buildSalesAndWholesaleRulesTab() {
    return ListView(
      padding: const EdgeInsets.all(24.0),
      children: [
        // Reglas de Mayoreo Automático
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.inventory_2_outlined, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Políticas de Mayoreo Automático por Volumen',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Aplicar precio de mayoreo automáticamente por volumen', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Si se activa, el carrito cambiará automáticamente al precio de mayoreo cuando la cantidad de piezas alcance o supere el umbral.'),
                  value: _mayoreoAutoEnabled,
                  activeThumbColor: const Color(0xFF1F4E79),
                  onChanged: (val) => setState(() => _mayoreoAutoEnabled = val),
                ),
                if (_mayoreoAutoEnabled) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Umbral Global por Defecto (Piezas):',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Se utiliza para productos que tengan asignado precio de mayoreo pero sin un umbral específico.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: 280,
                    child: TextField(
                      controller: _mayoreoUmbralCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Cantidad Mínima de Mayoreo',
                        hintText: '5.0',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.numbers),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // Crédito y Cuentas por Cobrar a Clientes
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.credit_score, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Crédito a Clientes y Cuentas por Cobrar',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('💳 Habilitar Ventas a Crédito a Clientes', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Permite otorgar créditos en caja y llevar cuentas corrientes por cobrar. Si se desactiva, se oculta la opción de Crédito en el diálogo de cobro.'),
                  value: _creditoClientesHabilitado,
                  activeThumbColor: const Color(0xFF1F4E79),
                  onChanged: (val) => setState(() => _creditoClientesHabilitado = val),
                ),
              ],
            ),
          ),
        ),

        // Reglas de Redondeo en Efectivo
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.monetization_on_outlined, color: Color(0xFF2E7D32), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Regla Estricta de Redondeo en Efectivo',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const Key('settings_redondeo_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Activar función de redondeo en cobros en efectivo', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Aplica el redondeo comercial (.10 / .50 / .60) al total en efectivo. Si se desactiva, se cobrarán los centavos exactos.'),
                  value: _redondeoHabilitado,
                  activeThumbColor: const Color(0xFF2E7D32),
                  onChanged: (val) => setState(() => _redondeoHabilitado = val),
                ),
                const SizedBox(height: 8),
                Text(
                  _redondeoHabilitado
                      ? 'El sistema aplica automáticamente la regla comercial mexicana de redondeo para cobros en EFECTIVO sin afectar pagos con tarjeta o transferencia:'
                      : 'El redondeo se encuentra DESACTIVADO. Se cobrará la cantidad exacta con centavos en todos los métodos de pago.',
                  style: const TextStyle(color: Colors.black87, fontSize: 13),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F5E9),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA5D6A7)),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('• .00 se mantiene en el entero exacto.', style: TextStyle(fontSize: 12)),
                      Text('• De .01 a .10 centavos: baja al entero inferior (\$10.10 -> \$10.00).', style: TextStyle(fontSize: 12)),
                      Text('• De .11 a .60 centavos: se ajusta a 50 centavos (\$10.40 -> \$10.50).', style: TextStyle(fontSize: 12)),
                      Text('• Por encima de .60 centavos: sube al entero siguiente (\$10.70 -> \$11.00).', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // PESTAÑA 3: DISEÑO DE TICKET Y COTIZACIÓN (VISTA PREVIA EN VIVO)
  // ===========================================================================
  Widget _buildTicketAndQuoteDesignerTab() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 940;

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Panel Izquierdo: Opciones de Formato y Switches
              Expanded(
                flex: 3,
                child: ListView(
                  padding: const EdgeInsets.all(20.0),
                  children: [
                    _buildTicketControlsSection(),
                  ],
                ),
              ),
              Container(width: 1, color: Colors.grey.shade300),
              // Panel Derecho: Vista Previa en Vivo Interactiva
              Expanded(
                flex: 2,
                child: Container(
                  color: const Color(0xFFECEFF1),
                  child: Column(
                    children: [
                      _buildPreviewSelectorHeader(),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16.0),
                          child: Center(
                            child: _previewMode == 'ticket'
                                ? _buildThermalTicketLivePreview()
                                : _buildQuoteLivePreview(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        } else {
          // Pantalla estrecha / Tablet vertical: apilado
          return ListView(
            padding: const EdgeInsets.all(16.0),
            children: [
              _buildTicketControlsSection(),
              const SizedBox(height: 24),
              _buildPreviewSelectorHeader(),
              const SizedBox(height: 12),
              Center(
                child: _previewMode == 'ticket'
                    ? _buildThermalTicketLivePreview()
                    : _buildQuoteLivePreview(),
              ),
              const SizedBox(height: 30),
            ],
          );
        }
      },
    );
  }

  Widget _buildPreviewSelectorHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.white,
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            ChoiceChip(
              avatar: const Icon(Icons.receipt, size: 16),
              label: const Text('🧾 Ticket Térmico'),
              selected: _previewMode == 'ticket',
              onSelected: (val) {
                if (val) setState(() => _previewMode = 'ticket');
              },
            ),
            ChoiceChip(
              avatar: const Icon(Icons.description, size: 16),
              label: const Text('📄 Cotización Formal'),
              selected: _previewMode == 'cotizacion',
              onSelected: (val) {
                if (val) setState(() => _previewMode = 'cotizacion');
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTicketControlsSection() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader('1. Formato de Papel y Tipografía'),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                const Text('Ancho de Papel:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ChoiceChip(
                  label: const Text('80 mm (Estándar)'),
                  selected: _paperWidth == '80mm',
                  onSelected: (val) {
                    if (val) setState(() => _paperWidth = '80mm');
                  },
                ),
                ChoiceChip(
                  label: const Text('58 mm (Portátil)'),
                  selected: _paperWidth == '58mm',
                  onSelected: (val) {
                    if (val) setState(() => _paperWidth = '58mm');
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                const Text('Tipografía:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ChoiceChip(
                  label: const Text('Fuente A'),
                  selected: _ticketFontFamily == 'Fuente A',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontFamily = 'Fuente A');
                  },
                ),
                ChoiceChip(
                  label: const Text('Fuente B'),
                  selected: _ticketFontFamily == 'Fuente B',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontFamily = 'Fuente B');
                  },
                ),
                ChoiceChip(
                  label: const Text('Monospace'),
                  selected: _ticketFontFamily == 'Monospace',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontFamily = 'Monospace');
                  },
                ),
                ChoiceChip(
                  label: const Text('Consola'),
                  selected: _ticketFontFamily == 'Consola',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontFamily = 'Consola');
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                const Text('Tamaño:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ChoiceChip(
                  label: const Text('Pequeña'),
                  selected: _ticketFontSize == 'Pequeña',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontSize = 'Pequeña');
                  },
                ),
                ChoiceChip(
                  label: const Text('Normal'),
                  selected: _ticketFontSize == 'Normal',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontSize = 'Normal');
                  },
                ),
                ChoiceChip(
                  label: const Text('Mediana'),
                  selected: _ticketFontSize == 'Mediana',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontSize = 'Mediana');
                  },
                ),
                ChoiceChip(
                  label: const Text('Grande'),
                  selected: _ticketFontSize == 'Grande',
                  onSelected: (val) {
                    if (val) setState(() => _ticketFontSize = 'Grande');
                  },
                ),
              ],
            ),
            const SizedBox(height: 18),

            _buildSectionHeader('2. Textos Personalizados'),
            TextField(
              controller: _ticketHeaderCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Mensaje de Encabezado Superior',
                hintText: '¡GRACIAS POR SU PREFERENCIA!',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ticketFooterCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Pie de Página / Comentarios',
                hintText: 'La nota original se entregará con la mercancía.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ticketGarantiaCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Póliza de Garantía en Comprobante',
                hintText: 'Garantía de duplicados y programación: 30 días presentando este comprobante.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),

            _buildSectionHeader('3. Elementos Visibles en Ticket y Cotización'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Logo Comercial'),
              value: _ticketMostrarLogo,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarLogo = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Nombre Comercial del Negocio'),
              value: _ticketMostrarNombre,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarNombre = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Datos de Contacto (Teléfono, Dirección, RFC)'),
              value: _ticketMostrarContacto,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarContacto = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Folio y Fecha/Hora'),
              value: _ticketMostrarFolioFecha,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarFolioFecha = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Cajero y Turno Activo'),
              value: _ticketMostrarCajero,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarCajero = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Nombre del Cliente'),
              value: _ticketMostrarCliente,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarCliente = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Descuentos y Ajuste por Redondeo'),
              value: _ticketMostrarDescuentosRedondeo,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarDescuentosRedondeo = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Importe Total con Letra (Pesos M.N.)'),
              value: _ticketMostrarTotalLetra,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarTotalLetra = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mostrar Código de Barras / QR del Folio'),
              value: _ticketMostrarCodigoBarras,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketMostrarCodigoBarras = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Imprimir Desglose de Impuestos (IVA)'),
              value: _ticketPrintTax,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketPrintTax = val),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Abrir cajón de dinero automáticamente al cobrar'),
              value: _ticketAutoDrawer,
              activeThumbColor: const Color(0xFF1F4E79),
              onChanged: (val) => setState(() => _ticketAutoDrawer = val),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10.0),
      child: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF1F4E79)),
      ),
    );
  }

  Widget _buildThermalTicketLivePreview() {
    final is58 = _paperWidth == '58mm';
    final double previewWidth = is58 ? 260.0 : 360.0;
    final int charCount = is58 ? 32 : 48;
    final String dividerChar = '-' * charCount;
    final String doubleDivider = '=' * charCount;

    final businessName = _businessNameCtrl.text.trim().isEmpty ? 'CARprog' : _businessNameCtrl.text.trim();
    final businessSubtitle = _businessSubtitleCtrl.text.trim();
    final rfc = _businessRfcCtrl.text.trim().isEmpty ? 'XAXX010101000' : _businessRfcCtrl.text.trim();
    final phone = _businessPhoneCtrl.text.trim().isEmpty ? '555-123-4567' : _businessPhoneCtrl.text.trim();
    final address = _businessAddressCtrl.text.trim().isEmpty ? 'Av. Tecnológico #405, Col. Centro' : _businessAddressCtrl.text.trim();

    return Container(
      width: previewWidth,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFDF8),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.grey.shade400, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(horizontal: is58 ? 10 : 16, vertical: 16),
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: _ticketFontFamily == 'Consola' ? 'Consolas' : (_ticketFontFamily == 'Courier' ? 'Courier' : 'monospace'),
          fontSize: _ticketFontSize == 'Pequeña' ? 10.0 : (_ticketFontSize == 'Mediana' ? 12.5 : (_ticketFontSize == 'Grande' ? 14.0 : 11.5)),
          color: const Color(0xFF1A1A1A),
          height: 1.25,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_ticketMostrarLogo) ...[
              Center(
                child: _logoBase64 != null
                    ? SizedBox(
                        height: 40,
                        child: Image.memory(base64Decode(_logoBase64!), fit: BoxFit.contain),
                      )
                    : const Icon(Icons.key, size: 28, color: Colors.black87),
              ),
              const SizedBox(height: 6),
            ],

            if (_ticketMostrarNombre) ...[
              Text(
                businessName,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              if (businessSubtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  businessSubtitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10.5),
                ),
              ],
            ],

            if (_ticketMostrarContacto) ...[
              const SizedBox(height: 4),
              Text(address, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10)),
              Text('RFC: $rfc', textAlign: TextAlign.center, style: const TextStyle(fontSize: 10)),
              Text('TEL: $phone', textAlign: TextAlign.center, style: const TextStyle(fontSize: 10)),
            ],

            if (_ticketHeaderCtrl.text.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                _ticketHeaderCtrl.text.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 10.5),
              ),
            ],

            const SizedBox(height: 6),
            Text(doubleDivider, textAlign: TextAlign.center, maxLines: 1),
            const SizedBox(height: 4),

            if (_ticketMostrarFolioFecha) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'FOLIO: TK-008492',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: _paperWidth == '58mm' ? 9.5 : 11.0,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '18/11/26 14:30',
                    style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.0 : 11.0),
                  ),
                ],
              ),
            ],
            if (_ticketMostrarCliente) ...[
              Text(
                'CLIENTE: Juan Pérez',
                style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0),
              ),
            ],
            if (_ticketMostrarCajero) ...[
              Text(
                'CAJERO: Caja 1 | TURNO: 01A',
                style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0),
              ),
            ],

            const SizedBox(height: 4),
            Text(dividerChar, textAlign: TextAlign.center, maxLines: 1),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'CANT  DESCRIPCIÓN',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: _paperWidth == '58mm' ? 9.5 : 11.0,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  'TOTAL',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: _paperWidth == '58mm' ? 9.5 : 11.0,
                  ),
                ),
              ],
            ),
            Text(dividerChar, textAlign: TextAlign.center, maxLines: 1),

            _buildSampleItemRow('2x Llave Ford c/chip', '\$450.00'),
            if (_ticketMostrarDescuentosRedondeo)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '  (Desc. Mayoreo)',
                      style: TextStyle(
                        color: Colors.black54,
                        fontSize: _paperWidth == '58mm' ? 9.0 : 10.5,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '-\$50.00',
                    style: TextStyle(
                      color: Colors.black54,
                      fontSize: _paperWidth == '58mm' ? 9.0 : 10.5,
                    ),
                  ),
                ],
              ),
            _buildSampleItemRow('1x Control Alarma 315Mhz', '\$350.00'),
            _buildSampleItemRow('1x Programación Llave', '\$250.00'),

            const SizedBox(height: 4),
            Text(dividerChar, textAlign: TextAlign.center, maxLines: 1),

            _buildTotalRow('SUBTOTAL:', '\$1,050.00'),
            if (_ticketMostrarDescuentosRedondeo) ...[
              _buildTotalRow('DESCUENTO:', '-\$50.00'),
              _buildTotalRow('REDONDEO:', '+\$0.00'),
            ],
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'TOTAL A PAGAR:',
                    style: TextStyle(
                      fontSize: _paperWidth == '58mm' ? 11.0 : 13.0,
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '\$1,000.00',
                  style: TextStyle(
                    fontSize: _paperWidth == '58mm' ? 11.5 : 14.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),

            if (_ticketMostrarTotalLetra) ...[
              const SizedBox(height: 4),
              const Text('(UN MIL PESOS 00/100 M.N.)', style: TextStyle(fontSize: 9.5)),
            ],

            const SizedBox(height: 4),
            Text(dividerChar, textAlign: TextAlign.center, maxLines: 1),
            _buildTotalRow('Forma de pago: EFECTIVO', '\$1,000.00'),
            _buildTotalRow('CAMBIO:', '\$0.00'),

            if (_ticketMostrarCodigoBarras) ...[
              const SizedBox(height: 10),
              Center(
                child: Column(
                  children: [
                    Container(
                      height: 24,
                      width: 130,
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: const Center(
                        child: Text(
                          '||| | | |||| | ||| |',
                          style: TextStyle(color: Colors.white, fontSize: 13, letterSpacing: 2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text('TK-008492', style: TextStyle(fontSize: 8)),
                  ],
                ),
              ),
            ],

            if (_ticketFooterCtrl.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _ticketFooterCtrl.text.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10),
              ),
            ],

            if (_ticketGarantiaCtrl.text.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                _ticketGarantiaCtrl.text.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 9.5, fontStyle: FontStyle.italic),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQuoteLivePreview() {
    final businessName = _businessNameCtrl.text.trim().isEmpty ? 'CARprog' : _businessNameCtrl.text.trim();
    final businessSubtitle = _businessSubtitleCtrl.text.trim();
    final rfc = _businessRfcCtrl.text.trim().isEmpty ? 'XAXX010101000' : _businessRfcCtrl.text.trim();
    final phone = _businessPhoneCtrl.text.trim().isEmpty ? '555-123-4567' : _businessPhoneCtrl.text.trim();
    final address = _businessAddressCtrl.text.trim().isEmpty ? 'Av. Tecnológico #405, Col. Centro' : _businessAddressCtrl.text.trim();
    final email = _businessEmailCtrl.text.trim().isEmpty ? 'contacto@carprog.com' : _businessEmailCtrl.text.trim();

    return Container(
      width: 380,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade400, width: 1),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4)),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_logoBase64 != null)
                Container(
                  width: 50,
                  height: 50,
                  margin: const EdgeInsets.only(right: 12),
                  child: Image.memory(base64Decode(_logoBase64!), fit: BoxFit.contain),
                )
              else
                Container(
                  width: 50,
                  height: 50,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F4E79).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.key, color: Color(0xFF1F4E79), size: 28),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(businessName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF1F4E79))),
                    if (businessSubtitle.isNotEmpty)
                      Text(businessSubtitle, style: const TextStyle(fontSize: 10.5, color: Colors.black54)),
                    Text('$address | Tel: $phone', style: const TextStyle(fontSize: 9.5, color: Colors.black54)),
                    Text('RFC: $rfc | Email: $email', style: const TextStyle(fontSize: 9.5, color: Colors.black54)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE3F2FD),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0xFF90CAF9)),
                ),
                child: const Column(
                  children: [
                    Text('COTIZACIÓN', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                    Text('COT-00124', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 20, thickness: 1.5),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Cliente: Taller Mecánico San Juan',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: 8),
              Text('Fecha: 18/11/2026', style: TextStyle(fontSize: 10, color: Colors.black54)),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            color: const Color(0xFF1F4E79),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: const Row(
              children: [
                Expanded(flex: 1, child: Text('Cant', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold))),
                Expanded(flex: 4, child: Text('Descripción / Servicio', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold))),
                Expanded(flex: 2, child: Text('P. Unit', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold))),
                Expanded(flex: 2, child: Text('Total', textAlign: TextAlign.right, style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold))),
              ],
            ),
          ),
          _buildQuoteItemRow('2', 'Llave Virgen Ford c/Chip TP02', '\$225.00', '\$450.00'),
          _buildQuoteItemRow('1', 'Servicio de Corte y Duplicado Láser', '\$150.00', '\$150.00'),
          _buildQuoteItemRow('1', 'Programación de Transponder OBD2', '\$250.00', '\$250.00'),
          const Divider(height: 16),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text('Subtotal:', style: TextStyle(fontSize: 11))),
              SizedBox(width: 8),
              Text('\$850.00', style: TextStyle(fontSize: 11)),
            ],
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text('IVA (16%):', style: TextStyle(fontSize: 11))),
              SizedBox(width: 8),
              Text('\$136.00', style: TextStyle(fontSize: 11)),
            ],
          ),
          const SizedBox(height: 4),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'TOTAL PRESUPUESTO:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: 8),
              Text('\$986.00', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF1F4E79))),
            ],
          ),
          if (_ticketGarantiaCtrl.text.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(4)),
              child: Text(
                'Nota de Garantía: ${_ticketGarantiaCtrl.text.trim()}',
                style: const TextStyle(fontSize: 9, fontStyle: FontStyle.italic, color: Colors.black87),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuoteItemRow(String cant, String desc, String unit, String total) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Expanded(flex: 1, child: Text(cant, style: const TextStyle(fontSize: 10))),
          Expanded(flex: 4, child: Text(desc, style: const TextStyle(fontSize: 10))),
          Expanded(flex: 2, child: Text(unit, textAlign: TextAlign.right, style: const TextStyle(fontSize: 10))),
          Expanded(flex: 2, child: Text(total, textAlign: TextAlign.right, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold))),
        ],
      ),
    );
  }

  Widget _buildSampleItemRow(String name, String price) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              name,
              style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Text(price, style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0)),
        ],
      ),
    );
  }

  Widget _buildTotalRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Text(value, style: TextStyle(fontSize: _paperWidth == '58mm' ? 9.5 : 11.0)),
        ],
      ),
    );
  }

  // ===========================================================================
  // PESTAÑA 4: IMPRESORAS Y HARDWARE
  // ===========================================================================
  Widget _buildHardwareAndPrintersTab() {
    return ListView(
      padding: const EdgeInsets.all(24.0),
      children: [
        // 0. Conexión de Servidor Backend y Cloud / VPS
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud_sync, color: Color(0xFF1F4E79), size: 22),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Servidor Backend y Sincronización Cloud / VPS',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Chip(
                      label: Text(
                        ApiConfigService.instance.hasCustomOverride ? 'Personalizado' : '1 Solo Subdominio / Auto',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      backgroundColor: ApiConfigService.instance.hasCustomOverride
                          ? const Color(0xFFFFF3E0)
                          : const Color(0xFFE8F5E9),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Dirección del servidor Go central que gestiona la base de datos PostgreSQL, analítica predictiva de inventario y sincronización.',
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.link, size: 16, color: Color(0xFF1F4E79)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ApiConfigService.instance.baseUrl,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F4E79),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  icon: const Icon(Icons.settings_ethernet, size: 16),
                  label: const Text('Configurar y Probar Conexión (/health)'),
                  onPressed: () async {
                    await ServerConnectionDialog.show(context);
                    if (mounted) setState(() {});
                  },
                ),
                const Divider(height: 24),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Modo Solo Local (Sin Servidor)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: const Text('Suspende llamadas de sincronización y peticiones en segundo plano para maximizar el ahorro de batería en Android y tablets.', style: TextStyle(fontSize: 12, color: Colors.black54)),
                  value: ApiConfigService.instance.offlineOnlyMode,
                  activeTrackColor: const Color(0xFF1F4E79),
                  onChanged: (val) async {
                    await ApiConfigService.instance.setOfflineOnlyMode(val);
                    if (mounted) setState(() {});
                  },
                ),
              ],
            ),
          ),
        ),

        // Conexión de Impresora
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          margin: const EdgeInsets.only(bottom: 20),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.print, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Configuración de Impresora Térmica (Tickets ESC/POS)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'El sistema se conecta a impresoras térmicas USB mediante el Spooler de Windows o a través de sockets de Red TCP/IP (puerto 9100).',
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 16),

                const Text('Tipo de Conexión:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Windows Spooler (USB / Driver)'),
                      selected: _printerType == PrinterConnectionType.windowsSpooler,
                      onSelected: (val) {
                        if (val) setState(() => _printerType = PrinterConnectionType.windowsSpooler);
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Red Ethernet / Wi-Fi (TCP RAW)'),
                      selected: _printerType == PrinterConnectionType.network,
                      onSelected: (val) {
                        if (val) setState(() => _printerType = PrinterConnectionType.network);
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Diálogo del Sistema'),
                      selected: _printerType == PrinterConnectionType.systemDialog,
                      onSelected: (val) {
                        if (val) setState(() => _printerType = PrinterConnectionType.systemDialog);
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Deshabilitada'),
                      selected: _printerType == PrinterConnectionType.disabled,
                      onSelected: (val) {
                        if (val) setState(() => _printerType = PrinterConnectionType.disabled);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                if (_printerType == PrinterConnectionType.windowsSpooler) ...[
                  Row(
                    children: [
                      Expanded(
                        child: _detectedPrinters.isNotEmpty
                            ? DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _detectedPrinters.contains(_selectedPrinterName) ? _selectedPrinterName : null,
                                decoration: const InputDecoration(
                                  labelText: 'Impresora Detectada en Windows',
                                  border: OutlineInputBorder(),
                                  prefixIcon: Icon(Icons.usb),
                                ),
                                items: _detectedPrinters
                                    .map((p) => DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis, maxLines: 1)))
                                    .toList(),
                                onChanged: (val) => setState(() => _selectedPrinterName = val ?? ''),
                              )
                            : TextField(
                                controller: TextEditingController(text: _selectedPrinterName),
                                decoration: const InputDecoration(
                                  labelText: 'Nombre de Impresora en Windows (ej: POS-80)',
                                  hintText: 'Ej. POS-80 o EPSON TM-T20',
                                  border: OutlineInputBorder(),
                                  prefixIcon: Icon(Icons.usb),
                                ),
                                onChanged: (val) => _selectedPrinterName = val.trim(),
                              ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1F4E79),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                        ),
                        icon: _isDetectingPrinters
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : const Icon(Icons.refresh, size: 16),
                        label: const Text('Detectar Impresoras'),
                        onPressed: _isDetectingPrinters ? null : _detectPrintersFromBackend,
                      ),
                    ],
                  ),
                ] else if (_printerType == PrinterConnectionType.network) ...[
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _printerAddressCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Dirección IP de la Impresora',
                            hintText: '192.168.1.200',
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.lan),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _printerPortCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Puerto TCP',
                            hintText: '9100',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF455A64),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  icon: _isTestingPrinter
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.print_outlined),
                  label: const Text('🖨️ Imprimir Página de Prueba'),
                  onPressed: _isTestingPrinter ? null : _testPrintPage,
                ),
              ],
            ),
          ),
        ),

        // Lector de Código de Barras (Escáner USB / HID)
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.qr_code_scanner, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Lector de Código de Barras y Diagnóstico de Ráfaga',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Pruebe aquí su pistola láser o lector inalámbrico USB/HID. El sistema medirá el tiempo de ráfaga para verificar que el lector envía los caracteres en menos de 100ms.',
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _barcodeTestCtrl,
                  focusNode: _barcodeTestFocus,
                  decoration: InputDecoration(
                    labelText: 'Haga clic aquí y dispare el escáner láser',
                    hintText: 'Escanee cualquier código de producto o llave...',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.barcode_reader),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        setState(() {
                          _barcodeTestCtrl.clear();
                          _lastBarcodeRead = '';
                          _barcodeCharCount = 0;
                          _barcodeDurationMs = 0;
                        });
                      },
                    ),
                  ),
                  onChanged: (val) {
                    final now = DateTime.now();
                    _barcodeStartTime ??= now;
                    if (val.isNotEmpty) {
                      setState(() {
                        _lastBarcodeRead = val;
                        _barcodeCharCount = val.length;
                        _barcodeDurationMs = now.difference(_barcodeStartTime!).inMilliseconds;
                      });
                    }
                  },
                  onSubmitted: (val) {
                    setState(() {
                      _lastBarcodeRead = val;
                      _barcodeCharCount = val.length;
                      _barcodeStartTime = null;
                    });
                  },
                ),
                if (_lastBarcodeRead.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFA5D6A7)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle, color: Color(0xFF2E7D32)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Lectura Exitosa: "$_lastBarcodeRead" ($_barcodeCharCount caracteres) en ${_barcodeDurationMs}ms (Ráfaga HID correcta)',
                            style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF1B5E20), fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _detectPrintersFromBackend() async {
    setState(() => _isDetectingPrinters = true);
    try {
      final printers = await widget.printerService?.fetchInstalledPrinters() ?? [];
      setState(() {
        _detectedPrinters = printers;
        if (printers.isNotEmpty && _selectedPrinterName.isEmpty) {
          _selectedPrinterName = printers.first;
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(printers.isEmpty
                ? 'No se detectaron impresoras instaladas en el sistema operativo.'
                : '✅ Se detectaron ${printers.length} impresoras en Windows.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {} finally {
      if (mounted) setState(() => _isDetectingPrinters = false);
    }
  }

  Future<void> _testPrintPage() async {
    if (widget.printerService == null) return;
    setState(() => _isTestingPrinter = true);
    try {
      final res = await widget.printerService!.printTestPage();
      if (mounted) {
        PrinterService.showPrintResultFeedback(context, res);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error enviando prueba: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isTestingPrinter = false);
    }
  }

  // ===========================================================================
  // PESTAÑA 5: CAJEROS Y PERMISOS (RBAC SEGÚN CAJEROS.PNG)
  // ===========================================================================
  static const List<Map<String, dynamic>> _permissionCategories = [
    {
      'name': 'Ventas',
      'color': Color(0xFF1565C0),
      'permissions': [
        {'key': 'ventas_cobrar', 'label': 'Cobrar un ticket'},
        {'key': 'ventas_art_comun', 'label': 'Utilizar Producto Común'},
        {'key': 'ventas_entradas', 'label': 'Registrar Entradas'},
        {'key': 'ventas_salidas', 'label': 'Registrar Salidas'},
        {'key': 'ventas_precios', 'label': 'Aplicar Precio de Mayoreo y Descuentos'},
        {'key': 'ventas_historial', 'label': 'Revisar el historial de Ventas'},
        {'key': 'ventas_credito', 'label': 'Cobrar a crédito.'},
      ],
    },
    {
      'name': 'Productos',
      'color': Color(0xFFE65100),
      'permissions': [
        {'key': 'prod_crear', 'label': 'Crear productos'},
        {'key': 'prod_modificar', 'label': 'Modificar productos'},
        {'key': 'prod_eliminar', 'label': 'Eliminar productos'},
        {'key': 'prod_reporte', 'label': 'Ver reporte de Ventas'},
        {'key': 'prod_departamentos', 'label': 'Crear promociones / deptos'},
      ],
    },
    {
      'name': 'Inventario',
      'color': Color(0xFF6A1B9A),
      'permissions': [
        {'key': 'inv_agregar', 'label': 'Agregar mercancía'},
        {'key': 'inv_existencias', 'label': 'Ver existencias y mínimos'},
        {'key': 'inv_ajustar', 'label': 'Ajustar el inventario'},
        {'key': 'inv_movimientos', 'label': 'Ver movimiento de inventarios'},
      ],
    },
    {
      'name': 'Clientes',
      'color': Color(0xFF2E7D32),
      'permissions': [
        {'key': 'cli_credito', 'label': 'Administrar crédito de clientes'},
        {'key': 'cli_gestionar', 'label': 'Crear, modificar o eliminar'},
      ],
    },
    {
      'name': 'Otros',
      'color': Color(0xFF455A64),
      'permissions': [
        {'key': 'otros_config', 'label': 'Cambiar la configuración'},
        {'key': 'otros_corte', 'label': 'Realizar el corte del día'},
        {'key': 'otros_ganancia', 'label': 'Ver Ganancia del día'},
      ],
    },
  ];

  Widget _buildCashierPermissionsTab() {
    final bool isUserAdmin = widget.authController == null || widget.authController!.isAdmin;
    final bool isSelectedAdmin = _selectedUser?.isAdmin == true || _userIdCtrl.text == 'admin-001';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 850;

        final listSection = Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(isUserAdmin ? Icons.people_alt : Icons.account_circle, color: const Color(0xFF1F4E79), size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isUserAdmin ? 'CAJEROS' : 'MI CUENTA',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: 'Actualizar lista',
                      onPressed: _loadUsers,
                    ),
                  ],
                ),
                if (isUserAdmin) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _userSearchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Buscar cajero o usuario...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _userSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16),
                              onPressed: () {
                                _userSearchCtrl.clear();
                                _loadUsers();
                              },
                            )
                          : null,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    onChanged: (val) => _loadUsers(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1F4E79),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          icon: const Icon(Icons.person_add, size: 16),
                          label: const Text('Nuevo Cajero', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: _startNewCashier,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.red.shade700,
                            side: BorderSide(color: Colors.red.shade300),
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          ),
                          icon: const Icon(Icons.person_remove, size: 16),
                          label: const Text('Dar de baja', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: (_selectedUser != null && !_selectedUser!.isAdmin && !_isCreatingNewUser)
                              ? _deleteCurrentCashier
                              : null,
                        ),
                      ),
                    ],
                  ),
                ],
                const Divider(height: 24),
                if (_isLoadingUsers)
                  const Center(child: Padding(padding: EdgeInsets.all(24.0), child: CircularProgressIndicator()))
                else if (_users.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16.0),
                    child: Text('No se encontraron usuarios.', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
                  )
                else
                  Expanded(
                    child: ListView.separated(
                      shrinkWrap: !isWide,
                      physics: isWide ? const AlwaysScrollableScrollPhysics() : const NeverScrollableScrollPhysics(),
                      itemCount: _users.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: Colors.grey.shade200),
                      itemBuilder: (context, index) {
                        final u = _users[index];
                        final isSelected = !_isCreatingNewUser && _selectedUser?.id == u.id;
                        return ListTile(
                          selected: isSelected,
                          selectedTileColor: const Color(0xFF1F4E79).withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                          leading: CircleAvatar(
                            backgroundColor: u.isAdmin ? const Color(0xFFFFB74D) : const Color(0xFF1F4E79),
                            foregroundColor: Colors.white,
                            radius: 16,
                            child: Icon(u.isAdmin ? Icons.admin_panel_settings : Icons.person, size: 18),
                          ),
                          title: Text(
                            u.nombre,
                            style: TextStyle(fontWeight: isSelected ? FontWeight.bold : FontWeight.w600, fontSize: 13),
                          ),
                          subtitle: Text(
                            u.isAdmin ? 'Administrador' : (u.activo ? 'Cajero Activo' : 'Inactivo'),
                            style: TextStyle(fontSize: 11, color: u.activo ? Colors.black54 : Colors.red),
                          ),
                          trailing: isSelected
                              ? const Icon(Icons.arrow_forward_ios, size: 14, color: Color(0xFF1F4E79))
                              : null,
                          onTap: () => setState(() => _selectUser(u)),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );

        final editorSection = Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                  children: [
                    Icon(
                      _isCreatingNewUser ? Icons.person_add_alt : Icons.edit_note,
                      color: const Color(0xFF1F4E79),
                      size: 24,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isCreatingNewUser
                            ? 'NUEVO CAJERO'
                            : 'MODIFICAR CAJERO - ${_userNameCtrl.text.isNotEmpty ? _userNameCtrl.text : "Cajero"}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (isSelectedAdmin)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.amber.shade400),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.verified_user, color: Colors.orange, size: 24),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'El usuario Administrador posee permisos globales irrevocables inalterables. Su rol, activación y permisos no pueden ser modificados.',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.brown),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!isUserAdmin)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.red.shade300),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.lock_outline, color: Colors.red, size: 24),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Modo solo lectura: Su usuario actual no es Administrador. Solo el Administrador puede modificar los permisos de los cajeros.',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.red),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Formulario de Datos Básicos
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 160,
                      child: TextField(
                        controller: _userIdCtrl,
                        enabled: _isCreatingNewUser && isUserAdmin,
                        decoration: InputDecoration(
                          labelText: 'Usuario / ID',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 180,
                      child: TextField(
                        key: const Key('input_cashier_password'),
                        controller: _userPinCtrl,
                        enabled: isUserAdmin && !isSelectedAdmin,
                        obscureText: !_isCashierPasswordVisible,
                        decoration: InputDecoration(
                          labelText: 'Clave / Contraseña',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                          suffixIcon: isUserAdmin && !isSelectedAdmin
                              ? IconButton(
                                  key: const Key('btn_toggle_cashier_password'),
                                  icon: Icon(
                                    _isCashierPasswordVisible ? Icons.visibility_off : Icons.visibility,
                                    size: 18,
                                    color: Colors.blueGrey,
                                  ),
                                  tooltip: _isCashierPasswordVisible ? 'Ocultar contraseña' : 'Ver contraseña',
                                  onPressed: () {
                                    setState(() {
                                      _isCashierPasswordVisible = !_isCashierPasswordVisible;
                                    });
                                  },
                                )
                              : null,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 280,
                      child: TextField(
                        controller: _userNameCtrl,
                        enabled: isUserAdmin && !isSelectedAdmin,
                        decoration: InputDecoration(
                          labelText: 'Nombre completo',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),

                // Grupos de permisos según Cajeros.png
                Text(
                  'PERMISOS ASIGNADOS AL CAJERO',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.blueGrey.shade800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Active las casillas de las funciones que el cajero podrá desempeñar de manera autónoma.',
                  style: TextStyle(fontSize: 11, color: Colors.black54),
                ),
                const SizedBox(height: 12),

                // Matriz de 5 Grupos
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: _permissionCategories.map((cat) {
                    final catName = cat['name'] as String;
                    final catColor = cat['color'] as Color;
                    final perms = cat['permissions'] as List<Map<String, String>>;

                    return Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        width: 280,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: catColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                catName,
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: catColor),
                              ),
                            ),
                            const SizedBox(height: 8),
                            ...perms.map((p) {
                              final key = p['key']!;
                              final label = p['label']!;
                              final val = isSelectedAdmin ? true : (_userPermissions[key] ?? false);

                              return CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                                title: Text(label, style: const TextStyle(fontSize: 12)),
                                value: val,
                                activeColor: catColor,
                                onChanged: (isUserAdmin && !isSelectedAdmin)
                                    ? (bool? checked) {
                                        setState(() {
                                          _userPermissions[key] = checked ?? false;
                                        });
                                      }
                                    : null,
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 12),

                // Botones de acción del cajero
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.end,
                  children: [
                    if (_selectedUser != null && !_isCreatingNewUser)
                      ElevatedButton.icon(
                        key: Key(isUserAdmin ? 'btn_change_password' : 'btn_change_my_password'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1F4E79),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.password, size: 16),
                        label: Text(isUserAdmin ? 'Cambiar Contraseña' : 'Cambiar Mi Contraseña'),
                        onPressed: () => _showChangePasswordDialog(context, _selectedUser!),
                      ),
                    if (isUserAdmin)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.close, size: 16),
                        label: const Text('Cancelar'),
                        onPressed: () {
                          if (_users.isNotEmpty) {
                            setState(() => _selectUser(_selectedUser ?? _users.first));
                          }
                        },
                      ),
                    if (isUserAdmin)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2E7D32),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.save, size: 16),
                        label: const Text('Guardar Cajero', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: !isSelectedAdmin ? () => _saveCurrentCashier() : null,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

        if (isWide) {
          return Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 320, child: listSection),
                const SizedBox(width: 16),
                Expanded(child: editorSection),
              ],
            ),
          );
        } else {
          return ListView(
            padding: const EdgeInsets.all(16.0),
            children: [
              SizedBox(height: 380, child: listSection),
              const SizedBox(height: 16),
              SizedBox(height: 650, child: editorSection),
            ],
          );
        }
      },
    );
  }

  // ===========================================================================
  // PESTAÑA 6: FACTURACIÓN CFDI
  // ===========================================================================
  Widget _buildCfdiTab() {
    return ListView(
      padding: const EdgeInsets.all(24.0),
      children: [
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.description_outlined, color: Color(0xFF1F4E79), size: 22),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Parámetros Fiscales para Facturación Electrónica CFDI 4.0',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1F4E79)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Configure los valores emisores para la generación de comprobantes fiscales digitales y cotizaciones formales.',
                  style: TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _cfdiRegimenCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Régimen Fiscal del Emisor (SAT)',
                    hintText: '612 - Personas Físicas con Actividades Empresariales',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _cfdiLugarExpedicionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Lugar de Expedición (Código Postal)',
                    hintText: '76000',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cfdiSerieCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Serie de Facturación',
                          hintText: 'A',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _cfdiFolioCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Folio Consecutivo Actual',
                          hintText: '1',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

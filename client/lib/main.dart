import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

// Dependencias de SQLite
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

// Repositorios y Servicios Locales
import 'core/config/api_config_service.dart';
import 'core/web_storage_reset.dart';
import 'data/hardware/printer_service.dart';
import 'data/inventory/inventory_api_client.dart';
import 'data/local/business_config.dart';
import 'data/local/database_helper.dart';
import 'data/repositories/sales_repository.dart';
import 'data/repositories/shift_repository.dart';
import 'data/repositories/user_repository.dart';
import 'data/sync/sync_api_client.dart';
import 'data/sync/sync_worker.dart';

// Controladores Reactivos
import 'presentation/controllers/alerts_controller.dart';
import 'presentation/controllers/auth_controller.dart';
import 'presentation/controllers/cart_controller.dart';
import 'presentation/controllers/shift_controller.dart';

// Pantallas
import 'presentation/screens/login_screen.dart';
import 'presentation/screens/pos_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Inicializar la factoría SQLite Web de inmediato (sin bloqueo)
  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
  }

  // 2. Pintar UI de arranque inmediatamente (anti-pantalla-blanca)
  runApp(const _PosBootstrapApp());
}

class _InitializedServices {
  final CartController cartController;
  final SyncWorker syncWorker;
  final AlertsController alertsController;
  final ShiftController shiftController;
  final InventoryApiClient inventoryApiClient;
  final PrinterService printerService;
  final AuthController authController;

  const _InitializedServices({
    required this.cartController,
    required this.syncWorker,
    required this.alertsController,
    required this.shiftController,
    required this.inventoryApiClient,
    required this.printerService,
    required this.authController,
  });
}

/// Pantalla de arranque 100% Offline-First y fail-safe:
/// - Pinta UI desde el primer frame con progreso paso a paso (1/3, 2/3, 3/3).
/// - Nunca realiza llamadas HTTP al backend durante el arranque.
/// - Aplica timeout estricto de 8 segundos a SQLite local.
/// - Si ocurre error o bloqueo en IndexedDB, muestra el error + "Reintentar"
///   y "Restablecer base local (Web)".
class _PosBootstrapApp extends StatefulWidget {
  const _PosBootstrapApp();

  @override
  State<_PosBootstrapApp> createState() => _PosBootstrapAppState();
}

class _PosBootstrapAppState extends State<_PosBootstrapApp> {
  _InitializedServices? _services;
  String _statusText = '1/3 Cargando configuración...';
  String? _errorMessage;
  bool _isResettingDb = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    if (mounted) {
      setState(() {
        _errorMessage = null;
        _isResettingDb = false;
        _statusText = '1/3 Cargando configuración...';
      });
    }

    try {
      // Paso 1/3: Preferencias locales de API (sin llamadas HTTP)
      try {
        await ApiConfigService.instance.init().timeout(const Duration(seconds: 3));
      } catch (e) {
        debugPrint('[Bootstrap] Aviso en ApiConfigService.init (usando valores por defecto): $e');
      }

      // Paso 2/3: Apertura rápida de SQLite local (timeout máximo estricto de 8 segundos)
      if (mounted) {
        setState(() => _statusText = '2/3 Abriendo base local SQLite...');
      }

      final dbHelper = DatabaseHelper.instance;
      await dbHelper.database.timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw TimeoutException(
          'La base de datos local (SQLite/IndexedDB) excedió el límite de 8 segundos. '
          'Si usas Brave y quedó bloqueada de una sesión anterior, pulsa "Restablecer base local (Web)".',
        ),
      );

      // Paso 3/3: Configuración del negocio e instanciación local (sin tráfico de red)
      if (mounted) {
        setState(() => _statusText = '3/3 Iniciando interfaz...');
      }

      try {
        await BusinessConfig.load(dbHelper: dbHelper).timeout(const Duration(seconds: 3));
      } catch (e) {
        debugPrint('[Bootstrap] Aviso en BusinessConfig.load (usando valores por defecto): $e');
      }

      final apiConfig = ApiConfigService.instance;

      // Repositorios 100% locales
      final salesRepo = SalesRepository(dbHelper: dbHelper);
      final shiftRepo = ShiftRepository(dbHelper: dbHelper);
      final userRepo = UserRepository(dbHelper: dbHelper);

      // Servicios de Red y Sincronización (NO inician HTTP hasta después de pintar la app)
      final syncApiClient = SyncApiClient(baseUrl: apiConfig.baseUrl);
      final syncWorker = SyncWorker(dbHelper: dbHelper, apiClient: syncApiClient);
      final inventoryApiClient = InventoryApiClient(baseUrl: apiConfig.baseUrl);
      final printerService = PrinterService();

      apiConfig.addListener(() {
        syncApiClient.updateBaseUrl(apiConfig.baseUrl);
        inventoryApiClient.updateBaseUrl(apiConfig.baseUrl);
        printerService.updateBackendUrl(apiConfig.baseUrl);
      });

      // Controladores Reactivos
      final cartController = CartController(salesRepository: salesRepo);
      final alertsController = AlertsController(apiClient: inventoryApiClient);
      final shiftController = ShiftController(shiftRepository: shiftRepo);
      final authController = AuthController(userRepository: userRepo);

      if (!mounted) return;
      setState(() {
        _services = _InitializedServices(
          cartController: cartController,
          syncWorker: syncWorker,
          alertsController: alertsController,
          shiftController: shiftController,
          inventoryApiClient: inventoryApiClient,
          printerService: printerService,
          authController: authController,
        );
      });

      // Regla estricta Offline-First: arrancar SyncWorker en segundo plano DESPUÉS
      // de que LoginScreen/PosScreen ya se haya renderizado.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future<void>.delayed(const Duration(seconds: 2), () {
          syncWorker.start();
        });
      });
    } catch (e, st) {
      debugPrint('[Bootstrap] Error crítico de inicialización: $e\n$st');
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _handleResetLocalDb() async {
    if (_isResettingDb) return;
    setState(() {
      _isResettingDb = true;
      _errorMessage = null;
      _statusText = 'Restableciendo base local (Web)...';
    });
    await resetLocalWebDatabaseAndReload();
    if (mounted) {
      await _bootstrap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;
    if (services != null) {
      return PosApp(
        cartController: services.cartController,
        syncWorker: services.syncWorker,
        alertsController: services.alertsController,
        shiftController: services.shiftController,
        inventoryApiClient: services.inventoryApiClient,
        printerService: services.printerService,
        authController: services.authController,
      );
    }

    return MaterialApp(
      title: 'POS Offline-First',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1F4E79),
        scaffoldBackgroundColor: const Color(0xFFECEFF1),
      ),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Card(
              margin: const EdgeInsets.all(24),
              elevation: 3,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _errorMessage == null ? Icons.point_of_sale : Icons.error_outline,
                      size: 48,
                      color: _errorMessage == null
                          ? const Color(0xFF1F4E79)
                          : const Color(0xFFC62828),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'POS CARprog',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1F4E79),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_errorMessage == null) ...[
                      const CircularProgressIndicator(color: Color(0xFF1F4E79)),
                      const SizedBox(height: 16),
                      Text(
                        _statusText,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 14, color: Color(0xFF455A64)),
                      ),
                    ] else ...[
                      const Text(
                        'No se pudo completar el arranque local:',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFC62828)),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFEBEE),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFEF9A9A)),
                        ),
                        child: SelectableText(
                          _errorMessage!,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF7F0000)),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1F4E79),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            ),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Reintentar'),
                            onPressed: _isResettingDb ? null : _bootstrap,
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFC62828),
                              side: const BorderSide(color: Color(0xFFC62828)),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            ),
                            icon: const Icon(Icons.delete_sweep_outlined),
                            label: const Text('Restablecer base local (Web)'),
                            onPressed: _isResettingDb ? null : _handleResetLocalDb,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PosApp extends StatelessWidget {
  final CartController cartController;
  final SyncWorker syncWorker;
  final AlertsController alertsController;
  final ShiftController shiftController;
  final InventoryApiClient inventoryApiClient;
  final PrinterService printerService;
  final AuthController authController;

  const PosApp({
    super.key,
    required this.cartController,
    required this.syncWorker,
    required this.alertsController,
    required this.shiftController,
    required this.inventoryApiClient,
    required this.printerService,
    required this.authController,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'POS Offline-First',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1F4E79),
        scaffoldBackgroundColor: const Color(0xFFECEFF1),
      ),
      home: ListenableBuilder(
        listenable: authController,
        builder: (context, _) {
          if (!authController.isAuthenticated) {
            return LoginScreen(
              key: const ValueKey('login_screen'),
              authController: authController,
            );
          }
          return PosScreen(
            key: ValueKey('pos_screen_${authController.currentUser?.id ?? "active"}'),
            cartController: cartController,
            syncWorker: syncWorker,
            alertsController: alertsController,
            shiftController: shiftController,
            inventoryApiClient: inventoryApiClient,
            printerService: printerService,
            authController: authController,
            usuarioId: authController.currentUser?.nombre ?? 'Cajero Principal',
            nombreNegocio: 'CERRAJERÍA Y ELECTRÓNICA AUTOMOTRIZ',
          );
        },
      ),
    );
  }
}

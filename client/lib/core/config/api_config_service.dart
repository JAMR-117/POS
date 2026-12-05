import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Servicio centralizado de resolución y conmutación de URL del Backend.
///
/// Prioridad de resolución:
/// 1. Override manual persistido en SharedPreferences (editable por el usuario en Settings o Login).
/// 2. Variable inyectada en tiempo de compilación (--dart-define=API_BASE_URL=https://...).
/// 3. Autodetección inteligente en Web (1 solo subdominio):
///    - Si se navega en un dominio de producción (ej. https://pos.tudominio.com),
///      utiliza automáticamente el mismo origen [Uri.base.origin] sin problemas de CORS.
///    - Si se está en localhost/127.0.0.1 (desarrollo local), usa http://127.0.0.1:8080.
class ApiConfigService extends ChangeNotifier {
  static const String prefKeyOverride = 'pos_api_base_url_override';
  static const String prefKeyOfflineOnly = 'pos_offline_only_mode';
  static const String compileTimeBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: '');

  static final ApiConfigService instance = ApiConfigService._internal();

  ApiConfigService._internal();

  String? _customOverride;
  bool _offlineOnlyMode = false;
  bool _initialized = false;

  /// Retorna si el servicio ya cargó las preferencias guardadas
  bool get isInitialized => _initialized;

  /// Retorna el override manual si existe
  String? get customOverride => _customOverride;

  /// Indica si la app opera en modo 100% local sin servidor ni sincronización (ahorro de batería)
  bool get offlineOnlyMode => _offlineOnlyMode;

  /// Indica si la URL actual proviene de un override manual
  bool get hasCustomOverride => _customOverride != null && _customOverride!.trim().isNotEmpty;

  /// URL de compilación inyectada (si existe)
  String get compileTimeUrl => compileTimeBaseUrl.trim();

  /// Inicializa cargando las preferencias persistidas
  Future<void> init() async {
    if (_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _customOverride = prefs.getString(prefKeyOverride);
      _offlineOnlyMode = prefs.getBool(prefKeyOfflineOnly) ?? false;
      _initialized = true;
      notifyListeners();
    } catch (e) {
      debugPrint('[ApiConfigService] Error cargando preferencias de URL y modo offline: $e');
      _initialized = true;
    }
  }

  /// Activa o desactiva el modo "Solo Local (Sin Servidor)" para ahorrar batería y tráfico
  Future<void> setOfflineOnlyMode(bool enabled) async {
    _offlineOnlyMode = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKeyOfflineOnly, enabled);
    } catch (e) {
      debugPrint('[ApiConfigService] Error persistiendo offlineOnlyMode: $e');
    }
    notifyListeners();
  }

  /// Retorna la URL base activa garantizada sin barra final
  String get baseUrl {
    // 1. Override de SharedPreferences
    if (_customOverride != null && _customOverride!.trim().isNotEmpty) {
      return _cleanUrl(_customOverride!.trim());
    }

    // 2. Variable inyectada en compilación
    if (compileTimeBaseUrl.trim().isNotEmpty) {
      return _cleanUrl(compileTimeBaseUrl.trim());
    }

    // 3. Autodetección inteligente en Web (1 solo subdominio)
    if (kIsWeb) {
      try {
        final currentUri = Uri.base;
        final host = currentUri.host.toLowerCase();
        if (host.isNotEmpty && host != 'localhost' && host != '127.0.0.1' && host != '0.0.0.0') {
          // Servidor en producción VPS / Raspberry Pi: Flutter Web y Go conviven en el mismo origen
          return _cleanUrl(currentUri.origin);
        }
      } catch (_) {
        // Fallback si Uri.base no está disponible
      }
    }

    // Fallback estándar en desarrollo local
    return 'http://127.0.0.1:8080';
  }

  /// Permite establecer o borrar un override de URL manual
  Future<void> setCustomOverride(String? newUrl) async {
    final cleaned = (newUrl != null && newUrl.trim().isNotEmpty) ? _cleanUrl(newUrl.trim()) : null;
    _customOverride = cleaned;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (cleaned != null) {
        await prefs.setString(prefKeyOverride, cleaned);
      } else {
        await prefs.remove(prefKeyOverride);
      }
    } catch (e) {
      debugPrint('[ApiConfigService] Error persistiendo override de URL: $e');
    }

    notifyListeners();
  }

  /// Restablece la URL a la configuración automática por defecto
  Future<void> resetToDefault() async {
    await setCustomOverride(null);
  }

  /// Prueba la conectividad realizando un GET al endpoint /health
  ///
  /// Retorna un mapa con { 'success': bool, 'message': String, 'statusCode': int? }
  Future<Map<String, dynamic>> testConnection([String? candidateUrl]) async {
    final targetBase = (candidateUrl != null && candidateUrl.trim().isNotEmpty)
        ? _cleanUrl(candidateUrl.trim())
        : baseUrl;

    final healthUri = Uri.parse('$targetBase/health');

    try {
      final client = http.Client();
      final response = await client.get(
        healthUri,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 4));

      client.close();

      if (response.statusCode == 200) {
        String dbInfo = '';
        try {
          final data = jsonDecode(response.body);
          if (data is Map && data['database'] != null) {
            dbInfo = ' (Base de datos: ${data['database']})';
          }
        } catch (_) {}

        return {
          'success': true,
          'statusCode': response.statusCode,
          'message': '¡Conexión exitosa con el Backend!$dbInfo',
        };
      } else {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': 'El servidor respondió con código HTTP ${response.statusCode}.',
        };
      }
    } on TimeoutException {
      return {
        'success': false,
        'statusCode': null,
        'message': 'Tiempo de espera agotado al conectar con $healthUri (4s). Verifique que el backend esté en ejecución.',
      };
    } catch (e) {
      return {
        'success': false,
        'statusCode': null,
        'message': 'Error de red al conectar con $healthUri: $e',
      };
    }
  }

  static String _cleanUrl(String url) {
    var u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    return u.replaceAll(RegExp(r'/+$'), '');
  }
}

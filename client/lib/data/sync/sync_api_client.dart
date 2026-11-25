import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/config/api_config_service.dart';
import 'sync_models.dart';

class SyncApiException implements Exception {
  final String message;
  final int? statusCode;
  SyncApiException(this.message, {this.statusCode});

  @override
  String toString() => 'SyncApiException: $message (Status: $statusCode)';
}

class SyncApiClient {
  String baseUrl;
  final http.Client _client;
  final Duration timeout;

  SyncApiClient({
    String? baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 5), // Fail-fast estricto
  })  : baseUrl = baseUrl ?? ApiConfigService.instance.baseUrl,
        _client = client ?? http.Client();

  /// Actualiza dinámicamente la URL base si cambia la configuración
  void updateBaseUrl(String newUrl) {
    baseUrl = newUrl;
  }

  /// Despacha un lote de eventos al backend central en Go (/api/v1/sync)
  Future<SyncBatchResponse> sendBatch(List<SyncEvent> events) async {
    if (events.isEmpty) {
      return SyncBatchResponse(acknowledgedIds: []);
    }

    final endpoint = Uri.parse('$baseUrl/api/v1/sync');
    final requestBody = jsonEncode({
      'batch_size': events.length,
      'sent_at': DateTime.now().toUtc().toIso8601String(),
      'events': events.map((e) => e.toJson()).toList(),
    });

    try {
      final response = await _client
          .post(
            endpoint,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: requestBody,
          )
          .timeout(timeout);

      if (response.statusCode == 200 || response.statusCode == 207) {
        final Map<String, dynamic> decoded = jsonDecode(response.body);
        return SyncBatchResponse.fromJson(decoded);
      } else {
        throw SyncApiException(
          'El backend rechazó el lote: ${response.body}',
          statusCode: response.statusCode,
        );
      }
    } on http.ClientException catch (e) {
      throw SyncApiException('Sin conexión física o host inalcanzable: ${e.message}');
    } on TimeoutException {
      throw SyncApiException('Tiempo de espera agotado al despachar lote (Timeout).');
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException('Fallo inesperado de transporte: $e');
    }
  }

  /// Verifica la disponibilidad del backend mediante el endpoint de salud
  Future<bool> checkHealth() async {
    try {
      final endpoint = Uri.parse('$baseUrl/health');
      final response = await _client.get(endpoint).timeout(const Duration(seconds: 3));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Descarga el catálogo consolidado de productos y clientes desde PostgreSQL (/api/v1/sync/pull)
  Future<Map<String, dynamic>> pullUpdates({String? tiendaId}) async {
    final uri = Uri.parse('$baseUrl/api/v1/sync/pull').replace(
      queryParameters: tiendaId != null ? {'tienda_id': tiendaId} : null,
    );
    try {
      final response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      } else {
        throw SyncApiException('Error en pull updates: ${response.body}', statusCode: response.statusCode);
      }
    } catch (e) {
      if (e is SyncApiException) rethrow;
      throw SyncApiException('Fallo al descargar actualizaciones (Pull): $e');
    }
  }

  void dispose() {
    _client.close();
  }
}

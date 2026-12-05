import 'package:flutter/material.dart';
import '../../core/config/api_config_service.dart';

/// Diálogo modal interactivo para consultar, probar y personalizar la URL de conexión
/// con el Backend central (disponible desde LoginScreen y SettingsScreen).
class ServerConnectionDialog extends StatefulWidget {
  const ServerConnectionDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => const ServerConnectionDialog(),
    );
  }

  @override
  State<ServerConnectionDialog> createState() => _ServerConnectionDialogState();
}

class _ServerConnectionDialogState extends State<ServerConnectionDialog> {
  final TextEditingController _urlController = TextEditingController();
  final ApiConfigService _configService = ApiConfigService.instance;

  bool _isTesting = false;
  bool? _testSuccess;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    _urlController.text = _configService.customOverride ?? _configService.baseUrl;
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _handleTestConnection() async {
    final candidate = _urlController.text.trim();
    if (candidate.isEmpty) return;

    setState(() {
      _isTesting = true;
      _testSuccess = null;
      _testMessage = null;
    });

    final result = await _configService.testConnection(candidate);

    if (mounted) {
      setState(() {
        _isTesting = false;
        _testSuccess = result['success'] as bool? ?? false;
        _testMessage = result['message'] as String? ?? '';
      });
    }
  }

  Future<void> _handleSave() async {
    final candidate = _urlController.text.trim();
    if (candidate.isEmpty) {
      await _configService.resetToDefault();
    } else {
      await _configService.setCustomOverride(candidate);
    }

    if (mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('URL del servidor actualizada: ${_configService.baseUrl}'),
          backgroundColor: const Color(0xFF2E7D32),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleReset() async {
    await _configService.resetToDefault();
    setState(() {
      _urlController.text = _configService.baseUrl;
      _testSuccess = null;
      _testMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final dialogWidth = (mediaQuery.size.width - 32).clamp(280.0, 560.0);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: dialogWidth),
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom: mediaQuery.viewInsets.bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Encabezado Azul Marino
              Container(
                color: const Color(0xFF1F4E79),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_sync_outlined, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Conexión con el Servidor Backend',
                        style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: 'Cerrar',
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Resumen de estado actual
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE3F2FD),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF90CAF9)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.info_outline, size: 16, color: Color(0xFF0D47A1)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _configService.hasCustomOverride
                                      ? 'Modo: Override Personalizado Activo'
                                      : 'Modo: Detección Automática Inteligente',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: Color(0xFF0D47A1),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'URL Activa: ${_configService.baseUrl}',
                            style: const TextStyle(fontSize: 12, color: Colors.black87),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Modo Solo Local (Sin Servidor)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      subtitle: const Text(
                        'Ahorro de batería y datos: suspende la sincronización periódica en segundo plano para operar 100% autónomo.',
                        style: TextStyle(fontSize: 11, color: Colors.black54),
                      ),
                      value: _configService.offlineOnlyMode,
                      activeTrackColor: const Color(0xFF1F4E79),
                      onChanged: (val) async {
                        await _configService.setOfflineOnlyMode(val);
                        if (mounted) setState(() {});
                      },
                    ),

                    const SizedBox(height: 12),

                    const Text(
                      'Dirección URL o Dominio del Backend:',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _urlController,
                      decoration: const InputDecoration(
                        hintText: 'https://pos.tudominio.com o http://127.0.0.1:8080',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.link),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'En despliegues de un solo subdominio (Caddy), la URL coincide con el origen actual de la app web sin requerir configuración adicional.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                    const SizedBox(height: 16),

                    // Botón Probar Conexión
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF1F4E79),
                              side: const BorderSide(color: Color(0xFF1F4E79)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            icon: _isTesting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.network_check, size: 18),
                            label: Text(
                              _isTesting ? 'Probando...' : 'Probar Conexión (/health)',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            onPressed: _isTesting ? null : _handleTestConnection,
                          ),
                        ),
                        if (_configService.hasCustomOverride) ...[
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'Restablecer a detección automática',
                            child: IconButton(
                              icon: const Icon(Icons.restore, color: Colors.black54),
                              onPressed: _isTesting ? null : _handleReset,
                            ),
                          ),
                        ],
                      ],
                    ),

                    // Resultado de la prueba
                    if (_testMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: (_testSuccess == true) ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: (_testSuccess == true) ? const Color(0xFFA5D6A7) : const Color(0xFFEF9A9A),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              (_testSuccess == true) ? Icons.check_circle : Icons.error_outline,
                              size: 18,
                              color: (_testSuccess == true) ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _testMessage!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: (_testSuccess == true) ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // Acciones Guardar / Cancelar
                    OverflowBar(
                      alignment: MainAxisAlignment.end,
                      spacing: 8,
                      overflowSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancelar'),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1F4E79),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          ),
                          icon: const Icon(Icons.save, size: 18),
                          label: const Text('Guardar'),
                          onPressed: _handleSave,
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
    );
  }
}

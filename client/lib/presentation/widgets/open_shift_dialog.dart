import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/utils/responsive_layout.dart';
import '../controllers/shift_controller.dart';

class OpenShiftDialog extends StatefulWidget {
  final ShiftController shiftController;
  final String usuarioId;
  final bool canCancel;

  const OpenShiftDialog({
    super.key,
    required this.shiftController,
    this.usuarioId = 'cajero-principal',
    this.canCancel = false,
  });

  static Future<bool> show(
    BuildContext context,
    ShiftController controller, {
    String usuarioId = 'cajero-principal',
    bool canCancel = false,
  }) async {
    final res = await showDialog<bool>(
      context: context,
      barrierDismissible: canCancel,
      builder: (_) => OpenShiftDialog(
        shiftController: controller,
        usuarioId: usuarioId,
        canCancel: canCancel,
      ),
    );
    return res ?? false;
  }

  @override
  State<OpenShiftDialog> createState() => _OpenShiftDialogState();
}

class _OpenShiftDialogState extends State<OpenShiftDialog> {
  final TextEditingController _amountController = TextEditingController(text: '500.00');
  bool _isProcessing = false;
  String? _error;

  Future<void> _handleOpen() async {
    if (_isProcessing) return;
    final amount = double.tryParse(_amountController.text) ?? -1.0;
    if (amount < 0) {
      setState(() => _error = 'Ingrese un monto válido.');
      return;
    }

    setState(() {
      _isProcessing = true;
      _error = null;
    });

    try {
      await widget.shiftController.openShift(
        usuarioId: widget.usuarioId,
        montoInicial: amount,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _error = e.toString().replaceAll('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      title: const Text('Apertura de Caja Requerida', style: TextStyle(fontWeight: FontWeight.bold)),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 400,
          maxHeight: (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom) * 0.85,
        ),
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Para comenzar a registrar tickets es necesario abrir un turno e ingresar el fondo de cambio en efectivo.'),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ),
            TextField(
              controller: _amountController,
              autofocus: !ResponsiveLayout.isCompactHeight(context),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d+\.?\d{0,2}'))],
              decoration: const InputDecoration(
                labelText: 'Monto Inicial en Efectivo (\$)',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.payments_outlined),
              ),
              onSubmitted: (_) => _handleOpen(),
            ),
          ],
        ),
        ),
      ),
      actions: [
        if (widget.canCancel)
          TextButton(
            onPressed: _isProcessing ? null : () => Navigator.of(context).pop(false),
            child: const Text('Omitir'),
          ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F4E79), foregroundColor: Colors.white),
          onPressed: _isProcessing ? null : _handleOpen,
          child: _isProcessing
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : const Text('Iniciar Turno'),
        ),
      ],
    );
  }
}
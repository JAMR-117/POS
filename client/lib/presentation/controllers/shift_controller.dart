import 'package:flutter/foundation.dart';
import '../../data/repositories/sales_repository.dart';
import '../../data/repositories/shift_repository.dart';

class ShiftController extends ChangeNotifier {
  final ShiftRepository _shiftRepository;

  ShiftController({ShiftRepository? shiftRepository})
      : _shiftRepository = shiftRepository ?? ShiftRepository();

  ShiftRecord? _currentShift;
  ShiftSummary? _currentSummary;
  bool _isLoading = false;
  bool _isOpeningShift = false;
  bool _isClosingShift = false;
  bool _isCheckingAutoClose = false;
  String? _errorMessage;

  ShiftRecord? get currentShift => _currentShift;
  ShiftSummary? get currentSummary => _currentSummary;
  bool get hasActiveShift => _currentShift != null && _currentShift!.estado == 'abierto';
  String get activeShiftId => _currentShift?.id ?? '';
  bool get isLoading => _isLoading;
  bool get isOpeningShift => _isOpeningShift;
  bool get isClosingShift => _isClosingShift;
  bool get isCheckingAutoClose => _isCheckingAutoClose;
  String? get errorMessage => _errorMessage;

  /// Verifica si existe un turno abierto de un día operativo anterior y,
  /// si el cierre automático está habilitado, ejecuta Corte Z en teórico offline.
  Future<AutoCloseShiftResult?> checkAndRunAutoCloseIfNeeded({
    DateTime? nowOverride,
    bool? enabledOverride,
    int? cutoffHourOverride,
  }) async {
    if (_isCheckingAutoClose || _isClosingShift) return null;
    _isCheckingAutoClose = true;
    try {
      final result = await _shiftRepository.checkAndRunAutoCloseIfNeeded(
        nowOverride: nowOverride,
        enabledOverride: enabledOverride,
        cutoffHourOverride: cutoffHourOverride,
      );
      if (result != null) {
        _currentShift = null;
        _currentSummary = null;
        _errorMessage = null;
        notifyListeners();
      }
      return result;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isCheckingAutoClose = false;
    }
  }

  /// Obtiene el historial reciente de cortes cerrados (incluye flag cierreAutomatico).
  Future<List<ShiftRecord>> getRecentClosedShifts({int limit = 20}) {
    return _shiftRepository.getRecentClosedShifts(limit: limit);
  }

  /// Verifica el turno activo al iniciar el sistema
  Future<void> checkActiveShift() async {
    _setLoading(true);
    try {
      _currentShift = await _shiftRepository.getActiveShift();
      if (_currentShift != null) {
        _currentSummary = await _shiftRepository.getShiftSummary(_currentShift!.id);
      } else {
        // Fallback robusto: Administrador o sin turno individual abierto consulta consolidado del dia
        _currentSummary = await _shiftRepository.getDailyConsolidatedSummary();
        _errorMessage = null;
      }
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _setLoading(false);
    }
  }

  /// Abre un nuevo turno de caja con fondo inicial
  Future<void> openShift({required String usuarioId, required double montoInicial}) async {
    if (_isOpeningShift) return;
    _isOpeningShift = true;
    _setLoading(true);
    try {
      _currentShift = await _shiftRepository.openShift(
        usuarioId: usuarioId,
        montoInicial: montoInicial,
      );
      _currentSummary = await _shiftRepository.getShiftSummary(_currentShift!.id);
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isOpeningShift = false;
      _setLoading(false);
    }
  }

  /// Refresca las métricas agregadas del turno activo (Corte X)
  Future<ShiftSummary?> loadShiftSummary() async {
    _setLoading(true);
    try {
      if (!hasActiveShift) {
        _currentShift = await _shiftRepository.getActiveShift();
      }
      if (hasActiveShift) {
        _currentSummary = await _shiftRepository.generateCorteX(activeShiftId);
        _errorMessage = null;
      } else {
        // Fallback robusto: Administrador o sin turno individual abierto consulta consolidado del dia
        _currentSummary = await _shiftRepository.getDailyConsolidatedSummary();
        _errorMessage = null;
      }
      notifyListeners();
      return _currentSummary;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return null;
    } finally {
      _setLoading(false);
    }
  }

  /// Ejecuta el cierre contable Z del turno con candado anti-duplicado
  Future<void> closeShiftCorteZ(double efectivoDeclarado) async {
    if (_isClosingShift || _isCheckingAutoClose) return;
    if (!hasActiveShift) {
      throw Exception('No hay ningún turno abierto para cerrar.');
    }

    _isClosingShift = true;
    _setLoading(true);
    try {
      final targetShiftId = activeShiftId;
      await _shiftRepository.closeShiftCorteZ(
        shiftId: targetShiftId,
        efectivoContado: efectivoDeclarado,
      );
      _currentShift = null;
      _currentSummary = null;
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isClosingShift = false;
      _setLoading(false);
    }
  }

  /// Registra un movimiento y actualiza las métricas del Corte X en memoria
/// Registra un movimiento y actualiza las métricas en memoria
  Future<void> registerCashMovement(String tipo, double monto, String concepto) async {
    if (!hasActiveShift) {
      throw Exception('No hay un turno activo para realizar movimientos.');
    }
    
    _setLoading(true);
    try {
      await _shiftRepository.registerCashMovement(
        shiftId: activeShiftId,
        tipo: tipo,
        monto: monto,
        concepto: concepto,
      );
      
      await loadShiftSummary(); // Refresca el Corte X
      SalesRepository.notifyHistoryChanged();
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  void _setLoading(bool v) {
    _isLoading = v;
    notifyListeners();
  }
}
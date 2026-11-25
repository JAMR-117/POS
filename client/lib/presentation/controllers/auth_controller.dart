import 'package:flutter/foundation.dart';
import '../../data/repositories/user_repository.dart';

class AuthController extends ChangeNotifier {
  final UserRepository _userRepository;

  AuthController({UserRepository? userRepository})
      : _userRepository = userRepository ?? UserRepository();

  UserModel? _currentUser;
  bool _isLoading = false;
  String? _errorMessage;

  UserRepository get userRepository => _userRepository;
  UserModel? get currentUser => _currentUser;
  bool get isAuthenticated => _currentUser != null;
  bool get isAdmin => _currentUser?.isAdmin ?? false;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Verificación granular de permisos
  bool hasPermission(String permissionKey) {
    if (_currentUser == null) return false;
    return _currentUser!.hasPermission(permissionKey);
  }

  /// Permisos de alto nivel de seguridad según estándar POS
  bool get canManageUsers => isAdmin;
  bool get canAccessSettings => isAdmin || hasPermission('otros_config');
  bool get canViewGlobalProfits => isAdmin || hasPermission('otros_ganancia');
  bool get canExecuteZCut => isAdmin || hasPermission('otros_corte');
  bool get canApplyDiscounts => isAdmin || hasPermission('ventas_precios');
  bool get canGiveCredit => isAdmin || hasPermission('ventas_credito');
  bool get canManageInventory => isAdmin || hasPermission('inv_agregar') || hasPermission('inv_ajustar');

  /// Validador guardia que lanza excepción si no es Administrador
  void checkAdminAccess() {
    if (!isAdmin) {
      throw const SecurityException(
        'Acceso restringido: Esta operación requiere permisos de Administrador.',
      );
    }
  }

  /// Validador guardia que lanza excepción si falta un permiso
  void checkPermission(String permissionKey) {
    if (!hasPermission(permissionKey)) {
      throw SecurityException(
        'Acceso denegado: No cuenta con el permiso "$permissionKey".',
      );
    }
  }

  /// Inicia sesión verificando usuario + contraseña, o sólo contraseña (compatibilidad retroactiva)
  Future<bool> login(String pin, {String? usernameOrId}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final cleanPin = pin.trim();
      if (cleanPin.length < 4 || cleanPin.length > 16) {
        _currentUser = null;
        _errorMessage = 'La contraseña debe tener entre 4 y 16 caracteres.';
        return false;
      }

      UserModel? user;
      if (usernameOrId != null && usernameOrId.trim().isNotEmpty) {
        // Validación estricta de identidad: verificar que la contraseña corresponda exactamente al usuario indicado
        user = await _userRepository.authenticateUser(
          usernameOrId: usernameOrId.trim(),
          password: cleanPin,
        );
      } else {
        // Solo si NO se especificó un usuario (acceso directo legacy sin usuario)
        user = await _userRepository.authenticateWithPin(cleanPin);
      }

      if (user != null) {
        _currentUser = user;
        _errorMessage = null;
        return true;
      } else {
        _currentUser = null;
        _errorMessage = 'Credenciales incorrectas o usuario inactivo.';
        return false;
      }
    } catch (e) {
      _currentUser = null;
      _errorMessage = 'Error de validación: $e';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Inicio de sesión explícito con Usuario + Contraseña
  Future<bool> loginWithCredentials({
    required String usernameOrId,
    required String password,
  }) async {
    return login(password, usernameOrId: usernameOrId);
  }

  /// Actualiza en caliente los datos y permisos del usuario en sesión activa
  void refreshCurrentUser(UserModel updatedUser) {
    if (_currentUser?.id == updatedUser.id) {
      _currentUser = updatedUser;
      notifyListeners();
    }
  }

  /// Permite al usuario activo cambiar su propia contraseña validando la anterior
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    if (_currentUser == null) {
      throw const SecurityException('No hay ninguna sesión de usuario activa.');
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _userRepository.changePassword(
        userId: _currentUser!.id,
        oldPassword: oldPassword,
        newPassword: newPassword,
        requester: _currentUser,
      );
      _currentUser = _currentUser!.copyWith(pinAcceso: newPassword.trim());
      _errorMessage = null;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void logout() {
    _currentUser = null;
    _isLoading = false;
    _errorMessage = null;
    notifyListeners();
  }

  @visibleForTesting
  void setCurrentUserForTesting(UserModel? user) {
    _currentUser = user;
    _isLoading = false;
    _errorMessage = null;
    notifyListeners();
  }
}

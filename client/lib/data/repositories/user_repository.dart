import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../local/database_helper.dart';

class SecurityException implements Exception {
  final String message;
  const SecurityException(this.message);

  @override
  String toString() => message;
}

class UserModel {
  final String id;
  final String nombre;
  final String pinAcceso;
  final String rol;
  final bool activo;
  final Map<String, dynamic> permisos;

  const UserModel({
    required this.id,
    required this.nombre,
    required this.pinAcceso,
    required this.rol,
    required this.activo,
    this.permisos = const {},
  });

  /// El Administrador de la tienda posee rol 'admin' o id 'admin-001'
  bool get isAdmin => rol.toLowerCase() == 'admin' || id == 'admin-001';

  /// Catálogo estándar de permisos para nuevos cajeros según estándar POS (Cajeros.png)
  static const Map<String, bool> defaultCashierPermissions = {
    // Ventas
    'ventas_cobrar': true,
    'ventas_art_comun': true,
    'ventas_entradas': true,
    'ventas_salidas': false,
    'ventas_precios': false,
    'ventas_historial': true,
    'ventas_credito': false,
    // Productos
    'prod_crear': false,
    'prod_modificar': false,
    'prod_eliminar': false,
    'prod_reporte': false,
    'prod_departamentos': false,
    // Inventario
    'inv_agregar': false,
    'inv_existencias': true,
    'inv_ajustar': false,
    'inv_movimientos': false,
    // Clientes
    'cli_credito': false,
    'cli_gestionar': false,
    // Otros
    'otros_config': false,
    'otros_corte': true,
    'otros_ganancia': false,
  };

  /// Catálogo con todos los permisos habilitados para el Administrador
  static const Map<String, bool> adminPermissions = {
    'ventas_cobrar': true,
    'ventas_art_comun': true,
    'ventas_entradas': true,
    'ventas_salidas': true,
    'ventas_precios': true,
    'ventas_historial': true,
    'ventas_credito': true,
    'prod_crear': true,
    'prod_modificar': true,
    'prod_eliminar': true,
    'prod_reporte': true,
    'prod_departamentos': true,
    'inv_agregar': true,
    'inv_existencias': true,
    'inv_ajustar': true,
    'inv_movimientos': true,
    'cli_credito': true,
    'cli_gestionar': true,
    'otros_config': true,
    'otros_corte': true,
    'otros_ganancia': true,
  };

  /// El Administrador posee permisos globales irrevocables inalterables
  bool hasPermission(String permissionKey) {
    if (isAdmin) return true;
    final val = permisos[permissionKey];
    if (val == true || val == 1 || val == 'true') return true;
    return false;
  }

  UserModel copyWith({
    String? id,
    String? nombre,
    String? pinAcceso,
    String? rol,
    bool? activo,
    Map<String, dynamic>? permisos,
  }) {
    return UserModel(
      id: id ?? this.id,
      nombre: nombre ?? this.nombre,
      pinAcceso: pinAcceso ?? this.pinAcceso,
      rol: rol ?? this.rol,
      activo: activo ?? this.activo,
      permisos: permisos ?? this.permisos,
    );
  }

  factory UserModel.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> parsedPermisos = {};
    if (map['permisos'] != null) {
      Map<dynamic, dynamic>? rawMap;
      if (map['permisos'] is Map) {
        rawMap = map['permisos'] as Map;
      } else if (map['permisos'] is String && (map['permisos'] as String).isNotEmpty) {
        try {
          final decoded = jsonDecode(map['permisos'] as String);
          if (decoded is Map) rawMap = decoded;
        } catch (_) {}
      }
      if (rawMap != null) {
        for (final entry in rawMap.entries) {
          final k = entry.key.toString();
          final v = entry.value;
          parsedPermisos[k] = (v == true || v == 1 || v == 'true');
        }
      }
    }

    final dynamic rawActivo = map['activo'];
    final bool isActivo = rawActivo == null
        ? true
        : rawActivo is bool
            ? rawActivo
            : rawActivo is num
                ? rawActivo == 1
                : rawActivo.toString() == '1';

    final String parsedRol = (map['rol'] ?? 'cajero').toString();
    final String parsedId = (map['id'] ?? '').toString();

    // Si es admin, asegurar que incluya los permisos globales de admin
    if (parsedRol.toLowerCase() == 'admin' || parsedId == 'admin-001') {
      parsedPermisos = {...UserModel.adminPermissions, ...parsedPermisos};
    }

    return UserModel(
      id: parsedId,
      nombre: (map['nombre'] ?? '').toString(),
      pinAcceso: (map['pin_acceso'] ?? '').toString(),
      rol: parsedRol,
      activo: isActivo,
      permisos: parsedPermisos,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'nombre': nombre,
      'pin_acceso': pinAcceso,
      'rol': rol,
      'activo': activo ? 1 : 0,
      'permisos': jsonEncode(isAdmin ? UserModel.adminPermissions : permisos),
    };
  }
}

class UserRepository {
  final DatabaseHelper _dbHelper;

  UserRepository({DatabaseHelper? dbHelper})
      : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  /// Valida el inicio de sesión mediante combinación obligatoria de Usuario (ID o Nombre) + Contraseña
  Future<UserModel?> authenticateUser({
    required String usernameOrId,
    required String password,
  }) async {
    final cleanUser = usernameOrId.trim();
    final cleanPass = password.trim();
    if (cleanUser.isEmpty || cleanPass.isEmpty) return null;

    final db = await _dbHelper.database;
    final results = await db.query(
      'usuarios',
      where: '(id = ? OR LOWER(nombre) = LOWER(?)) AND pin_acceso = ? AND COALESCE(activo, 1) = 1',
      whereArgs: [cleanUser, cleanUser, cleanPass],
      limit: 1,
    );

    if (results.isNotEmpty) {
      return UserModel.fromMap(results.first);
    }
    return null;
  }

  /// Valida el inicio de sesión mediante un PIN numérico exacto (compatibilidad retroactiva)
  Future<UserModel?> authenticateWithPin(String pin) async {
    final db = await _dbHelper.database;
    final results = await db.query(
      'usuarios',
      where: 'pin_acceso = ? AND COALESCE(activo, 1) = 1',
      whereArgs: [pin.trim()],
      limit: 1,
    );

    if (results.isNotEmpty) {
      return UserModel.fromMap(results.first);
    }
    return null;
  }

  /// Retorna todos los usuarios/cajeros registrados y activos
  Future<List<UserModel>> getActiveUsers() async {
    try {
      final db = await _dbHelper.database;
      final results = await db.query(
        'usuarios',
        where: 'COALESCE(activo, 1) = 1',
        orderBy: "CASE WHEN rol = 'admin' THEN 0 ELSE 1 END, nombre ASC",
      );
      return results.map((r) => UserModel.fromMap(r)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Retorna todos los usuarios (activos y dados de baja) con opción de búsqueda y control RBAC
  Future<List<UserModel>> getAllUsers({String query = '', UserModel? requester}) async {
    try {
      final db = await _dbHelper.database;
      final cleanQuery = query.trim();

      // Barrera de privacidad estricta: un usuario que no sea Admin solo puede verse a sí mismo
      if (requester != null && !requester.isAdmin) {
        final self = await getUserById(requester.id);
        return self != null ? [self] : [];
      }

      final List<Map<String, dynamic>> results;

      if (cleanQuery.isEmpty) {
        results = await db.query(
          'usuarios',
          orderBy: "CASE WHEN rol = 'admin' THEN 0 ELSE 1 END, activo DESC, nombre ASC",
        );
      } else {
        results = await db.query(
          'usuarios',
          where: 'nombre LIKE ? OR id LIKE ? OR pin_acceso LIKE ?',
          whereArgs: ['%$cleanQuery%', '%$cleanQuery%', '%$cleanQuery%'],
          orderBy: "CASE WHEN rol = 'admin' THEN 0 ELSE 1 END, activo DESC, nombre ASC",
        );
      }
      return results.map((r) => UserModel.fromMap(r)).toList();
    } catch (_) {
      return [];
    }
  }

  /// Obtiene un usuario específico por su ID
  Future<UserModel?> getUserById(String id) async {
    try {
      final db = await _dbHelper.database;
      final results = await db.query(
        'usuarios',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (results.isNotEmpty) {
        return UserModel.fromMap(results.first);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Guarda o actualiza un usuario/cajero con validación estricta de seguridad RBAC
  Future<void> saveUser(UserModel user, {UserModel? requester}) async {
    // 1. Barrera RBAC en capa de datos: Solo un Administrador puede crear o modificar usuarios
    if (requester != null && !requester.isAdmin) {
      throw const SecurityException(
        'Acceso denegado: solo un usuario Administrador puede crear, modificar o gestionar cajeros.',
      );
    }

    // 2. Blindaje de la inviolabilidad del Administrador
    UserModel userToSave = user;
    if (user.id == 'admin-001' || user.rol.toLowerCase() == 'admin') {
      // El Administrador jamás puede ser degradado a cajero, desactivado, ni despojado de sus permisos
      userToSave = user.copyWith(
        rol: 'admin',
        activo: true,
        permisos: UserModel.adminPermissions,
      );
    }

    // 3. Validación de longitud de PIN / Contraseña (mínimo 4, máximo 16 caracteres)
    final cleanPin = userToSave.pinAcceso.trim();
    if (cleanPin.length < 4 || cleanPin.length > 16) {
      throw ArgumentError('La clave / contraseña debe tener entre 4 y 16 caracteres.');
    }

    final db = await _dbHelper.database;
    final userMap = userToSave.toMap();

    final updated = await db.update(
      'usuarios',
      userMap,
      where: 'id = ?',
      whereArgs: [userToSave.id],
    );

    if (updated == 0) {
      await db.insert(
        'usuarios',
        userMap,
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
    }
  }

  /// Permite a un usuario cambiar su propia contraseña verificando obligatoriamente la anterior.
  /// También permite al Administrador cambiar contraseñas verificando identidad.
  Future<void> changePassword({
    required String userId,
    required String oldPassword,
    required String newPassword,
    UserModel? requester,
  }) async {
    final cleanOld = oldPassword.trim();
    final cleanNew = newPassword.trim();

    if (cleanNew.length < 4 || cleanNew.length > 16) {
      throw ArgumentError('La nueva contraseña debe tener entre 4 y 16 caracteres.');
    }

    final targetUser = await getUserById(userId);
    if (targetUser == null) {
      throw ArgumentError('El usuario especificado no existe.');
    }

    // Validación de permisos de cambio: el solicitante debe ser el propio usuario o el Administrador
    final isSelf = requester != null && requester.id == userId;
    final isAdminRequester = requester != null && requester.isAdmin;

    if (!isSelf && !isAdminRequester) {
      throw const SecurityException(
        'Acceso denegado: no cuenta con autorización para cambiar la contraseña de otro usuario.',
      );
    }

    // Validación obligatoria de la contraseña anterior:
    // Exigida obligatoriamente cuando un usuario cambia su propia contraseña o cuando el solicitante es cajero
    if (targetUser.pinAcceso != cleanOld) {
      throw const SecurityException('La contraseña anterior es incorrecta.');
    }

    if (cleanOld == cleanNew) {
      throw ArgumentError('La nueva contraseña no puede ser igual a la anterior.');
    }

    final db = await _dbHelper.database;

    await db.update(
      'usuarios',
      {'pin_acceso': cleanNew},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  /// Da de baja lógica a un cajero con validación estricta de seguridad RBAC
  Future<void> deleteUser(String userId, {UserModel? requester}) async {
    // 1. Barrera RBAC en capa de datos: Solo un Administrador puede dar de baja usuarios
    if (requester != null && !requester.isAdmin) {
      throw const SecurityException(
        'Acceso denegado: solo un usuario Administrador puede dar de baja cajeros.',
      );
    }

    // 2. Inviolabilidad del Administrador Principal
    if (userId == 'admin-001') {
      throw const SecurityException(
        'El usuario Administrador posee permisos globales irrevocables y no puede ser eliminado ni dado de baja.',
      );
    }

    final targetUser = await getUserById(userId);
    if (targetUser != null && targetUser.isAdmin) {
      throw const SecurityException(
        'Un usuario con rol Administrador no puede ser eliminado ni dado de baja.',
      );
    }

    final db = await _dbHelper.database;
    await db.update(
      'usuarios',
      {'activo': 0},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }
}

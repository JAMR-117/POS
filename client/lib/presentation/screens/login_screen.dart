import 'package:flutter/material.dart';
import '../../data/repositories/user_repository.dart';
import '../controllers/auth_controller.dart';
import '../widgets/server_connection_dialog.dart';

class LoginScreen extends StatefulWidget {
  final AuthController authController;
  final UserRepository? userRepository;
  final VoidCallback? onLoginSuccess;

  const LoginScreen({
    super.key,
    required this.authController,
    this.userRepository,
    this.onLoginSuccess,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  UserRepository get _userRepo => widget.userRepository ?? widget.authController.userRepository;

  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  TextEditingController? _autocompleteController;

  final FocusNode _usernameFocusNode = FocusNode();
  final FocusNode _passwordFocusNode = FocusNode();

  bool _isPasswordVisible = false;
  bool _isLoadingUsers = true;
  bool _isSubmitting = false;
  List<UserModel> _availableUsers = [];

  static const int _minPinLength = 4;
  static const int _maxPinLength = 16;

  @override
  void initState() {
    super.initState();
    _loadUsers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _usernameFocusNode.canRequestFocus) {
        _usernameFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _usernameFocusNode.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await _userRepo.getActiveUsers();
      if (mounted) {
        setState(() {
          _availableUsers = users;
          _isLoadingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingUsers = false);
    }
  }

  String get _currentUsername {
    final autoText = _autocompleteController?.text.trim() ?? '';
    if (autoText.isNotEmpty) return autoText;
    return _usernameController.text.trim();
  }

  Future<void> _handleLogin() async {
    if (_isSubmitting || widget.authController.isLoading) return;

    final username = _currentUsername;
    final password = _passwordController.text.trim();

    if (username.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Por favor, ingrese o seleccione su nombre de usuario.'),
            backgroundColor: Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _usernameFocusNode.requestFocus();
      }
      return;
    }

    if (password.length < _minPinLength || password.length > _maxPinLength) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('La contraseña debe tener entre 4 y 16 caracteres.'),
            backgroundColor: Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _passwordFocusNode.requestFocus();
      }
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      // Validación estricta de identidad: usuario + contraseña exactos
      final success = await widget.authController.login(
        password,
        usernameOrId: username,
      );

      if (!mounted) return;

      if (success) {
        _passwordController.clear();
        if (widget.onLoginSuccess != null) {
          widget.onLoginSuccess!();
        } else if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(true);
        }
      } else {
        _passwordController.clear();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                widget.authController.errorMessage ??
                    'Credenciales incorrectas o usuario no autorizado.',
              ),
              backgroundColor: const Color(0xFFD32F2F),
              behavior: SnackBarBehavior.floating,
            ),
          );
          _passwordFocusNode.requestFocus();
        }
      }
    } catch (e) {
      if (mounted) {
        _passwordController.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al iniciar sesión: $e'),
            backgroundColor: const Color(0xFFD32F2F),
            behavior: SnackBarBehavior.floating,
          ),
        );
        _passwordFocusNode.requestFocus();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF1F4E79),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              child: Container(
                width: 440,
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black38,
                      blurRadius: 24,
                      offset: Offset(0, 8),
                    )
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Encabezado
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F4E79).withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.lock_person, size: 40, color: Color(0xFF1F4E79)),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'CARprog POS',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1F4E79),
                      ),
                    ),
                    const Text(
                      'Sistema de Cerrajería y Punto de Venta',
                      style: TextStyle(color: Colors.black54, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 16),

                    // Campo 1: Nombre de Usuario con Autocompletado
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Nombre de Usuario',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blueGrey.shade800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Autocomplete<String>(
                      optionsBuilder: (TextEditingValue textEditingValue) {
                        if (_availableUsers.isEmpty) return const Iterable<String>.empty();
                        final q = textEditingValue.text.trim().toLowerCase();
                        if (q.isEmpty) {
                          return _availableUsers.map((u) => u.nombre);
                        }
                        return _availableUsers
                            .where((u) =>
                                u.nombre.toLowerCase().contains(q) ||
                                u.id.toLowerCase().contains(q))
                            .map((u) => u.nombre);
                      },
                      onSelected: (String selection) {
                        _usernameController.text = selection;
                        _autocompleteController?.text = selection;
                        _passwordFocusNode.requestFocus();
                      },
                      fieldViewBuilder: (
                        BuildContext context,
                        TextEditingController fieldController,
                        FocusNode fieldFocusNode,
                        VoidCallback onFieldSubmitted,
                      ) {
                        _autocompleteController = fieldController;
                        return TextField(
                          key: const Key('input_username'),
                          controller: fieldController,
                          focusNode: fieldFocusNode,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            hintText: _isLoadingUsers
                                ? 'Cargando usuarios...'
                                : 'Escriba o seleccione su usuario...',
                            prefixIcon: const Icon(Icons.person, color: Color(0xFF1F4E79)),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                          onSubmitted: (_) {
                            _usernameController.text = fieldController.text;
                            _passwordFocusNode.requestFocus();
                          },
                        );
                      },
                      optionsViewBuilder: (
                        BuildContext context,
                        AutocompleteOnSelected<String> onSelected,
                        Iterable<String> options,
                      ) {
                        return Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            elevation: 4.0,
                            borderRadius: BorderRadius.circular(8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 200, maxWidth: 376),
                              child: ListView.builder(
                                padding: EdgeInsets.zero,
                                shrinkWrap: true,
                                itemCount: options.length,
                                itemBuilder: (BuildContext context, int index) {
                                  final String option = options.elementAt(index);
                                  final user = _availableUsers.firstWhere(
                                    (u) => u.nombre == option || u.id == option,
                                    orElse: () => UserModel(
                                      id: '',
                                      nombre: option,
                                      pinAcceso: '',
                                      rol: 'cajero',
                                      activo: true,
                                    ),
                                  );
                                  return ListTile(
                                    dense: true,
                                    leading: Icon(
                                      user.isAdmin ? Icons.admin_panel_settings : Icons.person,
                                      size: 18,
                                      color: user.isAdmin ? const Color(0xFF0D47A1) : const Color(0xFF2E7D32),
                                    ),
                                    title: Text(option, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                    subtitle: Text(user.isAdmin ? 'Administrador' : 'Cajero', style: const TextStyle(fontSize: 11)),
                                    onTap: () {
                                      onSelected(option);
                                      _usernameController.text = option;
                                      _passwordFocusNode.requestFocus();
                                    },
                                  );
                                },
                              ),
                            ),
                          ),
                        );
                      },
                    ),

                    const SizedBox(height: 16),

                    // Campo 2: Contraseña
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Contraseña (4 a 16 caracteres)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blueGrey.shade800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const Key('input_password'),
                      controller: _passwordController,
                      focusNode: _passwordFocusNode,
                      obscureText: !_isPasswordVisible,
                      textInputAction: TextInputAction.done,
                      maxLength: _maxPinLength,
                      decoration: InputDecoration(
                        hintText: 'Ingrese su clave de acceso...',
                        prefixIcon: const Icon(Icons.lock_outline, color: Color(0xFF1F4E79)),
                        suffixIcon: IconButton(
                          key: const Key('btn_toggle_password_visibility'),
                          icon: Icon(
                            _isPasswordVisible ? Icons.visibility_off : Icons.visibility,
                            color: Colors.grey.shade700,
                            size: 20,
                          ),
                          tooltip: _isPasswordVisible ? 'Ocultar contraseña' : 'Ver contraseña',
                          onPressed: () {
                            setState(() {
                              _isPasswordVisible = !_isPasswordVisible;
                            });
                          },
                        ),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        counterText: '',
                      ),
                      onSubmitted: (_) => _handleLogin(),
                    ),

                    const SizedBox(height: 20),

                    // Botón de Inicio de Sesión
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton.icon(
                        key: const Key('btn_submit_login'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1F4E79),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: _isSubmitting || widget.authController.isLoading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.login, size: 20),
                        label: Text(
                          _isSubmitting || widget.authController.isLoading
                              ? 'Verificando...'
                              : 'Iniciar Sesión [Enter]',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                        onPressed: _isSubmitting || widget.authController.isLoading ? null : _handleLogin,
                      ),
                    ),

                    // Alias invisible para compatibilidad
                    Opacity(
                      opacity: 0,
                      child: SizedBox(
                        height: 1,
                        width: 1,
                        child: InkWell(
                          key: const Key('numpad_btn_enter'),
                          onTap: _isSubmitting || widget.authController.isLoading ? null : _handleLogin,
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Pista discreta
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF9C4),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFFFF59D)),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.info_outline, size: 14, color: Color(0xFFF57F17)),
                          SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Pista: Admin [1234]  |  Caja 1 [5678]',
                              style: TextStyle(fontSize: 11, color: Color(0xFFF57F17), fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Botón discreto de Configuración de Servidor
                    Center(
                      child: TextButton.icon(
                        key: const Key('btn_server_config'),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF1F4E79),
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.settings_ethernet, size: 16),
                        label: const Text(
                          'Configurar URL del Servidor Backend',
                          style: TextStyle(fontSize: 12, decoration: TextDecoration.underline),
                        ),
                        onPressed: () => ServerConnectionDialog.show(context),
                      ),
                    ),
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

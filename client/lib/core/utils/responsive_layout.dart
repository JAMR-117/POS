import 'package:flutter/material.dart';

/// Tipos de dispositivos según el ancho de pantalla
enum DeviceScreenType {
  mobile,  // < 600px
  tablet,  // 600px - 1023px
  desktop, // >= 1024px
}

/// Sistema unificado de breakpoints y layout adaptativo
class ResponsiveLayout extends StatelessWidget {
  final Widget mobile;
  final Widget? tablet;
  final Widget? desktop;

  const ResponsiveLayout({
    super.key,
    required this.mobile,
    this.tablet,
    this.desktop,
  });

  /// Breakpoints estándar según especificación
  static const double mobileBreakpoint = 600.0;
  static const double compactWidthBreakpoint = 600.0;
  static const double compactHeightBreakpoint = 500.0;
  static const double desktopBreakpoint = 1024.0;
  static const double minTouchTargetSize = 48.0;

  static final RegExp _shortcutHintRegex = RegExp(
    r'\s*\[(F\d+|ESC|ENTER|CTRL\+[A-Z0-9]+)\]\s*',
    caseSensitive: false,
  );

  /// Retorna true si la pantalla es móvil (< 600px)
  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < mobileBreakpoint;

  /// Retorna true si el ancho es compacto (< 600px)
  static bool isCompactWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width < compactWidthBreakpoint;

  /// Retorna true si el alto es compacto (< 500px, ej. teléfono en horizontal)
  static bool isCompactHeight(BuildContext context) =>
      MediaQuery.sizeOf(context).height < compactHeightBreakpoint;

  /// Retorna true en pantallas chicas (móvil vertical o teléfono horizontal)
  static bool isCompactScreen(BuildContext context) =>
      isCompactWidth(context) || isCompactHeight(context);

  /// Retorna true si la pantalla es tablet (600px - 1023px)
  static bool isTablet(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width >= mobileBreakpoint && width < desktopBreakpoint;
  }

  /// Retorna true si la pantalla es escritorio (>= 1024px)
  static bool isDesktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= desktopBreakpoint;

  /// Retorna etiqueta adaptada para botones/chips: en escritorio conserva el texto
  /// completo con atajos ([F1], [ENTER], [ESC], etc.); en pantallas compactas
  /// usa [compact] o elimina automáticamente las leyendas de atajos de teclado.
  static String buttonLabel(
    BuildContext context, {
    required String desktop,
    String? compact,
  }) {
    if (!isCompactScreen(context)) return desktop;
    if (compact != null) return compact;
    return desktop
        .replaceAll(_shortcutHintRegex, ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  /// Retorna el tipo de pantalla actual
  static DeviceScreenType deviceType(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < mobileBreakpoint) return DeviceScreenType.mobile;
    if (width < desktopBreakpoint) return DeviceScreenType.tablet;
    return DeviceScreenType.desktop;
  }

  /// Ancho de pantalla actual
  static double screenWidth(BuildContext context) => MediaQuery.sizeOf(context).width;

  /// Alto de pantalla actual
  static double screenHeight(BuildContext context) => MediaQuery.sizeOf(context).height;

  /// Helper para obtener un valor dependiente del tamaño de pantalla
  static T value<T>({
    required BuildContext context,
    required T mobile,
    T? tablet,
    T? desktop,
  }) {
    if (isDesktop(context)) return desktop ?? tablet ?? mobile;
    if (isTablet(context)) return tablet ?? mobile;
    return mobile;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= desktopBreakpoint) {
          return desktop ?? tablet ?? mobile;
        }
        if (constraints.maxWidth >= mobileBreakpoint) {
          return tablet ?? mobile;
        }
        return mobile;
      },
    );
  }
}

/// Extensiones ergonómicas para BuildContext
extension ResponsiveExtension on BuildContext {
  bool get isMobile => ResponsiveLayout.isMobile(this);
  bool get isCompactWidth => ResponsiveLayout.isCompactWidth(this);
  bool get isCompactHeight => ResponsiveLayout.isCompactHeight(this);
  bool get isCompactScreen => ResponsiveLayout.isCompactScreen(this);
  bool get isTablet => ResponsiveLayout.isTablet(this);
  bool get isDesktop => ResponsiveLayout.isDesktop(this);
  DeviceScreenType get deviceType => ResponsiveLayout.deviceType(this);
  double get screenWidth => ResponsiveLayout.screenWidth(this);
  double get screenHeight => ResponsiveLayout.screenHeight(this);

  String buttonLabel({required String desktop, String? compact}) =>
      ResponsiveLayout.buttonLabel(this, desktop: desktop, compact: compact);

  T responsiveValue<T>({
    required T mobile,
    T? tablet,
    T? desktop,
  }) =>
      ResponsiveLayout.value<T>(
        context: this,
        mobile: mobile,
        tablet: tablet,
        desktop: desktop,
      );
}

/// Envoltorio para garantizar tamaño táctil mínimo de 48x48 px
class TouchTargetWrapper extends StatelessWidget {
  final Widget child;
  final double minWidth;
  final double minHeight;

  const TouchTargetWrapper({
    super.key,
    required this.child,
    this.minWidth = ResponsiveLayout.minTouchTargetSize,
    this.minHeight = ResponsiveLayout.minTouchTargetSize,
  });

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: minWidth,
        minHeight: minHeight,
      ),
      child: Center(
        child: child,
      ),
    );
  }
}

/// Envoltorio para contenido de modales/diálogos que previene RenderFlex overflow
/// al desplegar el teclado en celulares y tablets.
class ResponsiveDialogBody extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? maxWidth;
  final double? maxHeight;

  const ResponsiveDialogBody({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16.0),
    this.maxWidth = 650.0,
    this.maxHeight,
  });

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final screenH = MediaQuery.sizeOf(context).height;
    final effectiveMaxH = maxHeight ?? (screenH * 0.85);

    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: bottomInset),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth ?? 650.0,
            maxHeight: effectiveMaxH,
          ),
          child: SingleChildScrollView(
            padding: padding,
            child: child,
          ),
        ),
      ),
    );
  }
}

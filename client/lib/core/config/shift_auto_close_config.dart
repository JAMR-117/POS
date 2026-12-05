import 'package:shared_preferences/shared_preferences.dart';

class ShiftAutoCloseSettings {
  final bool enabled;
  final int cutoffHour; // 0..23 (por defecto 0 => 00:00)

  const ShiftAutoCloseSettings({
    this.enabled = true,
    this.cutoffHour = 0,
  });

  String get formattedCutoffHour => '${cutoffHour.toString().padLeft(2, '0')}:00';
}

/// Servicio persistente (SharedPreferences) para configurar el cierre automático
/// de turno por cambio de día operativo (100% Offline-First).
class ShiftAutoCloseConfigService {
  static const String keyEnabled = 'auto_close_shift_enabled';
  static const String keyCutoffHour = 'auto_close_shift_cutoff_hour';

  static const List<int> availableCutoffHours = [0, 1, 2, 3, 4, 5];

  static Future<ShiftAutoCloseSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(keyEnabled) ?? true;
    final rawHour = prefs.getInt(keyCutoffHour) ?? 0;
    final safeHour = rawHour.clamp(0, 23);
    return ShiftAutoCloseSettings(enabled: enabled, cutoffHour: safeHour);
  }

  static Future<void> save({
    required bool enabled,
    required int cutoffHour,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyEnabled, enabled);
    await prefs.setInt(keyCutoffHour, cutoffHour.clamp(0, 23));
  }

  /// Calcula el día operativo local para una fecha/hora local dada y una hora de corte.
  /// Ejemplo: con cutoffHour = 2 (02:00), el 05/12 a las 01:30 aún pertenece al día operativo 04/12.
  static DateTime operationalDayFor(DateTime localTime, int cutoffHour) {
    final adjusted = localTime.subtract(Duration(hours: cutoffHour.clamp(0, 23)));
    return DateTime(adjusted.year, adjusted.month, adjusted.day);
  }

  static String formatHourLabel(int hour) {
    final hh = hour.clamp(0, 23).toString().padLeft(2, '0');
    if (hour == 0) return '$hh:00 (Medianoche)';
    return '$hh:00';
  }
}

import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import '../data/local/database_helper.dart';

/// Restablece la base de datos local en plataformas nativas/tests.
Future<void> resetLocalWebDatabaseAndReload() async {
  try {
    await DatabaseHelper.instance.close();
  } catch (_) {}
  try {
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, 'pos_local.db');
    await deleteDatabase(fullPath);
  } catch (_) {}
}

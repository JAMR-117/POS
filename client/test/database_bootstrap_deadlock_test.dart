import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:client/data/local/database_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('DatabaseHelper.instance.database opens fast without re-entrant onOpen deadlock', () async {
    final tempDir = await Directory.systemTemp.createTemp('pos_bootstrap_deadlock_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);
    await DatabaseHelper.instance.close();

    try {
      // Simular múltiples llamadas concurrentes en arranque frío (< 8s estricto)
      final results = await Future.wait([
        DatabaseHelper.instance.database,
        DatabaseHelper.instance.database,
      ]).timeout(const Duration(seconds: 8));

      expect(results[0], isNotNull);
      expect(identical(results[0], results[1]), isTrue);

      // Verificar también que la carga diferida de catálogo termina sin deadlock
      await DatabaseHelper.instance.ensureCatalogBootstrapped().timeout(const Duration(seconds: 20));
      final v5Flag = await DatabaseHelper.instance.getMetadata('catalog_v5_cleaned');
      expect(v5Flag, 'true');
    } finally {
      await DatabaseHelper.instance.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}

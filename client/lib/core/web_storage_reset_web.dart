import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:sqflite/sqflite.dart';
import '../data/local/database_helper.dart';

@JS('window')
external JSObject get _window;

@JS('navigator')
external JSObject get _navigator;

/// Restablece IndexedDB/SQLite local en navegador Web (útil si Brave bloqueó IndexedDB)
/// y recarga la página limpiamente.
Future<void> resetLocalWebDatabaseAndReload() async {
  try {
    await DatabaseHelper.instance.close().timeout(const Duration(seconds: 2));
  } catch (_) {}

  try {
    await databaseFactory
        .deleteDatabase('pos_local.db')
        .timeout(const Duration(seconds: 2));
  } catch (_) {}

  // Limpiar bases IndexedDB conocidas de sqflite_common_ffi_web
  try {
    final idb = _window.getProperty<JSObject?>('indexedDB'.toJS);
    if (idb != null) {
      for (final dbName in const [
        'pos_local.db',
        'sqflite_databases',
        'sqflite_common_ffi_web',
      ]) {
        try {
          idb.callMethod<JSAny?>('deleteDatabase'.toJS, dbName.toJS);
        } catch (_) {}
      }
    }
  } catch (_) {}

  // Desregistrar Service Workers obsoletos que pudieran retener versiones viejas
  try {
    final sw = _navigator.getProperty<JSObject?>('serviceWorker'.toJS);
    if (sw != null) {
      final regsPromise = sw.callMethod<JSPromise<JSArray<JSObject>>?>('getRegistrations'.toJS);
      if (regsPromise != null) {
        final regs = await regsPromise.toDart.timeout(const Duration(seconds: 2));
        for (final reg in regs.toDart) {
          try {
            reg.callMethod<JSAny?>('unregister'.toJS);
          } catch (_) {}
        }
      }
    }
  } catch (_) {}

  // Pequeña pausa para permitir que IndexedDB procese las eliminaciones antes de recargar
  await Future<void>.delayed(const Duration(milliseconds: 300));

  try {
    final loc = _window.getProperty<JSObject?>('location'.toJS);
    loc?.callMethod<JSAny?>('reload'.toJS);
  } catch (_) {}
}

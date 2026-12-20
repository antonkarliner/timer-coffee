import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';
import 'package:flutter/foundation.dart';

/// Obtains a database connection for running drift on the web.
Future<DatabaseConnection> connect(String databaseName) async {
  final db = await WasmDatabase.open(
    databaseName: databaseName,
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
  );

  if (db.missingFeatures.isNotEmpty) {
    debugPrint(
      'Using ${db.chosenImplementation} due to unsupported '
      'browser features: ${db.missingFeatures}',
    );
  }

  return DatabaseConnection(db.resolvedExecutor);
}

Future<void> validateDatabaseSchema(GeneratedDatabase database) async {
  // Schema validation logic here
  // Note: Schema validation is not supported on the web at this time
}

Future<List<String>> libraryDatabaseNames(String active) async {
  final result = await WasmDatabase.probe(
    sqlite3Uri: Uri.parse('sqlite3.wasm'),
    driftWorkerUri: Uri.parse('drift_worker.js'),
    databaseName: 'db.sqlite',
  );
  final names = result.existingDatabases.map((entry) => entry.$2).toSet();
  try {
    final databases = await web.window.indexedDB.databases().toDart;
    for (final entry in databases.toDart) {
      names.add(entry.name);
    }
  } catch (_) {
    // Older browsers can probe only a known IndexedDB name.
    final previous = await WasmDatabase.probe(
      sqlite3Uri: Uri.parse('sqlite3.wasm'),
      driftWorkerUri: Uri.parse('drift_worker.js'),
      databaseName: active,
    );
    names.addAll(previous.existingDatabases.map((entry) => entry.$2));
  }
  return names.toList();
}

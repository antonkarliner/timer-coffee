// lib/database/connection/native.dart
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

Future<DatabaseConnection> connect(String databaseName) async {
  final dbFolder = await getApplicationDocumentsDirectory();
  final file = File(p.join(dbFolder.path, databaseName));
  if (Platform.isAndroid) {
    await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
  }
  return DatabaseConnection(
    NativeDatabase.createInBackground(
      file,
      setup: (db) => db.execute('PRAGMA busy_timeout = 5000'),
    ),
  );
}

Future<List<String>> libraryDatabaseNames(String active) async {
  final folder = await getApplicationDocumentsDirectory();
  final files = await folder
      .list(followLinks: false)
      .where((e) => e is File && p.extension(e.path) == '.sqlite')
      .toList();
  final modified = {
    for (final file in files) file: (await file.stat()).modified,
  };
  files.sort((a, b) => modified[b]!.compareTo(modified[a]!));
  return files.map((e) => p.basename(e.path)).toList();
}

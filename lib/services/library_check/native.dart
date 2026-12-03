import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'result.dart';

Future<List<LibraryResult>> inspectLibraries(
  String current,
  String query,
) async {
  final folder = await getApplicationDocumentsDirectory();
  if (Platform.isAndroid) {
    await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
  }
  return Isolate.run(() => inspectDirectory(folder, current, query));
}

List<LibraryResult> inspectDirectory(
  Directory folder,
  String current,
  String query,
) {
  final files = folder
      .listSync(followLinks: false)
      .whereType<File>()
      .map((file) => p.basename(file.path))
      .where(
        (name) =>
            name == 'db.sqlite' ||
            RegExp(r'^account-[A-Za-z0-9_=-]+\.sqlite$').hasMatch(name),
      )
      .toSet();
  final names = [
    current,
    if (current != 'db.sqlite') 'db.sqlite',
    ...(files.difference({current, 'db.sqlite'}).toList()..sort()),
  ];
  return [
    for (final name in names)
      LibraryResult(
        name == current
            ? LibraryKind.current
            : name == 'db.sqlite'
            ? LibraryKind.legacy
            : LibraryKind.other,
        exists: files.contains(name),
        counts: files.contains(name)
            ? _counts(p.join(folder.path, name), query.trim())
            : null,
      ),
  ];
}

LibraryCounts? _counts(String path, String query) {
  Database? connection;
  try {
    final db = connection = sqlite3.open(path, mode: OpenMode.readOnly);
    db.execute('BEGIN');
    Set<String> columns(String table) => db
        .select('PRAGMA table_info($table)')
        .map((row) => row['name'] as String)
        .toSet();
    final recipes = columns('recipes');
    final beans = columns('coffee_beans');
    if (!recipes.containsAll({'id', 'brewing_method_id'})) return null;
    final active = recipes.contains('is_deleted') ? 'r.is_deleted = 0' : '1';
    final liveBeans = beans.contains('is_deleted')
        ? 'WHERE is_deleted = 0'
        : '';
    int count(String sql, [List<Object?> args = const []]) =>
        db.select(sql, args).single.values.first as int;
    final stats = columns('user_stats');
    final liveStats = stats.contains('is_deleted')
        ? 'WHERE is_deleted = 0'
        : '';
    final canSearch =
        query.isNotEmpty &&
        columns('recipe_localizations').containsAll({'name', 'recipe_id'});
    return (
      schema: count('PRAGMA user_version'),
      catalog: count(
        "SELECT count(*) FROM recipes r WHERE $active AND r.id NOT GLOB 'usr-*'",
      ),
      brews: stats.isEmpty
          ? null
          : count('SELECT count(*) FROM user_stats $liveStats'),
      personal: count(
        "SELECT count(*) FROM recipes r WHERE $active AND r.id GLOB 'usr-*'",
      ),
      v60: count(
        "SELECT count(*) FROM recipes r WHERE $active AND r.id NOT GLOB 'usr-*' AND r.brewing_method_id = 'v60'",
      ),
      bags: beans.isEmpty
          ? null
          : count('SELECT count(*) FROM coffee_beans $liveBeans'),
      matches: !canSearch
          ? null
          : count(
              'SELECT count(DISTINCT r.id) FROM recipes r JOIN recipe_localizations l ON l.recipe_id = r.id '
              'WHERE $active AND instr(lower(l.name), lower(?)) > 0',
              [query],
            ),
    );
  } on SqliteException {
    return null;
  } finally {
    connection?.dispose();
  }
}

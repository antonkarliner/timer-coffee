import 'dart:io';
import 'package:coffee_timer/services/library_check/native.dart';
import 'package:coffee_timer/services/library_check/result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'reads WAL and legacy rows, distinguishes absent and unreadable files',
    () {
      final folder = Directory.systemTemp.createTempSync('support-report');
      addTearDown(() => folder.deleteSync(recursive: true));
      final db = sqlite3.open('${folder.path}/account-YQ==.sqlite');
      addTearDown(db.dispose);
      db.execute("""
      PRAGMA journal_mode=WAL;
      PRAGMA user_version=41;
      CREATE TABLE recipes(id TEXT, brewing_method_id TEXT, is_deleted INTEGER);
      INSERT INTO recipes VALUES ('usr-one','v60',0),('usr-old','v60',1),('101','v60',0);
      CREATE TABLE recipe_localizations(recipe_id TEXT, name TEXT);
      INSERT INTO recipe_localizations VALUES ('usr-one','Noma one'),('usr-old','Noma two'),('usr-one','Noma en');
      CREATE TABLE coffee_beans(is_deleted INTEGER);
      INSERT INTO coffee_beans VALUES (0),(1);
      CREATE TABLE user_stats(is_deleted INTEGER);
      INSERT INTO user_stats VALUES (0),(1);
    """);
      File('${folder.path}/account-Qg==.sqlite').writeAsStringSync('broken');
      final before = db.select('PRAGMA data_version').single.values.first;
      var results = inspectDirectory(folder, 'account-YQ==.sqlite', 'nOmA');
      expect(results.first.counts, (
        schema: 41,
        personal: 1,
        catalog: 1,
        v60: 1,
        bags: 1,
        brews: 1,
        matches: 1,
      ));
      expect(results[1].kind, LibraryKind.legacy);
      expect(results[1].exists, isFalse);
      expect(results, hasLength(2));
      expect(db.select('PRAGMA data_version').single.values.first, before);
      expect(File('${folder.path}/db.sqlite').existsSync(), isFalse);
      final broken = File('${folder.path}/db.sqlite')
        ..writeAsStringSync('broken');
      expect(
        inspectDirectory(folder, 'account-YQ==.sqlite', '').last.counts,
        isNull,
      );
      broken.deleteSync();
      final legacy = sqlite3.open('${folder.path}/db.sqlite');
      legacy.execute(
        "CREATE TABLE recipes(id TEXT, brewing_method_id TEXT); INSERT INTO recipes VALUES ('101','v60'); CREATE TABLE coffee_beans(id INTEGER); INSERT INTO coffee_beans VALUES (1)",
      );
      legacy.dispose();
      results = inspectDirectory(folder, 'account-YQ==.sqlite', '');
      expect(results[1].counts, (
        schema: 0,
        personal: 0,
        catalog: 1,
        v60: 1,
        bags: 1,
        brews: null,
        matches: null,
      ));
    },
  );
}

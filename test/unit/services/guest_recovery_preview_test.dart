import 'dart:io';

import 'package:coffee_timer/services/library_check/preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  const guestName = 'account-Z3Vlc3Q=.sqlite';
  late Directory folder;
  late Database legacy;
  late Database guest;
  String compareGuestLibraries(Directory dir, String current, String query) =>
      runGuestRecovery(dir, current, query).text;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('guest-preview');
    legacy = sqlite3.open('${folder.path}/db.sqlite');
    guest = sqlite3.open('${folder.path}/$guestName');
    for (final db in [legacy, guest]) {
      db.execute("""
        PRAGMA journal_mode=WAL;
        PRAGMA user_version=41;
        CREATE TABLE brewing_methods(brewing_method_id TEXT PRIMARY KEY);
        INSERT INTO brewing_methods VALUES ('v60');
        CREATE TABLE supported_locales(locale TEXT PRIMARY KEY);
        INSERT INTO supported_locales VALUES ('en');
        CREATE TABLE recipes(id TEXT PRIMARY KEY, is_deleted INTEGER, brewing_method_id TEXT DEFAULT 'v60');
        CREATE TABLE steps(id TEXT, recipe_id TEXT, description TEXT, locale TEXT DEFAULT 'en');
        CREATE TABLE recipe_localizations(id TEXT, recipe_id TEXT, name TEXT, locale TEXT DEFAULT 'en');
        CREATE TABLE user_recipe_preferences(recipe_id TEXT, is_favorite INTEGER);
        CREATE TABLE coffee_beans(beans_uuid TEXT, is_deleted INTEGER);
        CREATE TABLE user_stats(stat_uuid TEXT, recipe_id TEXT,
          coffee_beans_uuid TEXT, coffee_beans_id INTEGER, is_deleted INTEGER, brewing_method_id TEXT DEFAULT 'v60');
        INSERT INTO recipes(id,is_deleted) VALUES ('usr-shared', 0), ('usr-edited', 0), ('101', 0);
        INSERT INTO steps(id,recipe_id,description) VALUES ('step', 'usr-edited', 'Pour');
        INSERT INTO user_recipe_preferences VALUES ('101',1);
      """);
    }
  });
  tearDown(() {
    legacy.dispose();
    guest.dispose();
    folder.deleteSync(recursive: true);
  });
  test('compares by stable IDs and preserves all three files', () {
    legacy.execute("""
      INSERT INTO recipes(id,is_deleted) VALUES ('usr-legacy',0),('usr-removed',0),('usr-old',1);
      INSERT INTO recipe_localizations(id,recipe_id,name) VALUES ('en','usr-legacy','COARSE V60');
      INSERT INTO coffee_beans VALUES ('bag',0);
      INSERT INTO user_stats(stat_uuid,recipe_id,coffee_beans_uuid,coffee_beans_id,is_deleted) VALUES ('brew','usr-legacy','bag',NULL,0),
        ('dangling','101','lost',NULL,0), ('numeric','101',NULL,4,0);
    """);
    guest.execute("""
      INSERT INTO recipes(id,is_deleted) VALUES ('usr-guest',0),('usr-removed',1);
      UPDATE steps SET description='Wait';
      UPDATE user_recipe_preferences SET is_favorite=0;
    """);
    final third = File('${folder.path}/account-b3RoZXI=.sqlite')
      ..writeAsStringSync('synthetic third partition');
    final before = [
      for (final db in [legacy, guest])
        db.select('PRAGMA data_version').single.values.first,
    ];
    String run() => compareGuestLibraries(folder, guestName, ' coarse v60 ');
    final report = run();
    expect(
      report,
      contains(
        'Custom recipes: legacy only 1, guest only 1, identical 1, different 1, deletion conflict 1.',
      ),
    );
    expect(report, contains('Bags: legacy only 1'));
    expect(report, contains('Brews: legacy only 3'));
    expect(report, contains('links to review: 2'));
    expect(
      report,
      contains(
        'Matching active recipe titles: legacy 1, guest 0; legacy matches with no guest record: 1',
      ),
    );
    expect(
      report,
      contains(
        'favorites): legacy only 0, guest only 0, identical 0, different 1',
      ),
    );
    expect(run(), report);
    expect([
      for (final db in [legacy, guest])
        db.select('PRAGMA data_version').single.values.first,
    ], before);
    final token = runGuestRecovery(folder, guestName, ' coarse v60 ').token!;
    final result = runGuestRecovery(
      folder,
      guestName,
      ' coarse v60 ',
      restoreToken: token,
    );
    expect(result.applied, isTrue, reason: result.text);
    expect(runGuestRecovery(folder, guestName, ' coarse v60 ').token, isNull);
    expect(
      guest
          .select(
            "SELECT name FROM recipe_localizations WHERE recipe_id='usr-legacy'",
          )
          .single['name'],
      'COARSE V60',
    );
    expect(
      guest
          .select("SELECT description FROM steps WHERE id='step'")
          .single['description'],
      'Wait',
    );
    expect(
      guest
          .select("SELECT is_deleted FROM recipes WHERE id='usr-removed'")
          .single['is_deleted'],
      1,
    );
    expect(
      guest
          .select('SELECT is_favorite FROM user_recipe_preferences')
          .single['is_favorite'],
      0,
    );
    expect(
      guest.select('SELECT stat_uuid FROM user_stats').single['stat_uuid'],
      'brew',
    );
    final backup = sqlite3.open(
      Directory('${folder.path}/recovery-backups').listSync().single.path,
      mode: OpenMode.readOnly,
    );
    try {
      expect(
        backup.select("SELECT * FROM recipes WHERE id='usr-legacy'"),
        isEmpty,
      );
    } finally {
      backup.dispose();
    }
    expect(
      legacy.select('PRAGMA data_version').single.values.first,
      before.first,
    );
    expect(third.readAsStringSync(), 'synthetic third partition');
  });
  test('rejects stale previews and rolls back a partially attempted copy', () {
    legacy.execute("INSERT INTO coffee_beans VALUES ('one',0),('two',0)");
    final stale = runGuestRecovery(folder, guestName, '').token!;
    guest.execute("INSERT INTO coffee_beans VALUES ('two',1)");
    expect(
      runGuestRecovery(folder, guestName, '', restoreToken: stale).applied,
      isFalse,
    );
    expect(guest.select('SELECT * FROM coffee_beans'), hasLength(1));
    legacy.execute("INSERT INTO recipes(id,is_deleted) VALUES ('usr-new',0)");
    guest.execute(
      "CREATE TRIGGER reject_bag BEFORE INSERT ON coffee_beans BEGIN SELECT RAISE(ABORT,'fixture'); END",
    );
    final token = runGuestRecovery(folder, guestName, '').token!;
    expect(
      runGuestRecovery(folder, guestName, '', restoreToken: token).applied,
      isFalse,
    );
    expect(guest.select("SELECT * FROM recipes WHERE id='usr-new'"), isEmpty);
    expect(guest.select('SELECT * FROM coffee_beans'), hasLength(1));
  });
  test(
    'restores a built-in and its favorite, holds a recipe with a colliding step',
    () {
      legacy.execute("""
      INSERT INTO brewing_methods VALUES ('wave');
      INSERT INTO supported_locales VALUES ('de');
      INSERT INTO recipes VALUES ('102',0,'wave'),('usr-collision',0,'v60');
      INSERT INTO recipe_localizations VALUES ('new-title','102','Fixture','de');
      INSERT INTO steps VALUES ('new-step','102','Bloom','de'),('clash','usr-collision','Wait','en');
      INSERT INTO user_recipe_preferences VALUES ('102',1);
      INSERT INTO user_stats(stat_uuid,recipe_id,is_deleted) VALUES ('needs-clash','usr-collision',0);
    """);
      guest.execute(
        "INSERT INTO steps VALUES ('clash','101','Keep guest instruction','en')",
      );
      final preview = runGuestRecovery(folder, guestName, '');
      expect(preview.text, contains('built-in recipes: 1'));
      final result = runGuestRecovery(
        folder,
        guestName,
        '',
        restoreToken: preview.token!,
      );
      expect(result.applied, isTrue);
      expect(
        guest.select("SELECT locale FROM supported_locales WHERE locale='de'"),
        hasLength(1),
      );
      expect(
        guest.select(
          "SELECT brewing_method_id FROM brewing_methods WHERE brewing_method_id='wave'",
        ),
        hasLength(1),
      );
      expect(
        guest
            .select(
              "SELECT name FROM recipe_localizations WHERE recipe_id='102'",
            )
            .single['name'],
        'Fixture',
      );
      expect(
        guest
            .select(
              "SELECT is_favorite FROM user_recipe_preferences WHERE recipe_id='102'",
            )
            .single['is_favorite'],
        1,
      );
      expect(
        guest
            .select("SELECT description FROM steps WHERE id='clash'")
            .single['description'],
        'Keep guest instruction',
      );
      expect(
        guest.select("SELECT * FROM recipes WHERE id='usr-collision'"),
        isEmpty,
      );
      expect(guest.select("SELECT * FROM user_stats"), isEmpty);
      expect(runGuestRecovery(folder, guestName, '').token, isNull);
    },
  );
  test('refuses missing, unsupported and non-partition targets', () {
    expect(
      compareGuestLibraries(folder, 'db.sqlite', ''),
      contains('no distinct guest'),
    );
    expect(
      compareGuestLibraries(folder, 'account-eA==.sqlite', ''),
      contains('Guest database missing'),
    );
    expect(File('${folder.path}/account-eA==.sqlite').existsSync(), isFalse);
    legacy.execute('PRAGMA user_version=40');
    expect(
      compareGuestLibraries(folder, guestName, ''),
      contains('unsupported Legacy schema'),
    );
  });
}

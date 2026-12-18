import 'dart:io';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/database/schema_versions.dart';
import 'package:coffee_timer/services/library_check/preview.dart';
import 'package:drift/drift.dart' show DatabaseSchemaEntity;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

// Create the actual historical tables, constraints and indexes on disk.
class _HistoricalDatabase extends AppDatabase {
  _HistoricalDatabase(super.executor, this.schemaVersion);

  @override
  final int schemaVersion;

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => switch (schemaVersion) {
    41 => Schema41(database: this).entities,
    42 => Schema42(database: this).entities,
    _ => throw ArgumentError.value(schemaVersion),
  };
}

Future<Database> _openLibrary(String path, int version) async {
  final executor = NativeDatabase(File(path));
  final db = version == 43
      ? AppDatabase(executor)
      : _HistoricalDatabase(executor, version);
  try {
    await db.customSelect('PRAGMA user_version').getSingle();
  } finally {
    await db.close();
  }
  final raw = sqlite3.open(path);
  addTearDown(raw.dispose);
  raw.execute('PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON');
  // The writer must initialize WAL before a read-only connection can open
  // an empty fixture on macOS.
  expect(raw.select('PRAGMA user_version').single.values.first, version);
  return raw;
}

Map<String, List<List<Object?>>> _contents(Database db) => {
  for (final row in db.select(
    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
  ))
    row['name'] as String: db
        .select('SELECT * FROM ${row['name']} ORDER BY rowid')
        .rows,
};

const _recipes = '''INSERT INTO recipes
  (id, is_deleted, brewing_method_id, coffee_amount, water_amount, water_temp, brew_time) VALUES''';
const _bags = '''INSERT INTO coffee_beans
  (beans_uuid, is_deleted, roaster, name, origin, version_vector) VALUES''';
const _brews = '''INSERT INTO user_stats
  (stat_uuid, recipe_id, coffee_beans_uuid, coffee_beans_id, coffee_amount, water_amount,
   sweetness_slider_position, strength_slider_position, brewing_method_id, version_vector) VALUES''';
const _steps = '''INSERT INTO steps
  (id, recipe_id, description, locale, step_order, time) VALUES''';

void main() {
  const guestName = 'account-Z3Vlc3Q=.sqlite';
  late Directory folder;
  late Database legacy;
  late Database guest;
  String compareGuestLibraries(Directory dir, String current, String query) =>
      runGuestRecovery(dir, current, query).text;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('guest-preview');
    addTearDown(() => folder.deleteSync(recursive: true));
  });

  Future<void> openLibraries([int from = 41, int to = 43]) async {
    legacy = await _openLibrary('${folder.path}/db.sqlite', from);
    guest = await _openLibrary('${folder.path}/$guestName', to);
    for (final db in [legacy, guest]) {
      db.execute("""
        INSERT INTO brewing_methods VALUES ('v60','V60');
        INSERT INTO supported_locales VALUES ('en','English');
        $_recipes ('usr-shared',0,'v60',15,250,93,180),
                  ('usr-edited',0,'v60',15,250,93,180), ('101',0,'v60',15,250,93,180);
        $_steps ('step','usr-edited','Pour','en',1,'00:30');
        INSERT INTO user_recipe_preferences(recipe_id,is_favorite) VALUES ('101',1);
      """);
    }
  }

  test(
    'a preview cannot be applied to a different empty guest library',
    () async {
      const otherName = 'account-b3RoZXI=.sqlite';
      legacy = await _openLibrary('${folder.path}/db.sqlite', 43);
      guest = await _openLibrary('${folder.path}/$guestName', 43);
      final other = await _openLibrary('${folder.path}/$otherName', 43);
      legacy.execute("$_bags ('bag',0,'Roaster','Coffee','Origin','{}')");
      final first = runGuestRecovery(folder, guestName, '');
      final second = runGuestRecovery(folder, otherName, '');
      expect(first.token, isNotNull);
      expect(second.text, first.text);
      expect(second.token, isNotNull);
      expect(second.token, isNot(first.token));
      final result = runGuestRecovery(
        folder,
        otherName,
        '',
        restoreToken: first.token,
      );
      expect(result.applied, isFalse);
      for (final db in [guest, other]) {
        expect(db.select('SELECT * FROM coffee_beans'), isEmpty);
      }
      expect(
        Directory('${folder.path}/recovery-backups').existsSync(),
        isFalse,
      );
    },
  );

  Future<void> verifyRecovery(int from, int to) async {
    await openLibraries(from, to);
    for (final (db, version, label) in [
      (legacy, from, 'old'),
      (guest, to, 'current'),
    ]) {
      if (version >= 42) {
        db.execute(
          "INSERT INTO recap_prints(edition_key,snapshot,pinned) VALUES (?, '{}', 1)",
          [label],
        );
      }
      if (version == 43) {
        db.execute(
          "UPDATE recap_prints SET cloud_revision=7, pin_edit='pending'",
        );
      }
    }
    legacy.execute("""
      $_recipes ('usr-legacy',0,'v60',18,300,91,210), ('usr-removed',0,'v60',15,250,93,180),
                ('usr-old',1,'v60',15,250,93,180);
      INSERT INTO recipe_localizations VALUES ('en','usr-legacy','en','COARSE V60','coarse','Test');
      $_bags ('bag',0,'Roaster','Coffee','Origin','{"device":1}');
      $_brews ('brew','usr-legacy','bag',NULL,18,300,1,2,'v60','{"device":2}'),
              ('dangling','101','lost',NULL,15,250,1,2,'v60','{}'),
              ('numeric','101',NULL,4,15,250,1,2,'v60','{}'),
              ('conflict','usr-removed',NULL,NULL,15,250,1,2,'v60','{}');
    """);
    guest.execute("""
      $_recipes ('usr-guest',0,'v60',15,250,93,180), ('usr-removed',1,'v60',15,250,93,180);
      UPDATE steps SET description='Wait';
      UPDATE user_recipe_preferences SET is_favorite=0;
    """);
    final third = File('${folder.path}/account-b3RoZXI=.sqlite')
      ..writeAsStringSync('synthetic third partition');
    final original = _contents(guest);
    final backups = Directory('${folder.path}/recovery-backups');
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
    expect(report, contains('Brews: legacy only 4'));
    expect(report, contains('links to review: 3'));
    const additions = 'custom recipes: 1, bags: 1, brews: 1';
    expect(report, contains('Ready to add: $additions.'));
    expect(
      report,
      contains('Held for review among legacy-only records: brews: 3.'),
    );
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
    expect(backups.existsSync(), isFalse);
    final result = runGuestRecovery(
      folder,
      guestName,
      ' coarse v60 ',
      restoreToken: token,
    );
    expect(result.applied, isTrue, reason: result.text);
    expect(result.text, contains('Restored to the guest library: $additions.'));
    expect(runGuestRecovery(folder, guestName, ' coarse v60 ').token, isNull);
    expect(
      runGuestRecovery(
        folder,
        guestName,
        ' coarse v60 ',
        restoreToken: token,
      ).applied,
      isFalse,
    );
    expect(guest.select('PRAGMA foreign_key_check'), isEmpty);
    expect(guest.select('PRAGMA user_version').single.values.first, to);
    // The entire guest must match its original contents plus exactly the
    // approved rows. This also covers tombstones, edits and recap state.
    expect(_contents(guest), {
      ...original,
      for (final (table, key, id) in [
        ('recipes', 'id', 'usr-legacy'),
        ('recipe_localizations', 'id', 'en'),
        ('coffee_beans', 'beans_uuid', 'bag'),
        ('user_stats', 'stat_uuid', 'brew'),
      ])
        table: [
          ...original[table]!,
          legacy
              .select('SELECT * FROM $table WHERE $key=?', [id])
              .single
              .values,
        ],
    });
    final backup = sqlite3.open(
      backups.listSync().single.path,
      mode: OpenMode.readOnly,
    );
    try {
      expect(backup.select('PRAGMA user_version').single.values.first, to);
      expect(_contents(backup), original);
    } finally {
      backup.dispose();
    }
    expect(
      legacy.select('PRAGMA data_version').single.values.first,
      before.first,
    );
    expect(third.readAsStringSync(), 'synthetic third partition');
  }

  for (final from in [41, 42, 43]) {
    for (final to in [41, 42, 43]) {
      test(
        'previews, backs up and merges once from v$from to v$to',
        () => verifyRecovery(from, to),
      );
    }
  }

  test('copies only recovery fields to a fresh current guest', () async {
    legacy = await _openLibrary('${folder.path}/db.sqlite', 43);
    guest = await _openLibrary('${folder.path}/$guestName', 43);
    legacy.execute("""
      $_bags ('unique-bag',0,'R','A','O','{}');
      ALTER TABLE coffee_beans ADD COLUMN unrelated TEXT DEFAULT 'local';
    """);
    final preview = runGuestRecovery(folder, guestName, '');
    expect(preview.text, contains('Ready to add: bags: 1.'));
    final result = runGuestRecovery(
      folder,
      guestName,
      '',
      restoreToken: preview.token!,
    );
    expect(result.applied, isTrue, reason: result.text);
    expect(
      guest.select('SELECT * FROM coffee_beans').single['beans_uuid'],
      'unique-bag',
    );
    expect(runGuestRecovery(folder, guestName, '').token, isNull);
  });

  for (final side in ['Legacy', 'Guest']) {
    test(
      'rejects unknown versions and missing columns on $side before writing',
      () async {
        await openLibraries();
        legacy.execute("$_bags ('one',0,'R','A','O','{}')");
        final token = runGuestRecovery(folder, guestName, '').token!;
        final db = side == 'Legacy' ? legacy : guest;
        final original = _contents(guest);
        void expectBlocked() {
          expect(runGuestRecovery(folder, guestName, '').token, isNull);
          expect(
            runGuestRecovery(
              folder,
              guestName,
              '',
              restoreToken: token,
            ).applied,
            isFalse,
          );
          expect(
            Directory('${folder.path}/recovery-backups').existsSync(),
            isFalse,
          );
          expect(_contents(guest), original);
        }

        for (final version in [0, 40, 44]) {
          db.execute('PRAGMA user_version=$version');
          expect(
            compareGuestLibraries(folder, guestName, ''),
            contains('unsupported $side schema'),
          );
          expectBlocked();
        }
        db.execute('PRAGMA user_version=${side == 'Legacy' ? 41 : 43}');
        // Even an empty table must provide the columns used for safe linking.
        db.execute(
          'ALTER TABLE user_stats RENAME COLUMN coffee_beans_uuid TO missing',
        );
        expectBlocked();
      },
    );
  }

  test(
    'rejects stale previews and rolls back a partially attempted copy',
    () async {
      await openLibraries();
      legacy.execute(
        "$_bags ('one',0,'R','A','O','{}'), ('two',0,'R','B','O','{}')",
      );
      final stale = runGuestRecovery(folder, guestName, '').token!;
      guest.execute("$_bags ('two',1,'R','B','O','{}')");
      expect(
        runGuestRecovery(folder, guestName, '', restoreToken: stale).applied,
        isFalse,
      );
      expect(guest.select('SELECT * FROM coffee_beans'), hasLength(1));
      legacy.execute("$_recipes ('usr-new',0,'v60',15,250,93,180)");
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
      expect(Directory('${folder.path}/recovery-backups').listSync(), isEmpty);
    },
  );
  test(
    'restores a built-in and its favorite, holds a recipe with a colliding step',
    () async {
      await openLibraries();
      legacy.execute("""
      INSERT INTO brewing_methods VALUES ('wave','Wave');
      INSERT INTO supported_locales VALUES ('de','Deutsch');
      $_recipes ('102',0,'wave',15,250,93,180), ('usr-collision',0,'v60',15,250,93,180);
      INSERT INTO recipe_localizations VALUES ('new-title','102','de','Fixture','fine','Test');
      $_steps ('new-step','102','Bloom','de',1,'00:30'), ('clash','usr-collision','Wait','en',1,'00:30');
      INSERT INTO user_recipe_preferences(recipe_id,is_favorite) VALUES ('102',1);
      $_brews ('needs-clash','usr-collision',NULL,NULL,15,250,1,2,'v60','{}');
    """);
      guest.execute(
        "$_steps ('clash','101','Keep guest instruction','en',1,'00:30')",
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
  test('refuses missing and non-partition targets', () async {
    await openLibraries();
    expect(
      compareGuestLibraries(folder, 'db.sqlite', ''),
      contains('no distinct guest'),
    );
    expect(
      compareGuestLibraries(folder, 'account-eA==.sqlite', ''),
      contains('Guest database missing'),
    );
    expect(File('${folder.path}/account-eA==.sqlite').existsSync(), isFalse);
  });
}

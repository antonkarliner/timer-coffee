import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/database/extensions.dart';
import 'package:coffee_timer/services/discovery_catalog.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late DiscoveryCatalog catalog;

  List<Map<String, dynamic>> seed(String name) =>
      (jsonDecode(File('assets/data/seed/$name.json').readAsStringSync())
              as List)
          .cast<Map<String, dynamic>>();

  setUp(() async {
    db = openTestDatabase();
    catalog = DiscoveryCatalog(db, (_) async {});
    await db.batch((b) {
      for (final m in seed('brewing_methods')) {
        b.insert(
          db.brewingMethods,
          BrewingMethodsCompanionExtension.fromJson(m),
        );
      }
      for (final r in seed('recipes')) {
        b.insert(db.recipes, RecipesCompanionExtension.fromJson(r));
        for (final l in r['recipe_localization']) {
          b.insert(
            db.recipeLocalizations,
            RecipeLocalizationsCompanionExtension.fromJson(l),
          );
        }
      }
    });
  });
  tearDown(() async {
    catalog.dispose();
    await db.close();
  });

  test(
    'every localized catalog uses stable IDs and exposes only public fields',
    () async {
      final ids = seed('recipes').map((r) => r['id']).toSet();
      for (final l in seed('supported_locales')) {
        final rows = await catalog.watch(l['locale'], {}).first;
        expect(rows.map((r) => r['id']).toSet(), ids, reason: l['locale']);
        expect(rows, hasLength(ids.length));
        final cup = rows.singleWhere((r) => r['id'] == '105');
        expect(cup.keys.toSet(), {
          'id',
          'name',
          'methodId',
          'methodName',
          'coffee',
          'water',
          'temperature',
          'seconds',
          'aliases',
        });
        expect(cup['coffee'], 15);
        expect(cup['water'], 250);
        expect(cup['temperature'], 95);
        expect(cup['seconds'], 180);
        if (l['locale'] == 'fr') {
          expect(cup['name'], contains('une tasse'));
          expect(
            cup['aliases'],
            contains('James Hoffmann V60 - One cup recipe'),
          );
        }
      }
    },
  );

  test(
    'public user recipes, copies, malformed IDs and hidden methods stay out',
    () async {
      final source = seed('recipes').first;
      for (final extra in [
        {'id': 'usr-owner-abc', 'is_public': true},
        {'id': '90901', 'vendor_id': 'usr-owner'},
        {'id': '90902', 'is_imported': true},
        {'id': '90903', 'import_id': 'private'},
        {'id': '90904', 'original_author_id': 'private'},
        {'id': '90905', 'coffee_amount': 0},
      ]) {
        await db
            .into(db.recipes)
            .insert(RecipesCompanionExtension.fromJson({...source, ...extra}));
        await db
            .into(db.recipeLocalizations)
            .insert(
              RecipeLocalizationsCompanion.insert(
                id: '${extra['id']}-en',
                recipeId: extra['id'] as String,
                locale: 'en',
                name: 'Private item',
                grindSize: 'Fine',
                shortDescription: 'Notes',
              ),
            );
      }
      final rows = await catalog.watch('en', {'v60'}).first;
      expect(jsonEncode(rows), isNot(contains('Private item')));
      expect(rows.map((r) => r['methodId']), isNot(contains('v60')));
      expect(rows, isNotEmpty);
    },
  );

  test(
    'soft delete, undo and rename update the native snapshot without a sync timestamp',
    () async {
      final iterator = StreamIterator(catalog.watch('en', {}));
      addTearDown(iterator.cancel);
      Future<List<String>> titles() async {
        expect(
          await iterator.moveNext().timeout(const Duration(seconds: 5)),
          isTrue,
        );
        return iterator.current
            .where((r) => r['id'] == '105')
            .map((r) => r['name'] as String)
            .toList();
      }

      final original = await titles();
      expect(original, hasLength(1));
      await db.recipesDao.softDeleteRecipe('105');
      expect(await titles(), isEmpty);
      await db.recipesDao.restoreRecipe('105');
      expect(await titles(), original);
      await (db.update(db.recipeLocalizations)
            ..where((l) => l.id.equals('105-en')))
          .write(const RecipeLocalizationsCompanion(name: Value('Updated')));
      expect(await titles(), ['Updated']);
    },
  );

  test('a failed index is retried on resume even with identical rows', () async {
    final failed = Completer<void>();
    final retried = Completer<void>();
    final sent = <Map<String, Object>>[];
    catalog = DiscoveryCatalog(db, (snapshot) async {
      sent.add(snapshot);
      if (sent.length == 1) {
        failed.complete();
        throw StateError('unavailable');
      }
      retried.complete();
    });
    catalog.configure('en', {});
    await failed.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    catalog.configure('en', {});
    await retried.future.timeout(const Duration(seconds: 5));
    expect(sent, hasLength(2));
    expect(sent.first, sent.last);
  });

  test(
    'serializes a locale and visibility change during slow indexing',
    () async {
      final first = Completer<void>();
      final release = Completer<void>();
      final second = Completer<void>();
      final sent = <Map<String, Object>>[];
      catalog = DiscoveryCatalog(db, (snapshot) async {
        sent.add(snapshot);
        if (sent.length == 1) {
          first.complete();
          await release.future;
        } else {
          second.complete();
        }
      });
      catalog.configure('en', {});
      await first.future.timeout(const Duration(seconds: 5));
      catalog.configure('fr', {'v60'});
      release.complete();
      await second.future.timeout(const Duration(seconds: 5));
      expect(sent.map((s) => s['locale']), ['en', 'fr']);
      expect(
        (sent.last['recipes'] as List).where((r) => r['methodId'] == 'v60'),
        isEmpty,
      );
    },
  );
}

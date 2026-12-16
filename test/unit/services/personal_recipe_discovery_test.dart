import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/app_router.gr.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/services/discovery_catalog.dart';
import 'package:coffee_timer/services/discovery_destinations.dart';
import 'package:coffee_timer/services/personal_recipe_discovery.dart';
import 'package:coffee_timer/services/system_discovery.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Each test library has a separate in-memory executor.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const channel = MethodChannel('com.coffee.timer/system_discovery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late PersonalRecipeDiscovery discovery;
  late bool active;
  late int cleared;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    discovery = PersonalRecipeDiscovery(prefs, supported: true);
    active = true;
    cleared = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'clearPersonal');
      cleared++;
      return null;
    });
  });
  tearDown(() {
    discovery.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<AppDatabase> library({
    String? userId,
    String partition = 'offline:1',
  }) async {
    final db = AppDatabase(
      NativeDatabase.memory(),
      enableForeignKeyConstraints: false,
      accountScope: AccountDatabaseScope(
        userId: userId,
        partitionId: partition,
        supabaseUrl: 'https://example.invalid',
        supabaseKey: 'key',
        currentSession: () => null,
        localPartitionIsActive: () => active,
      ),
    );
    addTearDown(db.close);
    await db
        .into(db.brewingMethods)
        .insert(
          BrewingMethodsCompanion.insert(
            brewingMethodId: 'v60',
            brewingMethod: 'V60',
          ),
        );
    return db;
  }

  Future<void> seed(
    AppDatabase db,
    String id,
    String vendor,
    String name, {
    bool imported = false,
    String locale = 'en',
  }) async {
    await db
        .into(db.recipes)
        .insert(
          RecipesCompanion.insert(
            id: id,
            brewingMethodId: 'v60',
            vendorId: Value(vendor),
            coffeeAmount: 15,
            waterAmount: 250,
            waterTemp: 95,
            brewTime: 180,
            isImported: Value(imported),
            importId: Value(imported ? 'source-secret' : null),
            originalAuthorId: Value(imported ? 'author-secret' : null),
          ),
        );
    await db
        .into(db.recipeLocalizations)
        .insert(
          RecipeLocalizationsCompanion.insert(
            id: '$id-$locale',
            recipeId: id,
            locale: locale,
            name: name,
            grindSize: 'grind-secret',
            shortDescription: 'notes-secret',
          ),
        );
  }

  DiscoveryLaunch open(String id, {String source = 'android_search'}) =>
      DiscoveryLaunch.parse({
        'source': source,
        'action': 'recipe',
        'id': id,
        if (source == 'app_intent') 'coffee': 18,
      })!;

  test(
    'offline guest can find and open a personal recipe without signing in',
    () async {
      final db = await library();
      const id = 'usr-anonymous-morning';
      await seed(db, id, 'usr-anonymous', 'Morning');
      final catalog = DiscoveryCatalog(db, (_) async {}, personal: discovery);
      addTearDown(catalog.dispose);
      final recipe = (await catalog.watch('fr', {}).first).single;
      expect(recipe['name'], 'Morning');
      final token = recipe['id'] as String;
      expect(token, matches(RegExp(r'^p_[a-f0-9]{64}$')));
      expect(jsonEncode(recipe), isNot(contains('anonymous')));
      final destinations = DiscoveryDestinations(db, personal: discovery);
      for (final source in ['android_search', 'app_intent']) {
        final result = await destinations.resolve(
          open(token, source: source),
          hiddenMethods: {},
        );
        final args = (result as RecipeDetailRoute).args!;
        expect(args.recipeId, id);
        expect(args.discoverySource, source);
        expect(args.prefillWaterAmount, source == 'app_intent' ? 300 : null);
      }
      expect(
        await destinations.resolve(open(token), hiddenMethods: {'v60'}),
        isNull,
      );
      expect(await catalog.watch('fr', {'v60'}).first, isEmpty);
      await db.recipesDao.softDeleteRecipe(id);
      expect(
        await destinations.resolve(open(token), hiddenMethods: {}),
        isNull,
      );
      expect(await catalog.watch('fr', {}).first, isEmpty);
      await db.recipesDao.restoreRecipe(id);
      await db
          .update(db.recipeLocalizations)
          .write(const RecipeLocalizationsCompanion(name: Value('Revised')));
      final renamed = (await catalog.watch('de', {}).first).single;
      expect(renamed['name'], 'Revised');
      expect(renamed['id'], token);
      final other = await library(partition: 'offline:2');
      await seed(other, id, 'usr-anonymous', 'New guest');
      expect(await DiscoveryDestinations(other).widgetRecipe(token), isNull);
      expect((await destinations.widgetRecipe(token))?.args?.recipeId, id);
      expect(
        await DiscoveryDestinations(
          other,
          personal: discovery,
        ).resolve(open(token), hiddenMethods: {}),
        isNull,
      );
    },
  );

  test(
    'includes owned saved imports without publishing source IDs, owners or notes',
    () async {
      final db = await library(userId: 'alice', partition: 'user:alice');
      await seed(db, '105', 'timercoffee', 'Public');
      await seed(db, 'usr-alice-1', 'usr-alice', 'Mine');
      await seed(
        db,
        'usr-alice-2',
        'usr-alice',
        'Copie',
        imported: true,
        locale: 'fr',
      );
      await seed(db, 'usr-bob-1', 'usr-bob', 'Another');
      await seed(db, 'usr-bob-2', 'usr-alice', 'Mismatch');
      final sent = Completer<Map<String, Object>>();
      final catalog = DiscoveryCatalog(db, (snapshot) async {
        sent.complete(snapshot);
      }, personal: discovery);
      addTearDown(catalog.dispose);
      catalog.configure('en', {});
      final snapshot = await sent.future.timeout(const Duration(seconds: 5));
      expect((snapshot['recipes'] as List).single['id'], '105');
      final rows = snapshot['personalRecipes'] as List;
      expect(rows.map((r) => r['name']), ['Mine', 'Copie']);
      for (final forbidden in [
        'secret',
        'alice',
        'bob',
        'Another',
        'Mismatch',
        'usr-',
      ]) {
        expect(jsonEncode(snapshot), isNot(contains(forbidden)));
      }
      final launch = open(rows.last['id']);
      final destinations = DiscoveryDestinations(db, personal: discovery);
      final route =
          await destinations.resolve(launch, hiddenMethods: {})
              as RecipeDetailRoute;
      expect(route.args!.recipeId, 'usr-alice-2');
      active = false;
      expect(await destinations.resolve(launch, hiddenMethods: {}), isNull);
    },
  );

  test(
    'opt-out during a slow write purges, preserves public results and survives restart',
    () async {
      final db = await library();
      await seed(db, '105', 'timercoffee', 'Public');
      await seed(db, 'usr-anonymous-1', 'usr-anonymous', 'Guest');
      final hold = Completer<void>();
      final sent = StreamController<Map<String, Object>>();
      final events = StreamIterator(sent.stream);
      addTearDown(sent.close);
      addTearDown(events.cancel);
      final catalog = DiscoveryCatalog(db, (snapshot) async {
        sent.add(snapshot);
        await hold.future;
      }, personal: discovery);
      addTearDown(catalog.dispose);
      Future<List> next() async {
        expect(
          await events.moveNext().timeout(const Duration(seconds: 5)),
          isTrue,
        );
        expect((events.current['recipes'] as List).single['name'], 'Public');
        return events.current['personalRecipes'] as List;
      }

      catalog.configure('en', {});
      final token = (await next()).single['id'];
      final destinations = DiscoveryDestinations(db, personal: discovery);
      expect(await discovery.setEnabled(false), isTrue);
      expect(cleared, 1);
      expect(
        await destinations.resolve(open(token), hiddenMethods: {}),
        isNull,
      );
      hold.complete();
      expect(await next(), isEmpty);
      final restarted = PersonalRecipeDiscovery(prefs, supported: true);
      addTearDown(restarted.dispose);
      expect(restarted.enabled, isFalse);
      final other = await library(userId: 'new', partition: 'user:new');
      expect(restarted.ownerFor(other), isNull);
      expect(await discovery.setEnabled(true), isTrue);
      expect((await next()).single['id'], token);
      expect(
        await destinations.resolve(open(token), hiddenMethods: {}),
        isA<RecipeDetailRoute>(),
      );
    },
  );

  test(
    'an index failure cannot republish disabled items on a later edit',
    () async {
      final db = await library();
      await seed(db, 'usr-anonymous-1', 'usr-anonymous', 'Guest');
      final failed = Completer<void>();
      final empty = Completer<void>();
      final sent = <List>[];
      final catalog = DiscoveryCatalog(db, (snapshot) async {
        sent.add(snapshot['personalRecipes'] as List);
        if (sent.length == 1) {
          failed.complete();
          throw StateError('failed');
        }
        if (!empty.isCompleted) empty.complete();
      }, personal: discovery);
      addTearDown(catalog.dispose);
      catalog.configure('en', {});
      await failed.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      await discovery.setEnabled(false);
      await seed(db, 'usr-anonymous-2', 'usr-anonymous', 'Later');
      await empty.future.timeout(const Duration(seconds: 5));
      expect(sent.first, hasLength(1));
      expect(sent.skip(1), everyElement(isEmpty));
    },
  );

  test('opaque IDs are validated and restricted to search and App Intents', () {
    final id = 'p_${'b' * 64}';
    for (final bad in [
      id,
      'usr-anonymous-1',
      'p_abc',
      '${id}a',
      '$id?',
      id.toUpperCase(),
    ]) {
      for (final source in ['app_intent', 'android_search', 'android_pin']) {
        final parsed = DiscoveryLaunch.parse({
          'id': bad,
          'action': 'recipe',
          'source': source,
        });
        expect(parsed != null, bad == id && source != 'android_pin');
      }
    }
  });
}

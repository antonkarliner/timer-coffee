import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interrupted_library_data_test.dart'
    show addRecipe, cloudBag, owner, recipeId, session, vector;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('only committed changes sync, in order, and offline Undo survives reconciliation', () async {
    SharedPreferences.setMockInitialValues({});
    var online = false;
    final remote = <String, Map<String, dynamic>>{
      'user_coffee_beans': cloudBag('bag', 100, 1),
    };
    final writes = <String>[];
    final deleting = Completer<void>();
    final releaseDelete = Completer<void>();
    final restored = Completer<void>();
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner',
      currentSession: () => online ? session(owner) : null,
      localPartitionIsActive: () => true,
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (request.method != 'GET') {
          writes.add(table);
          final body = jsonDecode(request.body);
          final data =
              (body is List ? body.single : body) as Map<String, dynamic>;
          if (table == 'user_stats' &&
              data['is_deleted'] == true &&
              !deleting.isCompleted) {
            deleting.complete();
            await releaseDelete.future;
          }
          final old = remote[table];
          final query = request.url.queryParameters;
          if (request.method == 'POST' ||
              (old != null &&
                  query['version_vector'] == 'eq.${old['version_vector']}' &&
                  query['is_deleted'] == 'eq.${old['is_deleted']}')) {
            remote[table] = {...?old, ...data};
          }
          if (table == 'user_stats' &&
              deleting.isCompleted &&
              data['is_deleted'] == false &&
              !restored.isCompleted) {
            restored.complete();
          }
        }
        return http.Response(
          jsonEncode([if (remote.containsKey(table)) remote[table]]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(scope.client.dispose);
    final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    await addRecipe(db);
    final bags = CoffeeBeansProvider(db, DatabaseProvider(db));
    final diary = UserStatProvider(db, bags);
    await db.coffeeBeansDao.insertCoffeeBeans(
      CoffeeBeansModel(
        beansUuid: 'bag',
        name: 'Bag',
        origin: 'Origin',
        roaster: 'Roaster',
        packageWeightGrams: 100,
        versionVector: vector(1),
      ),
    );
    Future<void> save() => diary.insertUserStat(
      statUuid: 'brew',
      entrySource: 1,
      recipeId: recipeId,
      brewingMethodId: 'm',
      sweetnessSliderPosition: 1,
      strengthSliderPosition: 1,
      coffeeBeansUuid: 'bag',
      coffeeAmount: 15,
      waterAmount: 250,
    );
    online = true;
    await db.customStatement('''
      CREATE TRIGGER reject_bag BEFORE UPDATE ON coffee_beans
      BEGIN SELECT RAISE(FAIL, 'bag write failed'); END;
    ''');
    await expectLater(save(), throwsA(anything));
    await db.customStatement('DROP TRIGGER reject_bag');
    expect(await diary.fetchRecentStats(), isEmpty);
    expect(writes, isEmpty);
    await save();
    expect(remote['user_coffee_beans']!['package_weight_grams'], 85);
    await expectLater(save(), throwsStateError);
    expect(
      (await db.select(db.coffeeBeans).getSingle()).packageWeightGrams,
      85,
    );
    final first = await diary.deleteDiaryEntry('brew');
    await deleting.future.timeout(const Duration(seconds: 2));
    await diary.undoDiaryDeletion(first);
    expect(writes.where((t) => t == 'user_stats'), hasLength(2));
    releaseDelete.complete();
    await restored.future.timeout(const Duration(seconds: 2));
    expect(remote['user_stats']!['is_deleted'], isFalse);
    expect(remote['user_coffee_beans']!['package_weight_grams'], 85);

    online = false;
    final count = writes.length;
    final second = await diary.deleteDiaryEntry('brew');
    await diary.undoDiaryDeletion(second);
    expect(writes, hasLength(count));
    online = true;
    await diary.syncNewUserStats();
    await bags.syncNewCoffeeBeans();
    final stat = await db.select(db.userStats).getSingle();
    final bag = await db.select(db.coffeeBeans).getSingle();
    expect(remote['user_stats']!['version_vector'], stat.versionVector);
    expect(remote['user_stats']!['is_deleted'], isFalse);
    expect(remote['user_stats']!['coffee_beans_uuid'], 'bag');
    expect(remote['user_coffee_beans']!['version_vector'], bag.versionVector);
    expect(remote['user_coffee_beans']!['package_weight_grams'], 85);
    expect(bag.packageWeightGrams, 85);
  });
}

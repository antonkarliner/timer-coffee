import 'dart:async';
import 'dart:convert';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/providers/coffee_beans_provider.dart';
import 'package:coffee_timer/providers/database_provider.dart';
import 'package:coffee_timer/providers/user_stat_provider.dart';
import 'package:coffee_timer/services/data_export_service.dart';
import 'package:coffee_timer/utils/diary_revision.dart';
import 'package:coffee_timer/widgets/brew_diary/diary_conflict_review.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'interrupted_library_data_test.dart'
    show addRecipe, owner, recipeId, session, vector;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, dynamic> cloud;
  String? signedIn;
  final writes = <http.Request>[];
  Future<void> Function()? onMetadata;
  Future<void> Function()? onDownload;
  Future<void> Function()? onPatch;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cloud = {
      'user_id': owner,
      'stat_uuid': 'brew',
      'recipe_id': recipeId,
      'coffee_amount': 20,
      'water_amount': 300,
      'sweetness_slider_position': 1,
      'strength_slider_position': 1,
      'brewing_method_id': 'm',
      'created_at': '2026-10-11T00:00:00.395Z',
      'is_marked': false,
      'version_vector': vector(1),
      'is_deleted': false,
      'notes': 'initial',
    };
    signedIn = owner;
    writes.clear();
    onMetadata = null;
    onDownload = null;
    onPatch = null;
  });

  Future<UserStatProvider> phone() async {
    final scope = AccountDatabaseScope(
      userId: owner,
      partitionId: 'user:$owner',
      currentSession: () => signedIn == null ? null : session(signedIn!),
      localPartitionIsActive: () => true,
      supabaseUrl: 'https://test.invalid',
      supabaseKey: 'key',
      httpClient: MockClient((request) async {
        final query = request.url.queryParameters;
        final rows = <Map<String, dynamic>>[];
        if (request.method == 'GET') {
          if (query['stat_uuid'] == null) {
            await onMetadata?.call();
            rows.add(cloud);
          } else {
            rows.add({...cloud});
            await onDownload?.call();
          }
        } else {
          writes.add(request);
          final payload = jsonDecode(request.body);
          if (request.method == 'PATCH') {
            await onPatch?.call();
            if (query['user_id'] == 'eq.$owner' &&
                query['stat_uuid'] == 'eq.brew' &&
                query['version_vector'] == 'eq.${cloud['version_vector']}' &&
                query['is_deleted'] == 'eq.${cloud['is_deleted']}') {
              cloud.addAll(payload);
              rows.add(cloud);
            }
          } else {
            // The UUID is already present. A missing-row insert must not
            // replace it, even if the existing row is a tombstone.
            if (!request.headers['prefer']!.contains('ignore-duplicates')) {
              cloud = payload is List ? payload.single : payload;
              rows.add(cloud);
            }
          }
        }
        return http.Response(
          jsonEncode(rows),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    addTearDown(scope.client.dispose);
    final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    addTearDown(db.close);
    await addRecipe(db);
    if (cloud['coffee_beans_uuid'] != null) {
      await db.coffeeBeansDao.insertCoffeeBeans(
        CoffeeBeansModel(
          beansUuid: 'bag',
          name: 'Bag',
          origin: 'Origin',
          roaster: 'Roaster',
          packageWeightGrams: 85,
          versionVector: vector(1),
        ),
      );
    }
    final diary = UserStatProvider(
      db,
      CoffeeBeansProvider(db, DatabaseProvider(db)),
    );
    await diary.syncNewUserStats();
    return diary;
  }

  Future<UserStat> brew(UserStatProvider phone) =>
      phone.db.select(phone.db.userStats).getSingle();

  for (final reverse in [false, true]) {
    test(
      'concurrent offline notes both survive, reverse order $reverse',
      () async {
        final a = await phone();
        final b = await phone();
        signedIn = null;
        await a.updateUserStat(statUuid: 'brew', notes: 'A\nsecond line');
        await b.updateDiaryNotes(statUuid: 'brew', notes: 'B');
        expect((await brew(a)).versionVector, (await brew(b)).versionVector);
        expect(writes, isEmpty);

        signedIn = owner;
        for (var pass = 0; pass < 3; pass++) {
          for (final device in reverse ? [b, a] : [a, b]) {
            await device.syncNewUserStats();
          }
        }

        expect(cloud['notes'], 'A\nsecond line\n\n---\n\nB');
        expect(cloud['version_vector'], vector(3));
        for (final device in [a, b]) {
          final row = await brew(device);
          expect(row.notes, cloud['notes']);
          expect(row.versionVector, cloud['version_vector']);
          expect(row.recipeId, recipeId);
        }
        expect(writes.map((request) => request.method), ['PATCH', 'PATCH']);
        final merge = writes.last;
        expect(
          (jsonDecode(merge.body) as Map).keys,
          unorderedEquals(['notes', 'version_vector']),
        );
        expect(merge.url.queryParameters, isNot(contains('notes')));
      },
    );
  }

  test(
    'a clear, other field difference or foreign note cannot be merged',
    () async {
      final a = await phone();
      signedIn = null;
      await a.updateDiaryNotes(statUuid: 'brew', notes: 'private');
      signedIn = owner;
      cloud.addAll({'version_vector': vector(2), 'notes': ''});
      await a.syncNewUserStats();
      cloud.addAll({'notes': 'different', 'rating': 4});
      await a.syncNewUserStats();
      cloud.addAll({'user_id': 'another-owner', 'rating': null});
      await a.syncNewUserStats();
      cloud['user_id'] = owner;
      onDownload = () async {
        signedIn = 'another-owner';
      };
      await a.syncNewUserStats();
      expect((await brew(a)).notes, 'private');
      expect(cloud['notes'], 'different');
      expect(writes, isEmpty);
    },
  );

  test('an intervening cloud deletion blocks the notes patch', () async {
    final a = await phone();
    signedIn = null;
    await a.updateDiaryNotes(statUuid: 'brew', notes: 'local');
    signedIn = owner;
    cloud.addAll({'version_vector': vector(2), 'notes': 'other'});
    onPatch = () async {
      cloud['is_deleted'] = true;
    };
    await a.syncNewUserStats();
    expect(writes.single.method, 'PATCH');
    expect(cloud['is_deleted'], isTrue);
    expect(cloud['notes'], 'other');
    expect((await brew(a)).notes, 'local');
    expect(diaryCloudVersion((await brew(a)).versionVector), vector(2));
  });

  test('a delayed deletion cannot replace a newer offline Undo', () async {
    final a = await phone();
    onMetadata = () async {
      signedIn = null;
      await a.deleteUserStat('brew');
      signedIn = owner;
      cloud.addAll({
        'version_vector': vector(2),
        'is_deleted': true,
        'deleted_at': (await brew(a)).deletedAt!.toUtc().toIso8601String(),
      });
    };
    onDownload = () async {
      signedIn = null;
      await a.restoreUserStat('brew');
      signedIn = owner;
    };
    await a.syncNewUserStats();
    final restored = await brew(a);
    expect(diaryCloudVersion(restored.versionVector), vector(3));
    expect(restored.isDeleted, isFalse);
    expect(restored.deletedAt, isNull);
    expect(writes, isEmpty);

    onMetadata = null;
    onDownload = null;
    await a.syncNewUserStats();
    expect(cloud['version_vector'], vector(3));
    expect(cloud['is_deleted'], isFalse);
  });

  test('a queued local winner is rechecked before uploading', () async {
    final a = await phone();
    signedIn = null;
    await a.updateDiaryNotes(statUuid: 'brew', notes: 'stale');
    signedIn = owner;
    onMetadata = () async {
      signedIn = null;
      await a.updateDiaryNotes(statUuid: 'brew', notes: 'fresh');
      signedIn = owner;
    };
    await a.syncNewUserStats();
    expect((await brew(a)).notes, 'fresh');
    expect(writes, isEmpty);
    onMetadata = null;
    await a.syncNewUserStats();
    expect(cloud['notes'], 'fresh');
    expect(cloud['version_vector'], vector(3));
  });

  Future<UserStatProvider> conflictingPhone() async {
    final a = await phone();
    signedIn = null;
    await a.updateUserStat(statUuid: 'brew', notes: '', rating: 2);
    signedIn = owner;
    cloud.addAll({
      'version_vector': vector(2),
      'notes': 'cloud note',
      'rating': 4,
    });
    await a.syncNewUserStats();
    expect(a.diaryConflicts.value, hasLength(1));
    expect(writes, isEmpty);
    return a;
  }

  for (final reverse in [true, false]) {
    test(
      'unequal offline edits survive sync and resolve, reverse $reverse',
      () async {
        cloud['notes'] = null;
        final a = await phone();
        final b = await phone();
        signedIn = null;
        await a.updateDiaryTags(statUuid: 'brew', tags: 'fruit');
        await a.updateDiaryRating(statUuid: 'brew', rating: 2);
        await b.updateDiaryRating(statUuid: 'brew', rating: 5);
        final export = await DataExportService(database: a.db).buildLocalDump();
        expect(export['brews'].single['version_vector'], vector(3));
        signedIn = owner;
        final (first, last) = reverse ? (b, a) : (a, b);
        await first.syncNewUserStats();
        await last.syncNewUserStats();
        expect(writes, hasLength(1));
        expect(writes.first.body, isNot(contains('localBase')));
        expect((await brew(a)).rating, 2);
        expect((await brew(b)).rating, 5);
        clearDiaryReviews(last.db);
        final reopened = UserStatProvider(last.db, last.coffeeBeansProvider);
        await reopened.syncNewUserStats();
        final conflict = reopened.diaryConflicts.value.values.single;
        expect(
          await reopened.resolveDiaryConflict(conflict, keepLocal: reverse),
          isTrue,
        );
        await first.syncNewUserStats();
        await reopened.syncNewUserStats();
        for (final device in [a, b]) {
          final row = await brew(device);
          expect(row.rating, 2);
          expect(row.tags, 'fruit');
          expect(row.versionVector, vector(4));
          expect(device.diaryConflicts.value, isEmpty);
        }
        expect(writes, hasLength(2));
      },
    );
  }

  test(
    'an old equal-counter conflict stays pending when cloud advances',
    () async {
      cloud.addAll({'notes': null, 'rating': 4, 'version_vector': vector(2)});
      final a = await phone();
      cloud['rating'] = 1;
      await a.syncNewUserStats();
      expect(a.diaryConflicts.value.values.single.cloud.rating, 1);
      cloud.addAll({'version_vector': vector(3), 'rating': 3});
      await a.syncNewUserStats();
      expect(a.diaryConflicts.value.values.single.cloud.rating, 3);
      expect((await brew(a)).rating, 4);
      expect(writes, isEmpty);
    },
  );

  test(
    'a stale choice cannot pass an account swap or an equal-counter rewrite',
    () async {
      final a = await conflictingPhone();
      final choice = a.diaryConflicts.value.values.single;
      signedIn = 'someone-else';
      expect(a.canReviewDiary, isFalse);
      expect(await a.resolveDiaryConflict(choice, keepLocal: true), isFalse);
      signedIn = owner;
      cloud['rating'] = 5;
      expect(await a.resolveDiaryConflict(choice, keepLocal: true), isFalse);
      final current = a.diaryConflicts.value.values.single;
      expect(current.cloud.rating, 5);
      expect((await brew(a)).notes, '');
      onDownload = () async {
        signedIn = 'someone-else';
      };
      expect(await a.resolveDiaryConflict(current, keepLocal: false), isFalse);
      signedIn = owner;
      clearDiaryReviews(a.db);
      expect(await a.resolveDiaryConflict(current, keepLocal: false), isFalse);
      expect(writes, isEmpty);
    },
  );

  test('a late response cannot replace a local edit during review', () async {
    final a = await conflictingPhone();
    final choice = a.diaryConflicts.value.values.single;
    onPatch = () async {
      signedIn = null;
      await a.updateDiaryTags(statUuid: 'brew', tags: 'new');
      signedIn = owner;
    };
    expect(await a.resolveDiaryConflict(choice, keepLocal: false), isFalse);
    expect((await brew(a)).tags, 'new');
    expect((await brew(a)).notes, '');
    expect(cloud['notes'], 'cloud note');
    expect(writes.single.method, 'PATCH');
  });

  test(
    'an intervening deletion blocks a choice, direct edit and bulk upload',
    () async {
      final a = await conflictingPhone();
      final choice = a.diaryConflicts.value.values.single;
      onPatch = () async {
        cloud['is_deleted'] = true;
      };
      expect(await a.resolveDiaryConflict(choice, keepLocal: true), isFalse);
      expect(cloud['notes'], 'cloud note');
      await a.batchUploadUserStats();
      expect(writes.last.headers['prefer'], contains('ignore-duplicates'));
      expect(cloud['is_deleted'], isTrue);
      final read = Completer<void>();
      onDownload = () async => read.complete();
      await a.updateDiaryNotes(statUuid: 'brew', notes: 'offline');
      await read.future.timeout(const Duration(seconds: 2));
      onDownload = null;
      await a.syncNewUserStats();
      expect(cloud['is_deleted'], isTrue);
      expect(cloud['notes'], 'cloud note');
      expect((await brew(a)).isDeleted, isTrue);
      expect((await brew(a)).notes, 'offline');
      expect(writes, hasLength(2));
      expect(a.diaryConflicts.value, isEmpty);
    },
  );

  void linked() => cloud.addAll({
    'entry_source': 1,
    'coffee_beans_uuid': 'bag',
    'coffee_amount': 15,
  });

  Future<double?> weight(UserStatProvider diary) async =>
      (await diary.db.select(diary.db.coffeeBeans).getSingle())
          .packageWeightGrams;

  test(
    '20 g vs 10 g from a 15 g brew is held without replaying either dose',
    () async {
      linked();
      final a = await phone();
      final b = await phone();
      signedIn = null;
      await a.updateDiaryAmounts(
        statUuid: 'brew',
        coffeeAmount: 20,
        waterAmount: 300,
      );
      await b.updateDiaryAmounts(
        statUuid: 'brew',
        coffeeAmount: 10,
        waterAmount: 300,
      );
      expect(await weight(a), 80);
      expect(await weight(b), 90);
      signedIn = owner;
      await a.syncNewUserStats();
      await b.syncNewUserStats();
      final conflict = b.diaryConflicts.value.values.single;
      expect(conflict.affectsInventory, isTrue);
      for (final keepLocal in [true, false]) {
        expect(
          await b.resolveDiaryConflict(conflict, keepLocal: keepLocal),
          isFalse,
        );
      }
      await b.syncNewUserStats();
      expect(cloud['coffee_amount'], 20);
      expect((await brew(b)).coffeeAmount, 10);
      expect(await weight(a), 80);
      expect(await weight(b), 90);
      expect(writes, hasLength(1));
    },
  );

  test(
    'an unacknowledged deletion survives two edits and a later actual Undo wins',
    () async {
      linked();
      final a = await phone();
      final b = await phone();
      signedIn = null;
      await a.deleteDiaryEntry('brew');
      await b.updateDiaryNotes(statUuid: 'brew', notes: 'edited');
      await b.updateDiaryRating(statUuid: 'brew', rating: 4);
      signedIn = owner;
      await b.syncNewUserStats();
      expect(cloud['version_vector'], vector(3));
      await a.syncNewUserStats();
      expect((await brew(a)).isDeleted, isTrue);
      expect(await weight(a), 100);
      expect(cloud['is_deleted'], isTrue);
      expect(cloud['notes'], 'edited');
      expect(cloud['version_vector'], vector(4));
      await b.syncNewUserStats();
      signedIn = null;
      await b.restoreUserStat('brew');
      signedIn = owner;
      await b.syncNewUserStats();
      await a.syncNewUserStats();
      expect(cloud['is_deleted'], isFalse);
      expect((await brew(a)).isDeleted, isFalse);
      expect((await brew(a)).notes, 'edited');
      expect(writes, hasLength(3));
    },
  );

  for (final changed in [false, true]) {
    test(
      'offline Undo and a later note require the exact tombstone, changed $changed',
      () async {
        linked();
        final a = await phone();
        signedIn = null;
        final receipt = await a.deleteDiaryEntry('brew');
        signedIn = owner;
        await a.syncNewUserStats();
        expect(cloud['is_deleted'], isTrue);
        signedIn = null;
        await a.undoDiaryDeletion(receipt);
        await a.updateDiaryNotes(statUuid: 'brew', notes: 'after undo');
        expect(await weight(a), 85);
        if (changed) cloud['notes'] = 'another edit';
        signedIn = owner;
        await a.syncNewUserStats();
        expect(cloud['is_deleted'], changed);
        expect((await brew(a)).isDeleted, changed);
        expect(cloud['notes'], changed ? 'another edit' : 'after undo');
        expect((await brew(a)).notes, 'after undo');
        expect(await weight(a), 85);
        expect(writes, hasLength(changed ? 1 : 2));
      },
    );
  }

  group('review sheet', () {
    late UserStatProvider a;
    // The real Supabase client starts an auth timer and JSON isolate.
    // Create it outside testWidgets' fake clock so teardown can close both.
    setUp(() async {
      a = await conflictingPhone();
    });

    testWidgets(
      'review distinguishes seconds and temperatures at phone width',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final local = (await brew(a)).createdAt.toLocal();
        final other = local.add(const Duration(seconds: 9));
        cloud.addAll({
          'created_at': other.toUtc().toIso8601String(),
          'water_temp': 95,
        });
        await a.syncNewUserStats();
        await tester.pumpWidget(
          ChangeNotifierProvider<UserStatProvider>.value(
            value: a,
            child: MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: DiaryConflictReview(
                  entries: const [],
                  date: DateFormat('yyyy-MM-dd'),
                  time: DateFormat('hh:mm a'),
                  onRefresh: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Review conflicting edits'));
        await tester.pumpAndSettle();
        final clock = DateFormat('hh:mm:ss a');
        expect(find.textContaining(clock.format(local)), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, -440));
        await tester.pumpAndSettle();
        expect(find.textContaining(clock.format(other)), findsOneWidget);
        expect(find.text('95 °C · 203 °F'), findsOneWidget);
        expect(writes, isEmpty);
      },
    );

    for (final keepLocal in [true, false]) {
      testWidgets('review a clear and a rating, keep local $keepLocal', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final entries = await a.fetchDiaryEntries('en');
        var refreshes = 0;
        await tester.pumpWidget(
          ChangeNotifierProvider<UserStatProvider>.value(
            value: a,
            child: MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: DiaryConflictReview(
                  entries: entries,
                  date: DateFormat('yyyy-MM-dd'),
                  time: DateFormat('HH:mm'),
                  onRefresh: () => refreshes++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Review conflicting edits'));
        await tester.pumpAndSettle();
        expect(find.text('This device'), findsNWidgets(2));
        expect(find.text('Cloud'), findsNWidgets(2));
        expect(find.text('cloud note'), findsOneWidget);
        expect(find.text('Rating'), findsNWidgets(2));
        final button = find.widgetWithText(
          ElevatedButton,
          keepLocal ? 'This device' : 'Cloud',
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(refreshes, 1);
        expect(find.text('Review conflicting edits'), findsNothing);
        expect(cloud['notes'], keepLocal ? '' : 'cloud note');
        expect(cloud['rating'], keepLocal ? 2 : 4);
        expect(cloud['version_vector'], vector(3));
        expect((await brew(a)).notes, cloud['notes']);
        expect((await brew(a)).rating, cloud['rating']);
        expect(a.diaryConflicts.value, isEmpty);
        expect(writes.single.method, 'PATCH');
      });
    }
  });
}

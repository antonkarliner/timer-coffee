import 'dart:convert';
import 'dart:io';

import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/database/device_library_removal.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/fig_reminders.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:coffee_timer/services/notification_settings_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/utils/diary_revision.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Fake implements GoTrueClient {
  @override
  Session? currentSession;

  @override
  User? get currentUser => currentSession?.user;

  void signIn(String id, {bool guest = false}) {
    currentSession = Session(
      accessToken: 'test',
      tokenType: 'bearer',
      user: User(
        id: id,
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        createdAt: '',
        isAnonymous: guest,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late SharedPreferences prefs;
  late _Auth auth;
  final handles = <AppDatabase>[];
  AccountDataStore open({http.Client? cloud}) => AccountDataStore(
    auth: auth,
    prefs: prefs,
    supabaseUrl: 'https://example.test',
    supabaseKey: 'test',
    databaseFactory: (scope) {
      final testScope = cloud == null
          ? scope
          : AccountDatabaseScope(
              userId: scope.userId,
              partitionId: scope.partitionId,
              supabaseUrl: 'https://example.test',
              supabaseKey: 'test',
              currentSession: () => auth.currentSession,
              httpClient: cloud,
            );
      final db = AppDatabase(
        NativeDatabase(File('${dir.path}/${scope.databaseName}')),
        accountScope: testScope,
      );
      handles.add(db);
      return db;
    },
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'lastUserRecipeSyncTimestamp.user:a': 'old',
      'lastUserRecipeSyncTimestamp.user:b': 'keep',
    });
    prefs = await SharedPreferences.getInstance();
    dir = await Directory.systemTemp.createTemp('library-removal-');
    auth = _Auth()..signIn('a');
  });
  tearDown(() async {
    for (final db in handles) {
      await db.close();
    }
    handles.clear();
    await dir.delete(recursive: true);
  });

  Future<void> stock(AppDatabase db) => db
      .into(db.coffeeBeans)
      .insert(
        CoffeeBeansCompanion.insert(
          beansUuid: 'same-uuid',
          roaster: 'R',
          name: 'private name',
          origin: 'O',
          versionVector: '',
        ),
      );

  test(
    'a confirmed removal resumes after restart for precisely one owner',
    () async {
      final store = open();
      await stock(store.openAccount('a'));
      await stock(store.openAccount('b'));
      expect(await store.libraryRemovalSummary('a'), 1);
      String scope(String user) => FigReminders.libraryScope(
        store.openAccount(user).accountScope!.databaseName,
      );
      final first = scope('a');
      final other = scope('b');
      await prefs.setBool('$first.alerts', true);
      await prefs.setString('$first.key', 'shown');
      await prefs.setBool('$other.alerts', true);
      await store.prepareLibraryRemoval('a');
      await expectLater(store.removeLibraryFromDevice('a'), throwsStateError);
      await Future.wait(handles.map((db) => db.close()));
      handles.clear();
      auth.signIn('b');
      final restarted = open();
      await Future.wait([
        restarted.resumePendingLibraryRemovals(),
        restarted.removeLibraryFromDevice('a'),
      ]);
      await restarted.resumePendingLibraryRemovals();
      final a = restarted.openAccount('a');
      expect(await a.select(a.coffeeBeans).get(), isEmpty);
      expect(await restarted.libraryRemovalSummary('b'), 1);
      expect(prefs.getString('lastUserRecipeSyncTimestamp.user:b'), 'keep');
      expect(prefs.containsKey('lastUserRecipeSyncTimestamp.user:a'), isFalse);
      expect(prefs.getBool('legacyRecipesRecovered.a'), true);
      expect(prefs.getKeys().where((k) => k.startsWith(first)), isEmpty);
      expect(prefs.getBool('$other.alerts'), isTrue);
    },
  );

  test(
    'reminders follow a retained library and disappear on removal',
    () async {
      final store = open();
      final a = store.openAccount('a');
      final guest = store.openAccount('guest');
      final onboarding = OnboardingService(prefs);
      addTearDown(onboarding.dispose);
      await NotificationSettingsService.instance.init();
      LocalNotificationSchedulerService.testMode = true;
      addTearDown(() {
        LocalNotificationSchedulerService.resetTestState();
        LocalNotificationSchedulerService.testMode = false;
      });
      final scheduler = LocalNotificationSchedulerService.instance;
      final pending = LocalNotificationSchedulerService.testScheduled;
      final fire = DateTime(DateTime.now().year + 1, 1, 12, 9);
      Future<void> restore(AppDatabase db) async {
        await scheduler.rescheduleAll(
          database: db,
          onboarding: onboarding,
          locale: 'en',
        );
      }

      Future<bool> brew(AppDatabase db, String id) => scheduler.setBrewLater(
        database: db,
        recipeId: id,
        methodId: 'v60',
        fireAt: fire,
        source: 'test',
        locale: 'en',
        recipeName: 'Private $id',
      );
      const roasterKey = 'notif_roaster_contrib_scheduled_v1.user:a';
      await prefs.setString(
        roasterKey,
        jsonEncode({
          'cluster': {
            'roaster': 'Private roaster',
            'beanUuid': 'a-bean',
            'f': fire.millisecondsSinceEpoch,
          },
        }),
      );
      expect(await brew(a, 'a-private'), isTrue);
      expect(
        await scheduler.setJanuaryReminder(
          a,
          lookupAppLocalizations(const Locale('en')),
          fire,
        ),
        isTrue,
      );
      await restore(a);
      final alarm = pending.singleWhere((e) => e.id >= 0x26000000).id;
      expect(pending.map((e) => e.id), containsAll([1901, 1801, alarm]));
      await store.beginExplicitSignOut();
      auth.currentSession = null;
      await store.observeAuthState();
      await store.resumePendingLibraryRemovals();
      expect(pending, isEmpty);
      auth.signIn('guest', guest: true);
      await restore(guest);
      expect(await scheduler.pendingBrewLater(database: guest), isNull);
      expect(await scheduler.januaryReminder(guest), isNull);
      expect(await brew(a, 'late'), isFalse);
      await restore(a);
      expect(pending, isEmpty);
      expect(await brew(guest, 'guest-private'), isTrue);

      auth.signIn('a');
      await store.observeAuthState();
      await restore(a);
      expect(pending.map((e) => e.id), containsAll([1901, 1801, alarm]));
      await store.prepareLibraryRemoval('a');
      auth.signIn('guest', guest: true);
      await store.removeLibraryFromDevice('a');
      expect(pending, isEmpty);
      expect(prefs.containsKey(roasterKey), isFalse);
      expect(prefs.containsKey('notif_brew_later_v1.user:a'), isFalse);
      expect(await scheduler.januaryReminder(a), isNull);
      await restore(guest);
      expect(pending.single.payload, '/recipes/v60/guest-private?t=brew_later');
    },
  );

  test(
    'guest, wrong account, and cancelled sign-out preserve local records',
    () async {
      final store = open();
      await stock(store.openAccount('a'));
      await expectLater(store.prepareLibraryRemoval('b'), throwsStateError);
      await store.prepareLibraryRemoval('a');
      await store.cancelLibraryRemoval('a');
      auth.signIn('guest', guest: true);
      await expectLater(store.prepareLibraryRemoval('guest'), throwsStateError);
      await store.removeLibraryFromDevice('a');
      await store.resumePendingLibraryRemovals();
      auth.signIn('a');
      expect(await store.libraryRemovalSummary('a'), 1);
    },
  );
  test(
    'cloud preflight compares bag weight and flags unavailable checks',
    () async {
      var available = true;
      double? cloudWeight = 460;
      final store = open(
        cloud: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.queryParameters['user_id'], 'eq.a');
          if (!available) return http.Response('offline', 503);
          return http.Response(
            jsonEncode([
              {
                'beans_uuid': 'same-uuid',
                'version_vector': '',
                'is_deleted': false,
                'package_weight_grams': cloudWeight,
                'is_favorite': false,
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await stock(store.openAccount('a'));
      expect(await store.unconfirmedLibraryRecords('a'), 1);
      cloudWeight = null;
      expect(await store.unconfirmedLibraryRecords('a'), 0);
      available = false;
      expect(await store.unconfirmedLibraryRecords('a'), isNull);
      expect(await store.libraryRemovalSummary('a'), 1);
    },
  );

  test(
    'equal diary versions with different fields are unconfirmed and removal clears review',
    () async {
      final remote = <String, dynamic>{
        'stat_uuid': 'brew',
        'recipe_id': 'bean',
        'coffee_amount': 15,
        'water_amount': 250,
        'sweetness_slider_position': 1,
        'strength_slider_position': 1,
        'brewing_method_id': 'm',
        'created_at': '2026-10-11T00:00:00.395Z',
        'notes': 'cloud',
        'is_marked': false,
        'is_deleted': false,
        'version_vector': 'same',
      };
      final store = open(
        cloud: MockClient((request) async {
          expect(request.url.queryParameters['user_id'], 'eq.a');
          expect(request.url.queryParameters['select'], contains('notes'));
          return http.Response(
            jsonEncode([remote]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final db = store.openAccount('a');
      await db.customStatement('PRAGMA foreign_keys = OFF');
      await db.customStatement('''
      INSERT INTO user_stats (
        stat_uuid, recipe_id, coffee_amount, water_amount, sweetness_slider_position,
        strength_slider_position, brewing_method_id, created_at, notes, version_vector
      ) VALUES ('brew', 'bean', 15, 250, 1, 1, 'm', strftime('%s','2026-10-11'), '', 'same')
    ''');
      expect(await store.unconfirmedLibraryRecords('a'), 1);
      remote['notes'] = '';
      expect(await store.unconfirmedLibraryRecords('a'), 0);
      remote['rating'] = 5;
      expect(await store.unconfirmedLibraryRecords('a'), 1);
      final local = (await db.userStatsDao.fetchStatByUuid('brew'))!;
      final reviews = diaryReviews(db);
      reviews.value = {
        'brew': DiaryConflict('a', local, local.copyWith(rating: 5)),
      };
      await store.prepareLibraryRemoval('a');
      auth.signIn('b');
      await store.removeLibraryFromDevice('a');
      expect(reviews.value, isEmpty);
    },
  );

  // Fails on a machine outside UTC if the zone-less value is read as local.
  test('cloud preflight reads zone-less cloud timestamps as UTC', () async {
    final pref = {
      'recipe_id': 'usr-a-1',
      'last_used': '2026-11-24T11:07:59',
      'is_favorite': true,
      'sweetness_slider_position': 1,
      'strength_slider_position': 2,
      'coffee_chronicler_slider_position': 0,
      'custom_coffee_amount': null,
      'custom_water_amount': null,
      'custom_grind_size': null,
      'custom_water_temp': null,
    };
    final store = open(
      cloud: MockClient(
        (request) async => http.Response(
          jsonEncode(
            request.url.path.endsWith('/user_recipe_preferences') ? [pref] : [],
          ),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    final db = store.openAccount('a');
    final used = DateTime.utc(2026, 11, 24, 11, 7, 59);
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db.customStatement(
      'INSERT INTO user_recipe_preferences (recipe_id, last_used, is_favorite) '
      "VALUES ('usr-a-1', ${used.millisecondsSinceEpoch ~/ 1000}, 1)",
    );
    expect(await store.unconfirmedLibraryRecords('a'), 0);
  });
}

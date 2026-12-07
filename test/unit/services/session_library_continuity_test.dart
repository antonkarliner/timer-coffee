import 'dart:convert';

import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Fake implements GoTrueClient {
  @override
  Session? currentSession;
}

Session _session(String id, {String provider = 'apple'}) => Session(
  accessToken: 'test-token',
  tokenType: 'bearer',
  user: User(
    id: id,
    aud: 'authenticated',
    createdAt: '',
    appMetadata: {'provider': provider},
    userMetadata: {},
    isAnonymous: provider == 'anonymous',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late _Auth auth;
  late AccountDataStore store;
  AccountDataStore newStore() => AccountDataStore(
    auth: auth,
    prefs: prefs,
    supabaseUrl: 'https://project.example',
    supabaseKey: 'fixture',
    databaseFactory: (scope) {
      final db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
      addTearDown(db.close);
      addTearDown(scope.client.dispose);
      return db;
    },
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    auth = _Auth();
    store = newStore();
  });

  Future<LocalStorage> prepare() => ProjectSessionStorage.prepare(
    directUrl: 'https://project.example',
    proxyUrl: 'https://api.example',
    prefs: prefs,
  );
  String serialized(String uid, {int expires = 1, bool guest = false}) =>
      jsonEncode({
        'access_token': 'token-$uid-$expires',
        'token_type': 'bearer',
        'expires_at': expires,
        'user': {'id': uid, 'is_anonymous': guest},
      });
  test(
    'a partial SDK session cannot mask the recoverable other route',
    () async {
      await prefs.setString(
        'sb-project-auth-token',
        jsonEncode({
          'access_token': 'incomplete',
          'user': {'id': 'a'},
        }),
      );
      final raw = serialized('b');
      await prefs.setString('sb-api-auth-token', raw);
      expect(await (await prepare()).accessToken(), raw);
      expect(store.needsAccountSelection, isFalse);
    },
  );

  test(
    'the native SDK initializes the migrated storage and restores the session',
    () async {
      final expiry =
          DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
          1000;
      final claims = base64Url
          .encode(utf8.encode(jsonEncode({'exp': expiry})))
          .replaceAll('=', '');
      final persisted = _session('returning').copyWith(
        accessToken: 'test.$claims.signature',
        refreshToken: 'fixture',
      );
      await prefs.setString(
        'sb-api-auth-token',
        jsonEncode(persisted.toJson()),
      );
      final storage = await prepare();
      await Supabase.initialize(
        url: 'https://project.example',
        anonKey: 'fixture',
        authOptions: FlutterAuthClientOptions(
          localStorage: storage,
          autoRefreshToken: false,
        ),
      );
      addTearDown(Supabase.instance.dispose);
      expect(
        Supabase.instance.client.auth.currentSession?.user.id,
        'returning',
      );
    },
  );

  for (final key in ['sb-project-auth-token', 'sb-api-auth-token']) {
    test('migrates $key and sign-out cannot resurrect it', () async {
      final raw = serialized('a');
      await prefs.setString(key, raw);
      final stable = await prepare();
      expect(await stable.accessToken(), raw);
      expect(prefs.getString(key), isNull);
      await stable.removePersistedSession();
      expect(await (await prepare()).accessToken(), isNull);
    });
  }
  test('keeps the more recent session when both routes have one UID', () async {
    await prefs.setString('sb-project-auth-token', serialized('a'));
    await prefs.setString('sb-api-auth-token', serialized('a', expires: 2));
    expect(await (await prepare()).accessToken(), serialized('a', expires: 2));
    expect(store.needsAccountSelection, isFalse);
  });
  test(
    'conflicting accounts stay signed out across restart, without an automatic guest',
    () async {
      await prefs.setString('sb-project-auth-token', serialized('a'));
      await prefs.setString('sb-api-auth-token', serialized('b'));
      expect(await (await prepare()).accessToken(), isNull);
      expect(await (await prepare()).accessToken(), isNull);
      expect(store.needsAccountSelection, isTrue);
      await store.startAnonymousSession();
      expect(store.localOwnerId, isNull);
    },
  );
  test(
    'an ambiguous route change preserves an explicit guest recovery choice',
    () async {
      final raw = serialized('guest', guest: true);
      await prefs.setString('sb-project-auth-token', serialized('a'));
      await prefs.setString('sb-api-auth-token', raw);
      expect(await (await prepare()).accessToken(), isNull);
      expect(store.canRestorePreviousGuest, isTrue);
      expect(await ProjectSessionStorage.readPreviousGuest(prefs), raw);
      auth.currentSession = _session('registered');
      await store.openCurrent();
      expect(store.canRestorePreviousGuest, isFalse);
      expect(await ProjectSessionStorage.readPreviousGuest(prefs), isNull);
    },
  );
  test('a known owner wins over a fresh guest on the proxy', () async {
    await prefs.setString(ProjectSessionStorage.ownerKey, 'registered');
    final registered = serialized('registered');
    await prefs.setString('sb-project-auth-token', registered);
    await prefs.setString(
      'sb-api-auth-token',
      serialized('guest', guest: true),
    );
    expect(await (await prepare()).accessToken(), registered);
  });
  test(
    'process death after sign-out intent cannot restore still-saved session',
    () async {
      auth.currentSession = _session('a');
      await (await prepare()).persistSession(serialized('a'));
      await store.openCurrent();
      await store.beginExplicitSignOut();
      expect(await (await prepare()).accessToken(), isNull);
      auth.currentSession = null;
      expect(newStore().localOwnerId, isNull);
    },
  );
  test(
    'session loss preserves local owner and cloud stays bound across restart and reauthentication',
    () async {
      auth.currentSession = _session('a');
      final db = await store.openCurrent();
      auth.currentSession = null;
      await store.observeAuthState();
      expect(store.needsSignIn, isTrue);
      expect(db.accountScope!.isLocalLibraryActive, isTrue);
      expect(db.accountScope!.currentUser, isNull);
      expect(await store.openCurrent(), same(db));
      expect(newStore().localOwnerId, 'a');
      await store
          .startAnonymousSession(); // no SDK call is allowed in this state
      auth.currentSession = _session('a', provider: 'google');
      expect(await store.openCurrent(), same(db));
      expect(store.needsSignIn, isFalse);
      expect(store.interruptedOwnerId, isNull);
      expect(db.accountScope!.currentUser!.id, 'a');
    },
  );
  test('dismissing the banner lasts for this interruption only', () async {
    expect(store.showInterruptionBanner, isFalse);
    await store.dismissInterruptionBanner();
    auth.currentSession = _session('a');
    await store.observeAuthState();
    auth.currentSession = null;
    await store.observeAuthState();
    expect(store.showInterruptionBanner, isTrue);

    var changes = 0;
    store.addListener(() => ++changes);
    await store.dismissInterruptionBanner();
    expect(changes, 1);
    expect(store.needsSignIn, isTrue);
    store = newStore();
    await store.openCurrent();
    await store.observeAuthState();
    expect(store.showInterruptionBanner, isFalse);

    auth.currentSession = _session('a');
    await store.observeAuthState();
    auth.currentSession = null;
    await store.observeAuthState();
    expect(store.showInterruptionBanner, isTrue);
    await store.dismissInterruptionBanner();
    await store.beginExplicitSignOut();
    await store.observeAuthState();
    expect(store.needsSignIn, isFalse);
    expect(store.showInterruptionBanner, isFalse);
  });
  test(
    'switching after an interruption preserves source and isolates both accounts',
    () async {
      auth.currentSession = _session('a');
      final first = await store.openCurrent();
      auth.currentSession = null;
      await store.observeAuthState();
      auth.currentSession = _session('b');
      final second = await store.openCurrent();
      expect(first.accountScope!.isLocalLibraryActive, isFalse);
      expect(first.accountScope!.currentUser, isNull);
      expect(second.accountScope!.isLocalLibraryActive, isTrue);
      expect(newStore().interruptedOwnerId, 'a');
      await store.beginExplicitSignOut();
      auth.currentSession = null;
      final offline = await store.openCurrent();
      expect(offline.accountScope!.userId, isNull);
      expect(store.interruptedOwnerId, isNull);
    },
  );
  test(
    'failed sign-out restores continuity if the same account is still authenticated',
    () async {
      auth.currentSession = _session('a');
      await store.openCurrent();
      await store.beginExplicitSignOut();
      await store.cancelExplicitSignOut();
      auth.currentSession = null;
      expect(store.localOwnerId, 'a');
    },
  );
  test(
    'direct offline sign-in attaches to its destination once and never another user',
    () async {
      final offline = await store.openCurrent();
      await offline
          .into(offline.coffeeBeans)
          .insert(
            CoffeeBeansCompanion.insert(
              beansUuid: 'test-bean',
              roaster: 'R',
              name: 'Bag',
              origin: 'O',
              versionVector: '{}',
            ),
          );
      await store.prepareOfflineSignIn(offline.accountScope!.partitionId);
      auth.currentSession = _session('a');
      await Future.wait([
        store.completeOfflineSignIn('a'),
        store.openCurrent(),
      ]);
      final destination = await store.openCurrent();
      expect(
        await destination.select(destination.coffeeBeans).get(),
        hasLength(1),
      );
      auth.currentSession = _session('b');
      final other = await store.openCurrent();
      expect(await other.select(other.coffeeBeans).get(), isEmpty);
    },
  );
  test(
    'a restored unrelated session cannot adopt offline data after a cancelled sign-in',
    () async {
      final offline = await store.openCurrent();
      await offline
          .into(offline.coffeeBeans)
          .insert(
            CoffeeBeansCompanion.insert(
              beansUuid: 'retained',
              roaster: 'R',
              name: 'Bag',
              origin: 'O',
              versionVector: '{}',
            ),
          );
      await store.prepareOfflineSignIn(offline.accountScope!.partitionId);
      await store.cancelOfflineSignIn(offline.accountScope!.partitionId);
      auth.currentSession = _session('b');
      final other = await store.openCurrent();
      expect(await other.select(other.coffeeBeans).get(), isEmpty);
      expect(await offline.select(offline.coffeeBeans).get(), hasLength(1));
    },
  );
}

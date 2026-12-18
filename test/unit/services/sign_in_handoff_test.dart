// Unit tests for the sign-in handoff (audit finding S01-01).
//
// The handoff is the interval between beginSignInHandoff() and
// endSignInHandoff(). AuthenticationService opens it around the session call
// that turns an anonymous guest into an account and ends it once the guest
// copy has settled. openCurrent() lets the account's mount wait for that
// interval instead of reading the library mid-copy.
// sign_in_partition_handoff_test.dart drives the whole sign-in; these pin the
// store's side.
//
// The waits run under package:fake_async: the bound is elapsed, never slept.
// Partitions are opened before the fake time starts, and a mount started
// under it is read there too: a future of that zone only completes while its
// microtasks are flushed.
import 'dart:async';

import 'package:coffee_timer/config/network_timeouts.dart';
import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/account_data_store.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Auth extends Fake implements GoTrueClient {
  @override
  Session? currentSession;
}

Session _session(String id, {bool anonymous = false}) => Session(
  accessToken: 'test-token',
  tokenType: 'bearer',
  user: User(
    id: id,
    aud: 'authenticated',
    createdAt: '',
    appMetadata: {'provider': anonymous ? 'anonymous' : 'email'},
    userMetadata: {},
    isAnonymous: anonymous,
  ),
);

Future<void> _addBag(AppDatabase db, String uuid) => db
    .into(db.coffeeBeans)
    .insert(
      CoffeeBeansCompanion.insert(
        beansUuid: uuid,
        roaster: 'R',
        name: 'Bag',
        origin: 'O',
        versionVector: '{}',
      ),
    );

/// One openCurrent() call, started and read under the same fake-time zone.
class _Mount {
  AppDatabase? opened;

  void start(AccountDataStore store) {
    unawaited(store.openCurrent().then((database) => opened = database));
  }
}

/// Ends the handoff under [async] and lets the mount it held continue.
void _endHandoff(FakeAsync async, void Function() release) {
  async.run((_) => release());
  async.flushMicrotasks();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SharedPreferences prefs;
  late _Auth auth;
  late AccountDataStore store;
  late void Function() release;
  late List<AppDatabase> databases;
  late List<AccountDatabaseScope> scopes;
  late List<http.Request> requests;

  setUp(() async {
    // Opening a library also checks for reminders from a previous owner.
    // Model the OS queue so the handoff does not need a native plugin.
    LocalNotificationSchedulerService.testMode = true;
    LocalNotificationSchedulerService.resetTestState();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    auth = _Auth();
    requests = [];
    databases = [];
    scopes = [];
    store = AccountDataStore(
      auth: auth,
      prefs: prefs,
      supabaseUrl: 'https://project.example',
      supabaseKey: 'fixture',
      databaseFactory: (scope) {
        scopes.add(scope);
        final partition = AccountDatabaseScope(
          userId: scope.userId,
          partitionId: scope.partitionId,
          supabaseUrl: 'https://project.example',
          supabaseKey: 'fixture',
          currentSession: () => auth.currentSession,
          httpClient: MockClient((request) async {
            requests.add(request);
            return http.Response(
              '[]',
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        );
        scopes.add(partition);
        final db = AppDatabase(
          NativeDatabase.memory(),
          accountScope: partition,
        );
        databases.add(db);
        return db;
      },
    );
  });

  tearDown(() async {
    LocalNotificationSchedulerService.testMode = false;
    LocalNotificationSchedulerService.resetTestState();
    for (final db in databases) {
      await db.close();
    }
    for (final scope in scopes) {
      await scope.client.dispose();
    }
  });

  test(
    'openCurrent() waits for an open sign-in handoff, then opens the account',
    () async {
      auth.currentSession = _session('guest', anonymous: true);
      final guest = await store.openCurrent();
      final destination = store.openAccount('registered');
      final async = FakeAsync();
      final mount = _Mount();
      async.run((_) {
        release = store.beginSignInHandoff();
        auth.currentSession = _session('registered');
        mount.start(store);
      });
      async.flushMicrotasks();
      // Well inside the bound: only the handoff's end can release the mount.
      async.elapse(const Duration(seconds: 5));
      async.flushMicrotasks();
      expect(mount.opened, isNull, reason: 'the handoff is still open');

      _endHandoff(async, release);
      expect(mount.opened, same(destination));
      expect(guest.accountScope?.userId, 'guest');
      expect(async.pendingTimers, isEmpty);
    },
  );

  test('no wait for an anonymous session or for the same user id', () {
    final async = FakeAsync();
    store.openAccount('fresh-guest');
    final destination = store.openAccount('registered');

    // An anonymous sign-in binds its partition before the mount by startup.
    final guest = _Mount();
    async.run((_) {
      auth.currentSession = null;
      release = store.beginSignInHandoff();
      auth.currentSession = _session('fresh-guest', anonymous: true);
      guest.start(store);
    });
    async.flushMicrotasks();
    expect(guest.opened?.accountScope?.userId, 'fresh-guest');
    expect(async.pendingTimers, isEmpty, reason: 'no bound was armed');

    release();
    // An email change also emits signedIn, for the same user.
    final unchanged = _Mount();
    async.run((_) {
      auth.currentSession = _session('registered');
      release = store.beginSignInHandoff();
      unchanged.start(store);
    });
    async.flushMicrotasks();
    expect(unchanged.opened, same(destination));
    expect(async.pendingTimers, isEmpty);
    release();
  });

  test(
    'a handoff that never settles releases the mount after the bound, with a warning',
    () async {
      final destination = store.openAccount('registered');
      final async = FakeAsync();
      final warnings = <String>[];
      final pending = LocalNotificationSchedulerService.testScheduled;
      pending.addAll([
        (id: 1003, payload: '/recipes/v60/usr-private?t=second_brew'),
        (id: 42, payload: 'timer'),
      ]);
      final records = Logger.root.onRecord.listen((record) {
        if (record.level == Level.WARNING) warnings.add(record.message);
      });
      final mount = _Mount();
      async.run((_) {
        auth.currentSession = _session('guest', anonymous: true);
        release = store.beginSignInHandoff();
        auth.currentSession = _session('registered');
        mount.start(store);
      });
      async.flushMicrotasks();
      expect(mount.opened, isNull);

      async.elapse(NetworkTimeouts.smallSync - const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(mount.opened, isNull, reason: 'still inside the bound');
      expect(pending.map((alarm) => alarm.id), [42]);
      expect(warnings, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(mount.opened, same(destination));
      // AppLogger prefixes each message with a timestamp and a hash.
      expect(
        warnings.single,
        contains('sign-in handoff did not settle in time'),
      );
      expect(async.pendingTimers, isEmpty);
      await records.cancel();
    },
  );

  test(
    'while a handoff is open the previous partition refuses the new session, and neither partition gains rows',
    () async {
      auth.currentSession = _session('guest', anonymous: true);
      final guest = await store.openCurrent();
      await _addBag(guest, 'guest-bag');
      final destination = store.openAccount('registered');
      final async = FakeAsync();
      final mount = _Mount();
      async.run((_) {
        release = store.beginSignInHandoff();
        auth.currentSession = _session('registered');
        mount.start(store);
      });
      async.flushMicrotasks();
      expect(mount.opened, isNull);

      // account_database_scope.dart: the guest's client cannot obtain the new
      // user's token, so nothing reaches the cloud as the new account through
      // it.
      await expectLater(
        guest.accountScope!.client.from('user_stats').select(),
        throwsA(isA<StateError>()),
      );
      expect(requests, isEmpty);
      expect(await destination.select(destination.coffeeBeans).get(), isEmpty);
      expect(await guest.select(guest.coffeeBeans).get(), hasLength(1));

      // The wait copies nothing itself: migrateVerifiedGuest does, after proof.
      _endHandoff(async, release);
      expect(mount.opened, same(destination));
      expect(await destination.select(destination.coffeeBeans).get(), isEmpty);
      expect(requests, isEmpty);
    },
  );

  test(
    'explicit sign-out expires queued and departing-session notices',
    () async {
      auth.currentSession = _session('alice');
      store.postLibraryNotice('alice', 'signed in');
      store.postLibraryNotice('bob', 'pending');
      await store.beginExplicitSignOut();
      store.postLibraryNotice('alice', 'late');
      expect(store.drainLibraryNotices('alice'), isEmpty);
      expect(store.drainLibraryNotices('bob'), ['pending']);
    },
  );

  test(
    'notices are kept per owner and announced as they arrive; overlapping handoffs release only their own wait',
    () {
      var notifications = 0;
      store.addListener(() => notifications++);
      store.postLibraryNotice('alice', 'alice 1');
      store.postLibraryNotice('bob', 'bob 1');
      store.postLibraryNotice('alice', 'alice 2');
      expect(
        notifications,
        3,
        reason: 'a mounted tree is told as each arrives',
      );
      expect(store.drainLibraryNotices('bob'), ['bob 1']);
      expect(store.drainLibraryNotices('alice'), ['alice 1', 'alice 2']);
      expect(store.drainLibraryNotices('alice'), isEmpty, reason: 'drained');
      expect(store.drainLibraryNotices('carol'), isEmpty);

      final destination = store.openAccount('registered');
      final async = FakeAsync();
      final first = _Mount();
      final second = _Mount();
      async.run((_) {
        auth.currentSession = _session('guest', anonymous: true);
        release = store.beginSignInHandoff();
        auth.currentSession = _session('registered');
        first.start(store);
      });
      async.flushMicrotasks();
      expect(first.opened, isNull);

      // A second sign-in opens and cancels while the first is in progress.
      final releaseFirst = release;
      async.run((_) {
        auth.currentSession = _session('guest', anonymous: true);
        release = store.beginSignInHandoff();
        auth.currentSession = _session('registered');
        second.start(store);
      });
      async.flushMicrotasks();
      _endHandoff(async, release);
      expect(first.opened, isNull);
      expect(second.opened, isNull);
      _endHandoff(async, releaseFirst);
      expect(first.opened, same(destination));
      expect(second.opened, same(destination));
      expect(async.pendingTimers, isEmpty);
      // Nothing is open now.
      expect(() => release(), returnsNormally);
    },
  );
}

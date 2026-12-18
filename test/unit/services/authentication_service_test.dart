import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/auth/pending_web_sign_in.dart';
import 'package:coffee_timer/services/authentication_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime.utc(2026, 9, 29, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AnalyticsService.resetForTesting();
    await AnalyticsService.initialize(await SharedPreferences.getInstance());
  });

  tearDown(AnalyticsService.resetForTesting);

  List<Map<String, dynamic>> eventsNamed(String name) {
    return AnalyticsService.instance.bufferedEventsForTesting
        .where((event) => event['event_name'] == name)
        .toList();
  }

  PostSignInSteps steps({
    Future<void> Function(String, String)? transferLocalData,
    Future<void> Function(String, String)? migrate,
    Future<void> Function()? syncData,
    Future<void> Function()? registerFcmToken,
    Future<void> Function()? reconcileMilestones,
  }) {
    return PostSignInSteps(
      transferLocalData: transferLocalData ?? (_, _) async {},
      migrate: migrate ?? (_, _) async {},
      syncData: syncData ?? () async {},
      registerFcmToken: registerFcmToken ?? () async {},
      reconcileMilestones: reconcileMilestones ?? () async {},
    );
  }

  group('web guest transfer', () {
    late SharedPreferences prefs;
    final redirect = PendingWebSignIn(
      oldUserId: 'guest',
      previousSessionUserId: 'guest',
      oldAccessToken: 'guest-proof',
      source: 'settings',
      method: 'google',
      createdAtMs: now.millisecondsSinceEpoch,
    );

    setUp(() async {
      prefs = await SharedPreferences.getInstance();
      await redirect.save();
    });

    Future<WebGuestTransfer?> restart(
      String? owner, {
      Duration age = Duration.zero,
    }) async {
      await prefs.reload();
      return WebGuestTransfer.retryFor(prefs, owner, now.add(age));
    }

    Future<void> run(WebGuestTransfer transfer, PostSignInSteps actions) =>
        AuthenticationService.runPostSignIn(
          steps: actions,
          oldUserId: transfer.pending.oldUserId,
          newUserId: transfer.ownerId,
          source: transfer.pending.source,
          method: transfer.pending.method,
          webGuestTransfer: transfer,
          userCreatedAt: now,
          now: now,
        );

    test(
      'an interrupted callback cannot be claimed by the next account',
      () async {
        await WebGuestTransfer.claim(prefs, redirect, 'owner');
        expect(await PendingWebSignIn.load(), isNull);
        // Simulate process death just after persisting the owner, before the
        // original, unbound redirect could be removed.
        await redirect.save();
        expect(await restart('someone-else'), isNull);
        expect(await PendingWebSignIn.load(), isNull);
        expect(await restart(null), isNull);
        final retry = (await restart('owner'))!;
        expect(retry.isRetry, isTrue);
        expect(retry.pending.toJson(), redirect.toJson());
      },
    );

    test(
      'a different OAuth redirect cannot erase or inherit the proof',
      () async {
        await WebGuestTransfer.claim(prefs, redirect, 'owner');
        final next = PendingWebSignIn(
          oldUserId: null,
          oldAccessToken: null,
          previousSessionUserId: 'owner',
          source: 'hub',
          method: 'google',
          createdAtMs: now.millisecondsSinceEpoch + 1,
        );
        await next.save();
        expect(await restart('another-owner'), isNull);
        expect((await PendingWebSignIn.load())?.toJson(), next.toJson());
        await PendingWebSignIn.clear();
        expect((await restart('owner'))?.pending.oldAccessToken, 'guest-proof');
      },
    );

    test('retry never extends the original proof lifetime', () async {
      await WebGuestTransfer.claim(prefs, redirect, 'owner');
      expect(await restart('owner', age: PendingWebSignIn.ttl), isNotNull);
      final expired = PendingWebSignIn.ttl + const Duration(milliseconds: 1);
      expect(await restart('owner', age: expired), isNull);
      expect(
        await restart('owner'),
        isNull,
        reason: 'expired proof was removed',
      );
    });

    test('a completed first transfer needs no retry after a reload', () async {
      final first = await WebGuestTransfer.claim(prefs, redirect, 'owner');
      await run(first, steps());
      expect(first.showSignInSuccess, isTrue);
      expect(await PendingWebSignIn.load(), isNull);
      expect(await restart('owner'), isNull);
    });

    test('a stale callback cannot run migration for another owner', () async {
      final transfer = await WebGuestTransfer.claim(prefs, redirect, 'owner');
      var attempted = false;
      await expectLater(
        AuthenticationService.runPostSignIn(
          steps: steps(migrate: (_, _) async => attempted = true),
          oldUserId: redirect.oldUserId,
          newUserId: 'other',
          source: redirect.source,
          method: redirect.method,
          webGuestTransfer: transfer,
          userCreatedAt: now,
        ),
        throwsStateError,
      );
      expect(attempted, isFalse);
      expect(eventsNamed('sign_in_completed'), isEmpty);
      expect(await restart('owner'), isNotNull);
    });

    for (final failLocally in [false, true]) {
      test(
        'retries a failed ${failLocally ? 'local copy' : 'verification'} once for its owner',
        () async {
          final first = await WebGuestTransfer.claim(prefs, redirect, 'owner');
          var copies = 0;
          var syncs = 0;
          await run(
            first,
            steps(
              migrate: (_, _) async {
                if (!failLocally) throw StateError('verification interrupted');
              },
              transferLocalData: (_, _) async {
                copies++;
                throw StateError('copy interrupted');
              },
              syncData: () async => syncs++,
            ),
          );
          expect(first.completed, isFalse);
          expect(first.showSignInSuccess, isFalse);
          expect(syncs, 1, reason: 'the destination still syncs');
          expect(copies, failLocally ? 1 : 0);
          expect(await restart('another-owner'), isNull);
          final retry = (await restart('owner'))!;
          expect(retry.pending.oldAccessToken, 'guest-proof');
          expect(retry.pending.createdAtMs, redirect.createdAtMs);
          final order = <String>[];
          await run(
            retry,
            steps(
              migrate: (guest, owner) async {
                order.add('verify $guest for $owner');
                final response = failLocally
                    ? {'skipped': 'already_migrated'}
                    : {'oldUserDeleted': true};
                if (!AuthenticationService.isVerifiedGuestMigration(response)) {
                  throw StateError('not verified');
                }
              },
              transferLocalData: (guest, owner) async {
                order.add('copy $guest to $owner');
                if (await restart('owner') == null) {
                  throw StateError('proof lost before copy finished');
                }
              },
              syncData: () async => order.add('sync'),
            ),
          );
          expect(order, [
            'verify guest for owner',
            'copy guest to owner',
            'sync',
          ]);
          expect(retry.completed, isTrue);
          expect(retry.showSignInSuccess, isFalse);
          expect(await restart('owner'), isNull);
          expect(eventsNamed('sign_in_completed'), hasLength(1));
          expect(eventsNamed('sign_in_sync_failed').single['properties'], {
            'source': 'settings',
            'step': failLocally ? 'recipe_ids' : 'migration',
          });
        },
      );
    }
  });

  test('runs migration and post-sign-in steps in order', () async {
    final order = <String>[];

    await AuthenticationService.runPostSignIn(
      steps: steps(
        transferLocalData: (oldUserId, newUserId) async {
          expect((oldUserId, newUserId), ('anonymous', 'registered'));
          order.add('recipe_ids');
        },
        migrate: (oldUserId, newUserId) async {
          expect((oldUserId, newUserId), ('anonymous', 'registered'));
          order.add('migration');
        },
        syncData: () async {
          expect(eventsNamed('sign_in_completed'), hasLength(1));
          order
            ..add('completed_event')
            ..add('data_sync');
        },
        registerFcmToken: () async => order.add('fcm'),
        reconcileMilestones: () async => order.add('milestones'),
      ),
      oldUserId: 'anonymous',
      newUserId: 'registered',
      source: 'hub',
      method: 'email',
      userCreatedAt: now.subtract(const Duration(minutes: 1)),
      now: now,
    );

    expect(order, [
      'migration',
      'recipe_ids',
      'completed_event',
      'data_sync',
      'fcm',
      'milestones',
    ]);
  });

  for (final oldUserId in <String?>[null, 'registered']) {
    test('does not migrate when old user id is $oldUserId', () async {
      var updateCalled = false;
      var migrationCalled = false;

      await AuthenticationService.runPostSignIn(
        steps: steps(
          transferLocalData: (_, _) async => updateCalled = true,
          migrate: (_, _) async => migrationCalled = true,
        ),
        oldUserId: oldUserId,
        newUserId: 'registered',
        source: 'unknown',
        method: 'google',
        userCreatedAt: now.subtract(const Duration(days: 1)),
        now: now,
      );

      expect(updateCalled, isFalse);
      expect(migrationCalled, isFalse);
      expect(
        eventsNamed('sign_in_completed').single['properties'],
        containsPair('migrated', false),
      );
    });
  }

  test(
    'migration failure preserves the guest partition and still syncs the destination',
    () async {
      var dataSynced = false;
      var localTransferAttempted = false;

      await AuthenticationService.runPostSignIn(
        steps: steps(
          migrate: (_, _) async => throw StateError('migration failed'),
          transferLocalData: (_, _) async => localTransferAttempted = true,
          syncData: () async => dataSynced = true,
        ),
        oldUserId: 'anonymous',
        newUserId: 'registered',
        source: 'hub',
        method: 'apple',
        userCreatedAt: now,
        now: now,
      );

      expect(dataSynced, isTrue);
      expect(localTransferAttempted, isFalse);
      expect(eventsNamed('sign_in_sync_failed').single['properties'], {
        'source': 'hub',
        'step': 'migration',
      });
      expect(
        eventsNamed('sign_in_completed').single['properties'],
        containsPair('migrated', false),
      );
    },
  );

  test(
    'local transfer failure is tracked after the remote migration',
    () async {
      var migrationCalled = false;

      await AuthenticationService.runPostSignIn(
        steps: steps(
          transferLocalData: (_, _) async => throw StateError('rename failed'),
          migrate: (_, _) async => migrationCalled = true,
        ),
        oldUserId: 'anonymous',
        newUserId: 'registered',
        source: 'hub',
        method: 'email',
        userCreatedAt: now,
        now: now,
      );

      expect(migrationCalled, isTrue);
      expect(eventsNamed('sign_in_sync_failed').single['properties'], {
        'source': 'hub',
        'step': 'recipe_ids',
      });
      expect(
        eventsNamed('sign_in_completed').single['properties'],
        containsPair('migrated', true),
      );
    },
  );

  test('data-sync failure is tracked and does not throw', () async {
    var fcmRegistered = false;
    var milestonesReconciled = false;

    await AuthenticationService.runPostSignIn(
      steps: steps(
        syncData: () async => throw StateError('sync failed'),
        registerFcmToken: () async => fcmRegistered = true,
        reconcileMilestones: () async => milestonesReconciled = true,
      ),
      oldUserId: null,
      newUserId: 'registered',
      source: 'recipe_share',
      method: 'google',
      userCreatedAt: now,
      now: now,
    );

    expect(fcmRegistered, isTrue);
    expect(milestonesReconciled, isTrue);
    expect(eventsNamed('sign_in_sync_failed').single['properties'], {
      'source': 'recipe_share',
      'step': 'data_sync',
    });
  });

  test('FCM failure does not emit a sync-failed event', () async {
    var milestonesReconciled = false;

    await AuthenticationService.runPostSignIn(
      steps: steps(
        registerFcmToken: () async => throw StateError('FCM failed'),
        reconcileMilestones: () async => milestonesReconciled = true,
      ),
      oldUserId: null,
      newUserId: 'registered',
      source: 'hub',
      method: 'email',
      userCreatedAt: now,
      now: now,
    );

    expect(milestonesReconciled, isTrue);
    expect(eventsNamed('sign_in_sync_failed'), isEmpty);
  });

  test('completed event has only non-sensitive required properties', () async {
    await AuthenticationService.runPostSignIn(
      steps: steps(),
      oldUserId: null,
      newUserId: 'registered',
      source: 'hub',
      method: 'email',
      userCreatedAt: now.subtract(const Duration(minutes: 4)),
      now: now,
    );

    final properties =
        eventsNamed('sign_in_completed').single['properties']
            as Map<String, dynamic>;
    expect(properties, {
      'source': 'hub',
      'method': 'email',
      'is_new_account': true,
      'migrated': false,
    });
    expect(
      properties.values.whereType<String>(),
      everyElement(isNot(matches(RegExp(r'\S+@\S+\.\S+')))),
    );
  });
}

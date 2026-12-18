import 'dart:async';
import 'dart:ui';

import 'package:coffee_timer/database/account_database_scope.dart';
import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/recap/fig_reminders.dart';
import 'package:coffee_timer/recap/reset_reminders.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  // IDs already in the OS queue for user:first and user:second.
  const january = 0x26ec70e0;
  const otherJanuary = 0x26eb403b;
  const fig = 0x27000001;
  const reservation = 'notif_january_2027.$january.user:first';
  const otherReservation = 'notif_january_2027.$otherJanuary.user:second';
  const pending = 'wb.mail.pending';
  final otherMail = FigReminders.libraryScope(
    'account-dXNlcjpzZWNvbmQ=.sqlite',
  );
  late String mail;
  late AppDatabase db;
  late bool active;
  late List<int> cancelled;
  int? fail;

  setUp(() {
    active = true;
    fail = null;
    cancelled = [];
    final scope = AccountDatabaseScope(
      userId: 'first',
      partitionId: 'user:first',
      supabaseUrl: 'https://example.invalid',
      supabaseKey: 'mock',
      currentSession: () => null,
      localPartitionIsActive: () => active,
    );
    db = AppDatabase(NativeDatabase.memory(), accountScope: scope);
    mail = FigReminders.libraryScope(scope.databaseName);
    addTearDown(db.close);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'cancel');
      final id = defaultTargetPlatform == TargetPlatform.android
          ? (call.arguments as Map)['id'] as int
          : call.arguments as int;
      if (id == fail) throw PlatformException(code: 'cancel_failed');
      cancelled.add(id);
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });
  });

  test(
    'reset before notification setup clears only this library, twice',
    () async {
      final keep = <String, Object>{
        'notifications_master_enabled': true,
        'notif_active_library': 'user:first',
        'notif_brew_later_v1.user:first': 'brew',
        'wb.mail.last': 100,
        '$otherMail.alerts': true,
        '$otherMail.key': 'letter',
        otherReservation: '2027-01-20T08:00:00',
      };
      SharedPreferences.setMockInitialValues({
        ...keep,
        reservation: '2027-01-12T08:00:00',
        '$mail.alerts': true,
        '$mail.letter.first': 220,
        '$mail.previous.sent': true,
        '$mail.shown': 400,
        '$mail.key': 'letter',
        pending: ['$mail.letter', '900'],
      });
      await clearRecapReminders(db);
      expect(cancelled, unorderedEquals([january, fig]));
      await clearRecapReminders(db);
      expect(cancelled, unorderedEquals([january, fig, january]));
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect({for (final k in prefs.getKeys()) k: prefs.get(k)}, keep);
    },
  );

  test(
    'keeps another library’s pending Fig alert and removes orphan January alarm',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final otherPending = ['$otherMail.letter', '900'];
      SharedPreferences.setMockInitialValues({
        pending: otherPending,
        '$mail.key': 'letter',
      });
      await clearRecapReminders(db);
      expect(cancelled, [january]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(pending), otherPending);
      expect(prefs.containsKey('$mail.key'), isFalse);
    },
  );

  test(
    'reset waits for an in-flight January edit and rejects stale edits',
    () async {
      SharedPreferences.setMockInitialValues({});
      LocalNotificationSchedulerService.testMode = true;
      addTearDown(() {
        LocalNotificationSchedulerService.resetTestState();
        LocalNotificationSchedulerService.testMode = false;
      });
      final scheduler = LocalNotificationSchedulerService.instance;
      final labels = await AppLocalizations.delegate.load(const Locale('en'));
      final checking = Completer<void>();
      final proceed = Completer<bool>();
      final at = DateTime.now().add(const Duration(days: 1));
      final edit = scheduler.setJanuaryReminder(
        db,
        labels,
        at,
        isCurrent: () {
          checking.complete();
          return proceed.future;
        },
      );
      await checking.future;
      final reset = clearRecapReminders(db);
      await Future<void>.delayed(Duration.zero);
      expect(LocalNotificationSchedulerService.testCancelledIds, isEmpty);
      proceed.complete(true);
      expect(await edit, isTrue);
      await reset;
      expect(await scheduler.januaryReminder(db), isNull);
      expect(LocalNotificationSchedulerService.testScheduled, isEmpty);
      expect(
        await scheduler.setJanuaryReminder(
          db,
          labels,
          at,
          isCurrent: () async => false,
        ),
        isFalse,
      );
      expect(LocalNotificationSchedulerService.testScheduled, isEmpty);
      expect(LocalNotificationSchedulerService.testCancelledIds, [
        january,
        january,
      ]);
    },
  );

  for (final id in [january, fig]) {
    test(
      'native cancellation failure for $id is surfaced and retryable',
      () async {
        SharedPreferences.setMockInitialValues({
          reservation: '2027-01-12T08:00:00',
          pending: ['$mail.letter', '900'],
        });
        fail = id;
        await expectLater(
          clearRecapReminders(db),
          throwsA(isA<PlatformException>()),
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey(id == fig ? pending : reservation), isTrue);
        fail = null;
        await clearRecapReminders(db);
        expect(prefs.getKeys(), isEmpty);
        expect(cancelled, containsAll([january, fig]));
      },
    );
  }

  test('an inactive library cannot clear reminders', () async {
    SharedPreferences.setMockInitialValues({'$mail.alerts': true});
    active = false;
    await expectLater(clearRecapReminders(db), throwsStateError);
    expect(cancelled, isEmpty);
    expect(
      (await SharedPreferences.getInstance()).getBool('$mail.alerts'),
      isTrue,
    );
  });

  test(
    'a switch while queued behind mailbox work leaves the Fig alert alone',
    () async {
      SharedPreferences.setMockInitialValues({
        pending: ['$mail.letter', '900'],
        '$mail.alerts': true,
      });
      final release = Completer<void>();
      final queued = FigReminders.inOrder(() => release.future);
      final reset = clearRecapReminders(db);
      await Future<void>.delayed(Duration.zero);
      active = false;
      release.complete();
      await queued;
      await expectLater(reset, throwsStateError);
      expect(cancelled, isNot(contains(fig)));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(pending), isTrue);
      expect(prefs.getBool('$mail.alerts'), isTrue);
    },
  );
}

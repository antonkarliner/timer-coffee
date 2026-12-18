import 'dart:convert';

import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/models/coffee_beans_model.dart';
import 'package:coffee_timer/models/user_stat_model.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/auth/project_session_storage.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:coffee_timer/services/notification_settings_service.dart';
import 'package:coffee_timer/services/onboarding_service.dart';
import 'package:coffee_timer/utils/version_vector.dart';
import 'package:flutter/material.dart' show Locale, TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

UserStatsModel _makeStat({
  String uuid = 'stat-1',
  String recipeId = 'recipe-1',
  String brewingMethodId = 'method-1',
  DateTime? createdAt,
}) {
  return UserStatsModel(
    statUuid: uuid,
    recipeId: recipeId,
    coffeeAmount: 15.0,
    waterAmount: 250.0,
    sweetnessSliderPosition: 1,
    strengthSliderPosition: 2,
    brewingMethodId: brewingMethodId,
    createdAt: createdAt ?? DateTime.now(),
    isMarked: false,
    versionVector: VersionVector.initial('test').toString(),
    isDeleted: false,
  );
}

CoffeeBeansModel _makeBean({
  String uuid = 'bean-1',
  String name = 'Test Bean',
  DateTime? roastDate,
  bool isDeleted = false,
}) {
  return CoffeeBeansModel(
    beansUuid: uuid,
    roaster: 'Test Roaster',
    name: name,
    origin: 'Ethiopia',
    roastDate: roastDate,
    isDeleted: isDeleted,
    versionVector: VersionVector.initial('test').toString(),
  );
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

void main() {
  late AppDatabase db;
  late OnboardingService onboarding;
  late SharedPreferences prefs;

  // Runs the scheduler with real DB / onboarding, but platform calls intercepted.
  Future<({bool secondBrewScheduled})> runScheduler({String locale = 'en'}) =>
      LocalNotificationSchedulerService.instance.rescheduleAll(
        database: db,
        onboarding: onboarding,
        locale: locale,
      );

  // Convenience accessors into the captured call list.
  bool scheduled(int id) =>
      LocalNotificationSchedulerService.testScheduled.any((c) => c.id == id);

  String? payloadOf(int id) =>
      LocalNotificationSchedulerService.testScheduled
          .firstWhere((c) => c.id == id,
              orElse: () => (id: id, payload: null))
          .payload;

  // Counts buffered `notification_scheduled` analytics events for a given
  // `notification_type`. Other schedulers (bean_review_nudge,
  // roaster_contribution_nudge) and `notification_setting_toggled` land in
  // the same buffer, so every assertion must filter on both the event name
  // and the notification_type — never on total buffer length.
  int scheduledCountFor(String notificationType) {
    return AnalyticsService.instance.bufferedEventsForTesting
        .where((e) =>
            e['event_name'] == 'notification_scheduled' &&
            (e['properties'] as Map?)?['notification_type'] ==
                notificationType)
        .length;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    AnalyticsService.resetForTesting();
    await AnalyticsService.initialize(prefs);
    await NotificationSettingsService.instance.init();
    db = openTestDatabase();
    onboarding = OnboardingService(prefs);
    LocalNotificationSchedulerService.testMode = true;
    LocalNotificationSchedulerService.resetTestState();
  });

  tearDown(() async {
    LocalNotificationSchedulerService.testMode = false;
    LocalNotificationSchedulerService.resetTestState();
    await db.close();
    AnalyticsService.resetForTesting();
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Brew reminders (IDs 1001, 1002)
  // ─────────────────────────────────────────────────────────────────────────

  group('brew reminders', () {
    const pendingKey = 'notif_brew_reminder_pending_v1';
    const lastFiredKey = 'notif_brew_reminder_last_fired_ms';
    const lastFiredAnchorKey = 'notif_brew_reminder_last_fired_anchor_ms';
    const legacyKey = 'notif_brew_reminder_last_scheduled';

    // Drift persists DateTimes at whole-second precision; keep seeded pending
    // anchors identical to the values fetched back from the database.
    DateTime brewNow() => DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000);

    DateTime fireAt(DateTime anchor, int days) {
      final day = anchor.add(Duration(days: days));
      return DateTime(day.year, day.month, day.day, 10);
    }

    Map<String, dynamic> pendingFor(
      DateTime anchor, {
      bool gentle = true,
      bool escalation = true,
    }) => {
      'a': anchor.millisecondsSinceEpoch,
      'g': gentle ? fireAt(anchor, 5).millisecondsSinceEpoch : null,
      'e': escalation ? fireAt(anchor, 10).millisecondsSinceEpoch : null,
    };

    Map<String, dynamic> readPending() =>
        jsonDecode(prefs.getString(pendingKey)!) as Map<String, dynamic>;

    test('re-arms both reminders on consecutive reschedules', () async {
      final anchor = brewNow().subtract(const Duration(days: 3));
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
      for (var run = 0; run < 2; run++) {
        // _cancelAll bypasses most platform cancellations in test mode.
        // Clear captured calls so a previous run cannot hide missing re-arming.
        LocalNotificationSchedulerService.testScheduled.clear();
        await runScheduler();
        expect(scheduled(1001), isTrue);
        expect(scheduled(1002), isTrue);
        expect(readPending(), pendingFor(anchor));
        expect(prefs.containsKey(lastFiredKey), isFalse);
        expect(prefs.containsKey(lastFiredAnchorKey), isFalse);
      }
    });

    test('removes recent legacy stamp without blocking reminders', () async {
      await prefs.setInt(legacyKey, brewNow().millisecondsSinceEpoch);
      final anchor = brewNow().subtract(const Duration(days: 3));
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
      await runScheduler();

      expect(scheduled(1001), isTrue);
      expect(scheduled(1002), isTrue);
      expect(readPending(), pendingFor(anchor));
      expect(prefs.containsKey(legacyKey), isFalse);
    });

    test(
      'records elapsed gentle and re-arms escalation for the same anchor',
      () async {
        final anchor = brewNow().subtract(const Duration(days: 7));
        await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
        await prefs.setString(pendingKey, jsonEncode(pendingFor(anchor)));
        await runScheduler();

        expect(scheduled(1001), isFalse);
        expect(scheduled(1002), isTrue);
        expect(
          prefs.getInt(lastFiredKey),
          fireAt(anchor, 5).millisecondsSinceEpoch,
        );
        expect(prefs.getInt(lastFiredAnchorKey), anchor.millisecondsSinceEpoch);
        expect(readPending(), pendingFor(anchor, gentle: false));
      },
    );

    test(
      'old anchor delivery blocks both new reminders inside cooldown',
      () async {
        final now = brewNow();
        final oldAnchor = now.subtract(const Duration(days: 7));
        final anchor = now.subtract(const Duration(days: 3));
        await prefs.setString(
          pendingKey,
          jsonEncode(pendingFor(oldAnchor, escalation: false)),
        );
        await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
        await runScheduler();

        expect(scheduled(1001), isFalse);
        expect(scheduled(1002), isFalse);
        expect(
          prefs.getInt(lastFiredKey),
          fireAt(oldAnchor, 5).millisecondsSinceEpoch,
        );
        expect(
          prefs.getInt(lastFiredAnchorKey),
          oldAnchor.millisecondsSinceEpoch,
        );
        expect(prefs.containsKey(pendingKey), isFalse);
      },
    );

    test('evaluates cooldown separately for gentle and escalation', () async {
      final now = brewNow();
      final oldAnchor = now.subtract(const Duration(days: 15));
      final anchor = now.subtract(const Duration(days: 3));
      await prefs.setString(
        pendingKey,
        jsonEncode(pendingFor(oldAnchor, escalation: false)),
      );
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
      await runScheduler();

      expect(scheduled(1001), isFalse);
      expect(scheduled(1002), isTrue);
      expect(readPending(), pendingFor(anchor, gentle: false));
    });

    test('allows a gentle fire time exactly at the 14-day cooldown boundary',
        () async {
      final anchor = brewNow().subtract(const Duration(days: 3));
      final lastFired = fireAt(anchor, 5).subtract(const Duration(days: 14));
      await prefs.setInt(lastFiredKey, lastFired.millisecondsSinceEpoch);
      await prefs.setInt(lastFiredAnchorKey,
          anchor.subtract(const Duration(days: 20)).millisecondsSinceEpoch);
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
      await runScheduler();

      expect(scheduled(1001), isTrue);
      expect(scheduled(1002), isTrue);
      expect(readPending(), pendingFor(anchor));
    });

    test('arms both when last delivery was more than 14 days ago', () async {
      final now = brewNow();
      final anchor = now.subtract(const Duration(days: 3));
      await prefs.setInt(
        lastFiredKey,
        now.subtract(const Duration(days: 20)).millisecondsSinceEpoch,
      );
      await prefs.setInt(
        lastFiredAnchorKey,
        now.subtract(const Duration(days: 25)).millisecondsSinceEpoch,
      );
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
      await runScheduler();

      expect(scheduled(1001), isTrue);
      expect(scheduled(1002), isTrue);
      expect(readPending(), pendingFor(anchor));
    });

    test(
      'new brew replaces undelivered reminders without starting cooldown',
      () async {
        final now = brewNow();
        final dayZero = now.subtract(const Duration(days: 3));
        await db.userStatsDao.insertUserStat(
          _makeStat(uuid: 'day-0', createdAt: dayZero),
        );
        await runScheduler();
        expect(readPending(), pendingFor(dayZero));
        expect(scheduled(1001), isTrue);
        expect(scheduled(1002), isTrue);

        await db.userStatsDao.insertUserStat(
          _makeStat(uuid: 'day-3', createdAt: now),
        );
        LocalNotificationSchedulerService.testScheduled.clear();
        await runScheduler();

        expect(scheduled(1001), isTrue);
        expect(scheduled(1002), isTrue);
        expect(readPending(), pendingFor(now));
        expect(prefs.containsKey(lastFiredKey), isFalse);
      },
    );

    test(
      'no brews clears pending after recording the latest elapsed delivery',
      () async {
        final anchor = brewNow().subtract(const Duration(days: 12));
        await prefs.setString(pendingKey, jsonEncode(pendingFor(anchor)));
        await runScheduler();

        expect(scheduled(1001), isFalse);
        expect(scheduled(1002), isFalse);
        expect(prefs.containsKey(pendingKey), isFalse);
        expect(
          prefs.getInt(lastFiredKey),
          fireAt(anchor, 10).millisecondsSinceEpoch,
        );
        expect(prefs.getInt(lastFiredAnchorKey), anchor.millisecondsSinceEpoch);
      },
    );

    for (final malformed in [
      '{broken',
      '[]',
      '{"a":"invalid","g":0}',
      '{"a":1,"g":0,"e":"invalid"}',
    ]) {
      test('ignores malformed pending record: $malformed', () async {
        final anchor = brewNow().subtract(const Duration(days: 3));
        await prefs.setString(pendingKey, malformed);
        await db.userStatsDao.insertUserStat(_makeStat(createdAt: anchor));
        await expectLater(runScheduler(), completes);

        expect(scheduled(1001), isTrue);
        expect(scheduled(1002), isTrue);
        expect(readPending(), pendingFor(anchor));
        expect(prefs.containsKey(lastFiredKey), isFalse);
      });
    }

    test('does not schedule when no stats exist', () async {
      await runScheduler();

      expect(scheduled(1001), isFalse);
      expect(scheduled(1002), isFalse);
    });

    test('schedules both reminders when last brew was 3 days ago', () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      // gentle = now-3d+5d = +2d (future); escalation = now-3d+10d = +7d (future)
      expect(scheduled(1001), isTrue);
      expect(scheduled(1002), isTrue);
    });

    test('skips gentle reminder when brew was 7 days ago, keeps escalation',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 7))),
      );
      await runScheduler();

      // gentle = now-7d+5d = -2d (past → skipped)
      // escalation = now-7d+10d = +3d (future → scheduled)
      expect(scheduled(1001), isFalse);
      expect(scheduled(1002), isTrue);
    });

    test('skips both reminders when brew was 12 days ago', () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 12))),
      );
      await runScheduler();

      // gentle = -7d (past); escalation = -2d (past) → both skipped
      expect(scheduled(1001), isFalse);
      expect(scheduled(1002), isFalse);
    });

    test('brew reminder payloads are notif: scheme for analytics tracking',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(payloadOf(1001), equals('notif:brew_reminder'));
      expect(payloadOf(1002), equals('notif:brew_escalation'));
    });

    test('uses most recent brew date when multiple stats exist', () async {
      // Older brew 12 days ago — alone it would produce no reminders
      await db.userStatsDao.insertUserStat(
        _makeStat(
            uuid: 'old',
            createdAt: DateTime.now().subtract(const Duration(days: 12))),
      );
      // Recent brew 3 days ago — should produce both reminders
      await db.userStatsDao.insertUserStat(
        _makeStat(
            uuid: 'recent',
            createdAt: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(scheduled(1001), isTrue);
      expect(scheduled(1002), isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Feature discovery: beans (ID 1101)
  // ─────────────────────────────────────────────────────────────────────────

  group('feature discovery: beans', () {
    test('does not schedule when milestone already completed', () async {
      SharedPreferences.setMockInitialValues({
        'onboarding_milestone_add_beans': true,
      });
      prefs = await SharedPreferences.getInstance();
      onboarding = OnboardingService(prefs);
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 7))),
      );
      await runScheduler();

      expect(scheduled(1101), isFalse);
    });

    test('does not schedule when first brew is too recent (3 days ago)',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(scheduled(1101), isFalse);
    });

    test('schedules with /new_beans payload when milestone not done and brew 7+ days old',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 7))),
      );
      await runScheduler();

      expect(scheduled(1101), isTrue);
      expect(payloadOf(1101), equals('/new_beans'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Feature discovery: pulse (ID 1103)
  // ─────────────────────────────────────────────────────────────────────────

  group('feature discovery: pulse', () {
    test('does not schedule when milestone already completed', () async {
      SharedPreferences.setMockInitialValues({
        'onboarding_milestone_pulse': true,
      });
      prefs = await SharedPreferences.getInstance();
      onboarding = OnboardingService(prefs);
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 7))),
      );
      await runScheduler();

      expect(scheduled(1103), isFalse);
    });

    test('does not schedule when first brew is too recent (3 days ago)',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(scheduled(1103), isFalse);
    });

    test('schedules with /pulse payload when milestone not done and brew 7+ days old',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 7))),
      );
      await runScheduler();

      expect(scheduled(1103), isTrue);
      expect(payloadOf(1103), equals('/pulse'));
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Brew milestone celebration (ID 1501)
  // ─────────────────────────────────────────────────────────────────────────

  group('brew milestone celebration', () {
    Future<void> insertBrews(int count) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(_makeStat(uuid: 'stat-$i'));
      }
    }

    test('does not schedule when no brews exist', () async {
      await runScheduler();

      expect(scheduled(1501), isFalse);
    });

    test('does not schedule when brew count is below all thresholds (5 brews)',
        () async {
      await insertBrews(5);
      await runScheduler();

      expect(scheduled(1501), isFalse);
    });

    test('schedules at first threshold (10 brews) with /stats payload',
        () async {
      await insertBrews(10);
      await runScheduler();

      expect(scheduled(1501), isTrue);
      expect(payloadOf(1501), equals('/stats'));
    });

    test('does not schedule when milestone already celebrated', () async {
      await insertBrews(10);
      SharedPreferences.setMockInitialValues({
        'notif_last_celebrated_milestone': 10,
      });
      // rescheduleAll reads a fresh SharedPreferences.getInstance() internally
      await runScheduler();

      expect(scheduled(1501), isFalse);
    });

    test('celebrates highest uncelebrated threshold when multiple are reached',
        () async {
      await insertBrews(50); // reaches 10, 25, 50
      SharedPreferences.setMockInitialValues({
        'notif_last_celebrated_milestone': 25,
      });
      await runScheduler();

      expect(scheduled(1501), isTrue);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('notif_last_celebrated_milestone'), 50);
    });

    test('persists celebrated milestone to prefs after scheduling', () async {
      await insertBrews(25);
      await runScheduler();

      final p = await SharedPreferences.getInstance();
      expect(p.getInt('notif_last_celebrated_milestone'), 25);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Recipe exploration nudge (ID 1701)
  // ─────────────────────────────────────────────────────────────────────────

  group('recipe exploration nudge', () {
    final oldEnough = DateTime.now().subtract(const Duration(days: 10));

    test('does not schedule when already shown (once-ever prefs key set)',
        () async {
      SharedPreferences.setMockInitialValues({
        'notif_recipe_explore_shown': true,
      });
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: oldEnough));
      await runScheduler();

      expect(scheduled(1701), isFalse);
    });

    test('does not schedule when first brew is too recent (5 days ago)',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now().subtract(const Duration(days: 5))),
      );
      await runScheduler();

      expect(scheduled(1701), isFalse);
    });

    test('does not schedule when user has 3+ distinct brewed recipes',
        () async {
      await db.userStatsDao.insertUserStat(
          _makeStat(uuid: 'a', recipeId: 'r1', createdAt: oldEnough));
      await db.userStatsDao.insertUserStat(
          _makeStat(uuid: 'b', recipeId: 'r2'));
      await db.userStatsDao.insertUserStat(
          _makeStat(uuid: 'c', recipeId: 'r3'));
      await runScheduler();

      expect(scheduled(1701), isFalse);
    });

    test('does not schedule when no untried recipes exist in DB', () async {
      // In-memory DB has no recipes seeded → fetchRecipesForBrewingMethod
      // returns [] → targetRecipeId stays null → no notification.
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: oldEnough));
      await runScheduler();

      expect(scheduled(1701), isFalse);
    });

    test('schedules with /recipes payload when an untried recipe exists',
        () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(
          uuid: 'stat-1',
          recipeId: 'recipe-1',
          brewingMethodId: 'method-1',
          createdAt: oldEnough,
        ),
      );
      // Seed an untried recipe in the same method (FK constraints disabled).
      await db.recipesDao.insertOrUpdateRecipe(
        RecipesCompanion.insert(
          id: 'recipe-2',
          brewingMethodId: 'method-1',
          coffeeAmount: 15.0,
          waterAmount: 250.0,
          waterTemp: 93.0,
          brewTime: 240,
        ),
      );
      await runScheduler();

      expect(scheduled(1701), isTrue);
      expect(payloadOf(1701), equals('/recipes/method-1/recipe-2'));
    });

    test('marks once-ever prefs key after scheduling', () async {
      await db.userStatsDao.insertUserStat(
        _makeStat(
          uuid: 'stat-1',
          recipeId: 'recipe-1',
          brewingMethodId: 'method-1',
          createdAt: oldEnough,
        ),
      );
      await db.recipesDao.insertOrUpdateRecipe(
        RecipesCompanion.insert(
          id: 'recipe-2',
          brewingMethodId: 'method-1',
          coffeeAmount: 15.0,
          waterAmount: 250.0,
          waterTemp: 93.0,
          brewTime: 240,
        ),
      );
      await runScheduler();

      final p = await SharedPreferences.getInstance();
      expect(p.getBool('notif_recipe_explore_shown'), isTrue);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Morning reminder (ID 1201)
  // ─────────────────────────────────────────────────────────────────────────

  group('morning reminder', () {
    test('does not schedule when setting is disabled (default off)', () async {
      await runScheduler();

      expect(scheduled(1201), isFalse);
    });

    test('schedules with notif:morning_reminder payload when enabled',
        () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await runScheduler();

      expect(scheduled(1201), isTrue);
      expect(payloadOf(1201), equals('notif:morning_reminder'));
    });

    test(
        'enabling emits exactly one notification_scheduled event for morning_reminder',
        () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await runScheduler();

      expect(scheduledCountFor('morning_reminder'), 1);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('notif_morning_last_tracked_ms'), isNotNull);
    });

    test(
        'calling runScheduler twice in a row does not duplicate the event (dedupe)',
        () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await runScheduler();
      await runScheduler();

      expect(scheduledCountFor('morning_reminder'), 1);
    });

    test('a changed reminder time re-emits and updates the persisted instant',
        () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await runScheduler();

      expect(scheduledCountFor('morning_reminder'), 1);
      final firstMs = (await SharedPreferences.getInstance())
          .getInt('notif_morning_last_tracked_ms');
      expect(firstMs, isNotNull);

      // Default reminder time is 08:30 — 20:15 cannot land on the same fire
      // instant, whether today's or tomorrow's target date is chosen.
      await NotificationSettingsService.instance
          .setMorningReminderTime(const TimeOfDay(hour: 20, minute: 15));
      await runScheduler();

      expect(scheduledCountFor('morning_reminder'), 2);
      final secondMs = (await SharedPreferences.getInstance())
          .getInt('notif_morning_last_tracked_ms');
      expect(secondMs, isNotNull);
      expect(secondMs, isNot(equals(firstMs)));
    });

    test('disabled setting (default off) emits no morning_reminder event',
        () async {
      await runScheduler();

      expect(scheduledCountFor('morning_reminder'), 0);
    });

    test('target is always tomorrow, even before today\'s reminder time', () {
      final early = DateTime(2026, 11, 3, 6, 0);
      final late = DateTime(2026, 11, 3, 22, 0);

      expect(LocalNotificationSchedulerService.morningReminderTarget(
              early, 8, 30),
          DateTime(2026, 11, 4, 8, 30));
      expect(LocalNotificationSchedulerService.morningReminderTarget(
              late, 8, 30),
          DateTime(2026, 11, 4, 8, 30));
      // Month rollover.
      expect(LocalNotificationSchedulerService.morningReminderTarget(
              DateTime(2026, 11, 30, 7, 0), 8, 30),
          DateTime(2026, 12, 1, 8, 30));
    });

    test('opening the app on the day of a pending reminder disarms it',
        () async {
      final now = DateTime.now();
      // Today's occurrence, still pending (end of day so it is in the future).
      final pendingToday =
          DateTime(now.year, now.month, now.day, 23, 59, 59, 999);
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
        'notif_morning_last_tracked_ms': pendingToday.millisecondsSinceEpoch,
      });
      await NotificationSettingsService.instance.init();
      await runScheduler();

      final cancelled = AnalyticsService.instance.bufferedEventsForTesting
          .where((e) =>
              e['event_name'] == 'notification_cancelled' &&
              (e['properties'] as Map?)?['notification_type'] ==
                  'morning_reminder')
          .toList();
      expect(cancelled, hasLength(1));
      expect((cancelled.single['properties'] as Map)['reason'], 'app_opened');

      final trackedMs = (await SharedPreferences.getInstance())
          .getInt('notif_morning_last_tracked_ms')!;
      final tracked = DateTime.fromMillisecondsSinceEpoch(trackedMs);
      expect(tracked.day, isNot(now.day));
      expect(tracked.isAfter(now), isTrue);
      expect(scheduled(1201), isTrue);
    });

    test('resume re-arms only the morning reminder', () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await LocalNotificationSchedulerService.instance
          .rescheduleMorningReminderOnResume(locale: 'en');

      expect(LocalNotificationSchedulerService.testScheduled.map((c) => c.id),
          [1201]);
      expect(scheduledCountFor('morning_reminder'), 1);
    });

    test('resume with the setting off schedules nothing', () async {
      await LocalNotificationSchedulerService.instance
          .rescheduleMorningReminderOnResume(locale: 'en');

      expect(LocalNotificationSchedulerService.testScheduled, isEmpty);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Weekly reminder (ID 1301)
  // ─────────────────────────────────────────────────────────────────────────

  test(
    'master-off cancels every January slot and preserves brewing timers',
    () async {
      final scheduler = LocalNotificationSchedulerService.instance;
      await NotificationSettingsService.instance.setMasterEnabled(true);
      await NotificationSettingsService.instance.setWeeklySummaryEnabled(true);
      final at = DateTime(DateTime.now().year + 1, 1, 19, 14, 30);
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(await scheduler.setJanuaryReminder(db, l10n, at), isTrue);
      await runScheduler();
      expect(scheduled(1301), isTrue);
      expect(scheduled(0x26000000), isTrue);
      LocalNotificationSchedulerService.testScheduled.addAll([
        (id: 0x26ffffff, payload: null),
        (id: 42, payload: 'timer'),
      ]);
      await NotificationSettingsService.instance.setMasterEnabled(false);
      await scheduler.cancelEngagementReminders();
      await runScheduler();
      await scheduler.rescheduleMorningReminderOnResume(locale: 'en');
      expect(LocalNotificationSchedulerService.testScheduled.single.id, 42);
      expect(
        await NotificationSettingsService.instance.isWeeklySummaryEnabled(),
        isTrue,
      );
      await NotificationSettingsService.instance.setMasterEnabled(true);
      await runScheduler();
      expect(scheduled(1301), isTrue);
      expect(scheduled(0x26000000), isTrue);
      expect(scheduled(0x26ffffff), isFalse);
      expect(await scheduler.januaryReminder(db), at);
      LocalNotificationSchedulerService.testScheduled.clear();
      await scheduler.rescheduleMorningReminderOnResume(locale: 'en');
      expect(scheduled(0x26000000), isTrue);
      await scheduler.setJanuaryReminder(db, l10n, null);
      await runScheduler();
      expect(scheduled(0x26000000), isFalse);
    },
  );

  test('an upgrade never adopts device-wide private reminder titles', () async {
    final ms = DateTime.now()
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch;
    await prefs.setString(
      'notif_brew_later_v1',
      jsonEncode({
        'recipeId': 'private',
        'methodId': 'v60',
        'recipeName': 'Private',
        'fireAtMs': ms,
      }),
    );
    await prefs.setString(
      'notif_roaster_contrib_scheduled_v1',
      jsonEncode({
        'old': {'roaster': 'Private', 'beanUuid': 'old', 'f': ms},
      }),
    );
    LocalNotificationSchedulerService.testScheduled.addAll([
      (id: 1901, payload: 'old'),
      (id: 1801, payload: 'old'),
    ]);
    await runScheduler();
    expect(scheduled(1901), isFalse);
    expect(scheduled(1801), isFalse);
    expect(prefs.containsKey('notif_brew_later_v1'), isFalse);
    expect(prefs.containsKey('notif_roaster_contrib_scheduled_v1'), isFalse);
  });

  group('legacy one-shot reminders', () {
    const brewKey = 'notif_brew_later_v1';
    const roasterKey = 'notif_roaster_contrib_scheduled_v1';
    const brewPayload = '/recipes/v60/usr-a-private?t=brew_later';
    const beanPayload = '/beans/private-bag?t=roaster_contribution';
    final scheduler = LocalNotificationSchedulerService.instance;
    final pending = LocalNotificationSchedulerService.testScheduled;

    Future<void> seed({
      bool? master = true,
      String source = 'recipe_detail',
      Duration delay = const Duration(hours: 2),
    }) async {
      if (master != null) await prefs.setBool(KEY_MASTER_ENABLED, master);
      final now = DateTime.now();
      await prefs.setString(
        brewKey,
        jsonEncode({
          'recipeId': 'usr-a-private',
          'methodId': 'v60',
          'recipeName': 'Private recipe',
          'setAtMs': now.millisecondsSinceEpoch,
          'fireAtMs': now.add(delay).millisecondsSinceEpoch,
          'source': source,
        }),
      );
      await prefs.setString(
        roasterKey,
        jsonEncode({
          'cluster-a': {
            'beanUuid': 'private-bag',
            'roaster': 'Private roaster',
            'f': DateTime(now.year, now.month, now.day + 1, 10)
                .millisecondsSinceEpoch,
          },
        }),
      );
      pending.addAll([
        (id: 1901, payload: brewPayload),
        (id: 1801, payload: beanPayload),
      ]);
    }

    void expectScrubbed() {
      expect(prefs.containsKey(brewKey), isFalse);
      expect(prefs.containsKey(roasterKey), isFalse);
      for (final key in prefs.getKeys().where((k) => k.startsWith('notif_'))) {
        expect('$key ${prefs.get(key)}', isNot(contains('Private')));
        expect('$key ${prefs.get(key)}', isNot(contains('usr-a-private')));
        expect('$key ${prefs.get(key)}', isNot(contains('private-bag')));
      }
      expect(pending.map((p) => p.payload), isNot(contains(brewPayload)));
      expect(pending.map((p) => p.payload), isNot(contains(beanPayload)));
    }

    for (final master in [false, null]) {
      test('master $master prevents recovery even after re-enabling', () async {
        await seed(master: master);
        await scheduler.releaseInactiveLibrary(prefs, 'b');
        expectScrubbed();
        expect(pending, isEmpty);
        await prefs.setBool(KEY_MASTER_ENABLED, true);
        await runScheduler();
        expect(pending, isEmpty);
      });
    }

    test('a stale preference cannot revive a missing or different alarm',
        () async {
      await seed();
      pending
        ..clear()
        ..add((id: 1901, payload: '/recipes/v60/other?t=brew_later'));
      await runScheduler();
      expectScrubbed();
      expect(pending, isEmpty);
    });

    test('orphaned slots are cancelled before opening the next library',
        () async {
      pending.addAll([
        (id: 1003, payload: '/recipes/v60/usr-a-private?t=second_brew'),
        (id: 1401, payload: '/beans/private-bag'),
        (id: 1601, payload: '/beans/private-bag?focus=review'),
        (id: 1610, payload: '/beans/another-private-bag?focus=review'),
        (id: 1901, payload: brewPayload),
        (id: 1810, payload: beanPayload),
        (id: 42, payload: 'timer'),
      ]);
      await scheduler.releaseInactiveLibrary(prefs, 'b');
      expect(pending.single, (id: 42, payload: 'timer'));
    });

    test('only the exact unclaimed offline partition retains its alarms',
        () async {
      await prefs.setString('accountDataGuestPartition', 'offline:a');
      await prefs.setString('notif_active_library', 'offline:a');
      pending.addAll([
        (id: 1401, payload: '/beans/private-bag'),
        (id: 42, payload: 'timer'),
      ]);
      await scheduler.releaseInactiveLibrary(prefs, null);
      expect(scheduled(1401), isTrue);
      await prefs.setString('accountDataGuestPartition', 'offline:b');
      await scheduler.releaseInactiveLibrary(prefs, null);
      expect(pending.single, (id: 42, payload: 'timer'));
      expect(prefs.containsKey('notif_active_library'), isFalse);

      await prefs.setString('notif_active_library', 'offline:b');
      await prefs.setString('accountDataGuestHandoff.user', 'offline:b');
      pending.add((id: 1901, payload: brewPayload));
      await scheduler.releaseInactiveLibrary(prefs, null);
      expect(pending.single, (id: 42, payload: 'timer'));
      expect(prefs.containsKey('notif_active_library'), isFalse);
    });

    test('a missing offline selection cannot retain an older guest alarm',
        () async {
      await prefs.setString('notif_active_library', 'offline:departed');
      pending.add((id: 1601, payload: '/beans/private-bag?focus=review'));
      await scheduler.releaseInactiveLibrary(prefs, null);
      expect(pending, isEmpty);
      expect(prefs.containsKey('notif_active_library'), isFalse);
    });

    test('malformed records do not interrupt startup or keep private alarms',
        () async {
      await seed();
      await prefs.setInt(brewKey, 123);
      await prefs.setString(roasterKey, '{"cluster-a":"Private roaster"}');
      await scheduler.releaseInactiveLibrary(prefs, 'b');
      expectScrubbed();
      expect(pending, isEmpty);
      await runScheduler();
      expect(pending, isEmpty);
    });

    test('a matching bag UUID and name cannot establish reminder ownership',
        () async {
      await seed();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'private-bag').copyWith(roaster: 'Private roaster'),
      );
      await scheduler.releaseInactiveLibrary(prefs, 'a');
      await runScheduler();
      expectScrubbed();
      expect(await scheduler.pendingBrewLater(database: db), isNull);
      expect(prefs.containsKey('$brewKey.local'), isFalse);
      expect(prefs.containsKey('$roasterKey.local'), isFalse);
      expect(scheduledCountFor('brew_later'), 0);
      expect(scheduledCountFor('roaster_contribution_nudge'), 0);
    });

    test('a retained library keeps its own slots even after a restart',
        () async {
      await prefs.setString('notif_active_library', 'user:b');
      pending.addAll([
        (id: 1003, payload: '/recipes/v60/b?t=second_brew'),
        (id: 1401, payload: '/beans/b'),
        (id: 1601, payload: '/beans/b?focus=review'),
        (id: 1901, payload: '/recipes/v60/b?t=brew_later'),
        (id: 1810, payload: '/beans/b?t=roaster_contribution'),
      ]);
      await scheduler.releaseInactiveLibrary(prefs, 'b');
      expect(pending, hasLength(5));
      expect(LocalNotificationSchedulerService.testCancelledIds, isEmpty);
    });

    test('scoped reminders take precedence over leftover legacy data',
        () async {
      await seed();
      await scheduler.setBrewLater(
        database: db,
        recipeId: 'scoped',
        methodId: 'v60',
        fireAt: DateTime.now().add(const Duration(hours: 1)),
        source: 'preparation',
        locale: 'en',
        recipeName: 'Scoped recipe',
      );
      await prefs.setString(
        '$roasterKey.local',
        jsonEncode({
          'cluster-b': {
            'beanUuid': 'scoped',
            'roaster': 'Scoped roaster',
            'f': DateTime.now()
                .add(const Duration(hours: 2))
                .millisecondsSinceEpoch,
          },
        }),
      );
      await runScheduler();
      expectScrubbed();
      expect(payloadOf(1901), '/recipes/v60/scoped?t=brew_later');
      expect(payloadOf(1801), '/beans/scoped?t=roaster_contribution');
      expect(pending, hasLength(2));
    });

    test('unknown sources and dismissed roasters stay cancelled', () async {
      await seed(source: 'quiet');
      await prefs.setStringList('roaster_contrib_resolved_v1', ['cluster-a']);
      await runScheduler();
      expectScrubbed();
      expect(pending, isEmpty);
    });

    for (final delay in [const Duration(hours: -1), const Duration(days: 30)]) {
      test('ignores a Brew later time outside its window ($delay)', () async {
        await seed(delay: delay);
        await prefs.remove(roasterKey);
        await runScheduler();
        expectScrubbed();
        expect(pending, isEmpty);
      });
    }

    test('an interrupted explicit sign-out retires both before restart',
        () async {
      await seed();
      await prefs.setString(ProjectSessionStorage.explicitSignOutKey, 'a');
      await scheduler.releaseInactiveLibrary(prefs, null);
      expectScrubbed();
      expect(pending, isEmpty);
      await prefs.remove(ProjectSessionStorage.explicitSignOutKey);
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();
      expect(pending, isEmpty);
    });

    test('removal before opening the database cannot leave a fallback',
        () async {
      await seed();
      await scheduler.forgetLibrary(prefs, db);
      expectScrubbed();
      expect(pending, isEmpty);
      await runScheduler();
      expect(pending, isEmpty);
    });
  });

  group('weekly reminder', () {
    test('does not schedule when setting is disabled (default off)', () async {
      await runScheduler();

      expect(scheduled(1301), isFalse);
    });

    test('schedules even when no brews this week (toggle is on)', () async {
      SharedPreferences.setMockInitialValues({KEY_WEEKLY_SUMMARY: true});
      await NotificationSettingsService.instance.init();
      // Brew was 8 days ago — before the start of the current ISO week
      await db.userStatsDao.insertUserStat(
        _makeStat(
            createdAt: DateTime.now().subtract(const Duration(days: 8))),
      );
      await runScheduler();

      expect(scheduled(1301), isTrue);
      expect(payloadOf(1301), equals('/stats?period=thisWeek'));
    });

    test('schedules with /stats?period=thisWeek payload when enabled and brewed this week',
        () async {
      SharedPreferences.setMockInitialValues({KEY_WEEKLY_SUMMARY: true});
      await NotificationSettingsService.instance.init();
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: DateTime.now()),
      );
      await runScheduler();

      expect(scheduled(1301), isTrue);
      expect(payloadOf(1301), equals('/stats?period=thisWeek'));
    });

    test(
        'enabling emits exactly one notification_scheduled event for weekly_summary',
        () async {
      SharedPreferences.setMockInitialValues({KEY_WEEKLY_SUMMARY: true});
      await NotificationSettingsService.instance.init();
      await runScheduler();

      expect(scheduledCountFor('weekly_summary'), 1);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('notif_weekly_last_tracked_ms'), isNotNull);
    });

    test(
        'calling runScheduler twice in a row does not duplicate the event (dedupe)',
        () async {
      SharedPreferences.setMockInitialValues({KEY_WEEKLY_SUMMARY: true});
      await NotificationSettingsService.instance.init();
      await runScheduler();
      await runScheduler();

      expect(scheduledCountFor('weekly_summary'), 1);
    });

    test('disabled setting (default off) emits no weekly_summary event',
        () async {
      await runScheduler();

      expect(scheduledCountFor('weekly_summary'), 0);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Bean freshness alert (ID 1401)
  // ─────────────────────────────────────────────────────────────────────────

  group('bean freshness alert', () {
    const pendingKey = 'notif_bean_freshness_pending';
    const nudgedKey = 'notif_bean_freshness_nudged';
    const lastFiredKey = 'notif_bean_freshness_last_fired_ms';

    // Alerts always land at 11:00 on the target day — mirrors `_atTime(d, 11, 0)`
    // in the service, so expectations pin both the day offset and the hour.
    int elevenOn(DateTime day) =>
        DateTime(day.year, day.month, day.day, 11).millisecondsSinceEpoch;

    // Turns the toggle on (optionally seeding extra prefs first) and re-inits
    // the settings service, which caches the value.
    Future<void> enableFreshness([Map<String, Object> extra = const {}]) async {
      SharedPreferences.setMockInitialValues({
        KEY_BEAN_FRESHNESS: true,
        ...extra,
      });
      await NotificationSettingsService.instance.init();
    }

    // Mirror of [enableFreshness]: stores the toggle explicitly OFF and
    // re-inits the settings service. "Never set" no longer means disabled
    // once NotificationSettingsService's default for KEY_BEAN_FRESHNESS
    // flips to on, so the disabled-path tests must write the key themselves.
    Future<void> disableFreshness(
        [Map<String, Object> extra = const {}]) async {
      SharedPreferences.setMockInitialValues({
        KEY_BEAN_FRESHNESS: false,
        ...extra,
      });
      await NotificationSettingsService.instance.init();
    }

    // The currently armed alert record, or null when nothing is armed.
    Future<Map<String, dynamic>?> pendingRecord() async {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(pendingKey);
      if (raw == null) return null;
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    }

    // Triggers already consumed for a bean — never armed again for it.
    Future<Set<String>> nudgedTriggers(String uuid) async {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(nudgedKey);
      if (raw == null) return <String>{};
      final triggers = (jsonDecode(raw) as Map).cast<String, dynamic>()[uuid];
      return triggers is List
          ? triggers.whereType<String>().toSet()
          : <String>{};
    }

    // Same discipline as scheduledCountFor: the bean review nudge also emits
    // notification_presumed_delivered into the shared buffer, so every
    // assertion filters on both the event name and the notification_type.
    List<Map<String, dynamic>> presumedDeliveredFor(String notificationType) {
      return AnalyticsService.instance.bufferedEventsForTesting
          .where((e) =>
              e['event_name'] == 'notification_presumed_delivered' &&
              (e['properties'] as Map?)?['notification_type'] ==
                  notificationType)
          .toList();
    }

    Future<void> insertBrew(String beansUuid, DateTime at,
        {String uuid = 'stat-1'}) {
      return db.userStatsDao.insertUserStat(
        _makeStat(uuid: uuid, createdAt: at)
            .copyWith(coffeeBeansUuid: beansUuid),
      );
    }

    test('does not schedule when setting is disabled', () async {
      await disableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(roastDate: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
    });

    test('does not schedule when no beans exist', () async {
      await enableFreshness();
      await runScheduler();

      expect(scheduled(1401), isFalse);
    });

    test('removes the legacy cooldown keys left by the old implementation',
        () async {
      final now = DateTime.now();
      await enableFreshness({
        'notif_bean_freshness_last_uuid': 'bean-1',
        'notif_bean_freshness_last_date': now.millisecondsSinceEpoch,
      });
      final before = await SharedPreferences.getInstance();
      expect(before.containsKey('notif_bean_freshness_last_uuid'), isTrue);
      expect(before.containsKey('notif_bean_freshness_last_date'), isTrue);

      await runScheduler();

      final after = await SharedPreferences.getInstance();
      expect(after.containsKey('notif_bean_freshness_last_uuid'), isFalse);
      expect(after.containsKey('notif_bean_freshness_last_date'), isFalse);
    });

    test('legacy key removal does not disturb the new freshness state',
        () async {
      final now = DateTime.now();
      await enableFreshness({
        'notif_bean_freshness_last_uuid': 'bean-1',
        'notif_bean_freshness_last_date': now.millisecondsSinceEpoch,
      });
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(roastDate: now.subtract(const Duration(days: 3))),
      );

      await runScheduler();

      // The stale keys are gone AND the bean is still armed normally.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('notif_bean_freshness_last_uuid'), isFalse);
      expect(scheduled(1401), isTrue);
      expect((await pendingRecord())?['t'], 'rest');
    });

    test('does not schedule a bean with no roast date', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(_makeBean(roastDate: null));
      await runScheduler();

      expect(scheduled(1401), isFalse);
    });

    // ── rest trigger: the bean has never been brewed ──────────────────────

    test('rest: arms a never-brewed bean at roast + 14 days, 11:00', () async {
      await enableFreshness();
      final roast = DateTime.now().subtract(const Duration(days: 3));
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-1', roastDate: roast),
      );
      await runScheduler();

      expect(scheduled(1401), isTrue);
      expect(payloadOf(1401), equals('/beans/bean-1'));
      final pending = await pendingRecord();
      expect(pending, isNotNull);
      expect(pending!['u'], equals('bean-1'));
      expect(pending['t'], equals('rest'));
      expect(pending['f'],
          equals(elevenOn(roast.add(const Duration(days: 14)))));
    });

    test('rest: a bean already inside the window fires at the next 11:00',
        () async {
      await enableFreshness();
      // roast + 14d is 6 days in the past — the alert must move forward
      // rather than be armed at a past instant.
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 20)),
        ),
      );
      await runScheduler();

      expect(scheduled(1401), isTrue);
      final pending = await pendingRecord();
      expect(pending!['t'], equals('rest'));
      expect(pending['f'] as int,
          greaterThan(DateTime.now().millisecondsSinceEpoch));
    });

    test('rest: does not arm a bean past the 28-day rest cap', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 30)),
        ),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
      expect(await pendingRecord(), isNull);
    });

    // ── idle trigger: the bean has brews ──────────────────────────────────

    test('idle: arms a brewed bean at last brew + 14 days, 11:00', () async {
      await enableFreshness();
      final roast = DateTime.now().subtract(const Duration(days: 25));
      // 5 days ago, so last brew + 14d is still ahead of both now and the
      // roast + 35d cap — the case where the raw fire time survives intact.
      final lastBrew = DateTime.now().subtract(const Duration(days: 5));
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-1', roastDate: roast),
      );
      await insertBrew('bean-1', lastBrew);
      await runScheduler();

      expect(scheduled(1401), isTrue);
      expect(payloadOf(1401), equals('/beans/bean-1'));
      final pending = await pendingRecord();
      expect(pending!['t'], equals('idle'));
      expect(pending['f'],
          equals(elevenOn(lastBrew.add(const Duration(days: 14)))));
    });

    test('idle: does not arm when last brew + 14 days is past the 35-day cap',
        () async {
      await enableFreshness();
      // roast + 35d was 5 days ago; last brew + 14d is 12 days out.
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 40)),
        ),
      );
      await insertBrew(
          'bean-1', DateTime.now().subtract(const Duration(days: 2)));
      await runScheduler();

      expect(scheduled(1401), isFalse);
      expect(await pendingRecord(), isNull);
    });

    // ── re-arming, handoff, one-shot ──────────────────────────────────────

    // Regression: rescheduleAll cancels every reserved ID up front, so an
    // armed freshness alert used to be cancelled and never recreated.
    test('an armed alert survives a cancel-all cycle', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();
      expect(scheduled(1401), isTrue);
      final first = await pendingRecord();

      // Next app open: the OS notification is gone, the stored state is not.
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduled(1401), isTrue,
          reason: 'armed alert must be re-armed by a later reschedule');
      expect(payloadOf(1401), equals('/beans/bean-1'));
      expect(await pendingRecord(), equals(first));
    });

    test('a first brew hands the bean from the rest to the idle trigger',
        () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();
      final rest = await pendingRecord();
      expect(rest!['t'], equals('rest'));

      await insertBrew('bean-1', DateTime.now());
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduled(1401), isTrue);
      final idle = await pendingRecord();
      expect(idle!['t'], equals('idle'));
      expect(idle['f'] as int, greaterThan(rest['f'] as int),
          reason: 'idle counts from the brew, which is later than roast + 14d');
    });

    test('consumes a past-due armed alert and reports it as delivered',
        () async {
      final firedAt = DateTime.now().subtract(const Duration(hours: 2));
      await enableFreshness({
        pendingKey: jsonEncode({
          'u': 'bean-1',
          't': 'rest',
          'f': firedAt.millisecondsSinceEpoch,
        }),
      });
      // The bean must still exist — the nudged map is pruned of dead uuids.
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 17)),
        ),
      );
      await runScheduler();

      final delivered = presumedDeliveredFor('bean_freshness');
      expect(delivered.length, 1);
      expect(delivered.single['properties']['trigger'], equals('rest'));
      expect(delivered.single['properties']['bean_uuid'], isNull);
      expect(await pendingRecord(), isNull);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(lastFiredKey), equals(firedAt.millisecondsSinceEpoch));
      expect(await nudgedTriggers('bean-1'), equals({'rest'}));
      expect(scheduled(1401), isFalse,
          reason: 'a consumed trigger is not re-armed for the same bean');
    });

    test('a trigger already in the nudged map is never armed again', () async {
      await enableFreshness({
        nudgedKey: jsonEncode({
          'bean-1': ['rest'],
        }),
      });
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
      expect(scheduledCountFor('bean_freshness'), 0);
    });

    // ── per-user floor and candidate ordering ─────────────────────────────

    test('per-user floor pushes a candidate to lastFired + 7 days', () async {
      final lastFired = DateTime.now().subtract(const Duration(days: 2));
      await enableFreshness({
        lastFiredKey: lastFired.millisecondsSinceEpoch,
      });
      final roast = DateTime.now().subtract(const Duration(days: 12));
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-1', roastDate: roast),
      );
      await runScheduler();

      expect(scheduled(1401), isTrue);
      final pending = await pendingRecord();
      // Raw fire time is 2 days out; the floor is 5 days out. The push lands
      // on 11:00 of the floor's day, and roast + 28d is 16 days out, so the
      // re-checked cap still holds.
      final raw = elevenOn(roast.add(const Duration(days: 14)));
      final floored = elevenOn(lastFired.add(const Duration(days: 7)));
      expect(pending!['f'], equals(floored));
      expect(pending['f'] as int, greaterThan(raw),
          reason: 'the floor moves the alert later, never earlier');
    });

    test('prefers the candidate with the earliest fire time', () async {
      await enableFreshness();
      final now = DateTime.now();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-fresh',
          name: 'Fresher Bean',
          roastDate: now.subtract(const Duration(days: 3)),
        ),
      );
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-older',
          name: 'Older Bean',
          roastDate: now.subtract(const Duration(days: 10)),
        ),
      );
      await runScheduler();

      // rest fires at roast + 14d, so the older bean's alert comes first.
      expect(scheduled(1401), isTrue);
      expect(payloadOf(1401), equals('/beans/bean-older'));
      expect((await pendingRecord())!['u'], equals('bean-older'));
    });

    test('breaks a fire-time tie with the later roast date', () async {
      await enableFreshness();
      final base = DateTime.now().subtract(const Duration(days: 5));
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-early',
          name: 'Morning Roast',
          roastDate: DateTime(base.year, base.month, base.day, 6),
        ),
      );
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-late',
          name: 'Evening Roast',
          roastDate: DateTime(base.year, base.month, base.day, 18),
        ),
      );
      await runScheduler();

      // Same roast day → identical 11:00 fire instant → later roast wins.
      expect(payloadOf(1401), equals('/beans/bean-late'));
    });

    // ── analytics ─────────────────────────────────────────────────────────

    test(
        'an armed alert reports its trigger without the bean inventory ID',
        () async {
      await enableFreshness();
      await AnalyticsService.instance.setBeansEnabled(false);
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();

      expect(scheduledCountFor('bean_freshness'), 1);
      final events = AnalyticsService.instance.bufferedEventsForTesting.where(
          (e) =>
              e['event_name'] == 'notification_scheduled' &&
              (e['properties'] as Map?)?['notification_type'] ==
                  'bean_freshness');
      expect(events.single['properties']['bean_uuid'], isNull);
      expect(events.single['properties']['trigger'], equals('rest'));
    });

    test('an unchanged candidate does not re-emit on the next run', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();
      expect(scheduledCountFor('bean_freshness'), 1);

      await runScheduler();

      expect(scheduledCountFor('bean_freshness'), 1,
          reason: 'rescheduleAll runs many times a day');
      expect(scheduled(1401), isTrue);
    });

    // ── skips ─────────────────────────────────────────────────────────────

    test('skips a bean explicitly marked empty (0 g)', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ).copyWith(packageWeightGrams: 0.0),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
    });

    test('skips a bean whose roast date is in the future', () async {
      await enableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().add(const Duration(days: 2)),
        ),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
    });

    test('a disabled toggle clears an armed alert', () async {
      await disableFreshness({
        pendingKey: jsonEncode({
          'u': 'bean-1',
          't': 'rest',
          'f': DateTime.now()
              .add(const Duration(days: 3))
              .millisecondsSinceEpoch,
        }),
      });
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
          uuid: 'bean-1',
          roastDate: DateTime.now().subtract(const Duration(days: 3)),
        ),
      );
      await runScheduler();

      expect(scheduled(1401), isFalse);
      expect(await pendingRecord(), isNull);
      expect(presumedDeliveredFor('bean_freshness'), isEmpty);
    });

    test('disabled setting emits no bean_freshness event', () async {
      await disableFreshness();
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(
            roastDate: DateTime.now().subtract(const Duration(days: 3))),
      );
      await runScheduler();

      expect(scheduledCountFor('bean_freshness'), 0);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Bean review nudge (ID 1601)
  // ─────────────────────────────────────────────────────────────────────────

  group('bean review nudge — reactive', () {
    Future<void> seedBrews({
      required String beansUuid,
      required int count,
      int daysAgoFirst = 6,
    }) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$beansUuid-$i',
            createdAt:
                DateTime.now().subtract(Duration(days: daysAgoFirst - i)),
          ).copyWith(coffeeBeansUuid: beansUuid),
        );
      }
    }

    test('does nothing when fewer than 5 brews', () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'Yirgacheffe'),
      );
      await seedBrews(beansUuid: 'bean-x', count: 4);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
        database: db,
        beansUuid: 'bean-x',
        locale: 'en',
      );

      expect(scheduled(1601), isFalse);
    });

    test('schedules with /beans/<uuid>?focus=review when 5 brews and no review',
        () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'Yirgacheffe'),
      );
      await seedBrews(beansUuid: 'bean-x', count: 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
        database: db,
        beansUuid: 'bean-x',
        locale: 'en',
      );

      expect(scheduled(1601), isTrue);
      expect(payloadOf(1601),
          equals('/beans/bean-x?focus=review&t=brew_count'));
    });

    test('marks reviewNudgeScheduledAt on the bean after scheduling', () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'Yirgacheffe'),
      );
      await seedBrews(beansUuid: 'bean-x', count: 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
        database: db,
        beansUuid: 'bean-x',
        locale: 'en',
      );

      final updated =
          await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(updated?.reviewNudgeScheduledAt, isNotNull);
    });

    test('does not re-schedule once reviewNudgeScheduledAt is set', () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'Yirgacheffe').copyWith(
          reviewNudgeScheduledAt: DateTime.now(),
        ),
      );
      await seedBrews(beansUuid: 'bean-x', count: 6);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
        database: db,
        beansUuid: 'bean-x',
        locale: 'en',
      );

      expect(scheduled(1601), isFalse);
    });

    test('does nothing when toggle is disabled', () async {
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);

      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'Yirgacheffe'),
      );
      await seedBrews(beansUuid: 'bean-x', count: 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
        database: db,
        beansUuid: 'bean-x',
        locale: 'en',
      );

      expect(scheduled(1601), isFalse);
    });
  });

  group('bean review nudge — backlog', () {
    Future<void> seedEligibleBean({
      required String uuid,
      required String name,
      required int daysSinceLastBrew,
    }) async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: uuid, name: name),
      );
      // 5 brews, most recent `daysSinceLastBrew` days ago.
      for (var i = 0; i < 5; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$uuid-$i',
            createdAt: DateTime.now()
                .subtract(Duration(days: daysSinceLastBrew + (4 - i))),
          ).copyWith(coffeeBeansUuid: uuid),
        );
      }
    }

    test('one-shot scan schedules first candidate and queues the rest',
        () async {
      await seedEligibleBean(uuid: 'bean-a', name: 'A', daysSinceLastBrew: 2);
      await seedEligibleBean(uuid: 'bean-b', name: 'B', daysSinceLastBrew: 5);
      await seedEligibleBean(uuid: 'bean-c', name: 'C', daysSinceLastBrew: 10);

      await runScheduler();

      expect(scheduled(1601), isTrue);
      expect(payloadOf(1601), equals('/beans/bean-a?focus=review&t=backlog'));

      final p = await SharedPreferences.getInstance();
      expect(
          p.getBool('notif_bean_review_backlog_scanned_v1'), isTrue);
      final queue = p.getString('notif_bean_review_backlog_uuids');
      expect(queue, isNotNull);
      expect(queue, contains('bean-b'));
      expect(queue, contains('bean-c'));
    });

    test('backlog scan ignores beans active more than 30 days ago', () async {
      await seedEligibleBean(uuid: 'bean-old', name: 'Old', daysSinceLastBrew: 60);

      await runScheduler();

      expect(scheduled(1601), isFalse);
    });

    test('drip waits 7 days between scheduled nudges', () async {
      // Pretend a nudge was scheduled 3 days ago and queue has one entry.
      SharedPreferences.setMockInitialValues({
        'notif_bean_review_backlog_scanned_v1': true,
        'notif_bean_review_backlog_uuids': '["bean-b"]',
        'notif_bean_review_last_scheduled_ms': DateTime.now()
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
      });
      prefs = await SharedPreferences.getInstance();
      await NotificationSettingsService.instance.init();

      await seedEligibleBean(uuid: 'bean-b', name: 'B', daysSinceLastBrew: 2);

      await runScheduler();

      expect(scheduled(1601), isFalse);
    });

    test('drip schedules next when 7+ days have passed', () async {
      SharedPreferences.setMockInitialValues({
        'notif_bean_review_backlog_scanned_v1': true,
        'notif_bean_review_backlog_uuids': '["bean-b"]',
        'notif_bean_review_last_scheduled_ms': DateTime.now()
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
      });
      prefs = await SharedPreferences.getInstance();
      await NotificationSettingsService.instance.init();

      await seedEligibleBean(uuid: 'bean-b', name: 'B', daysSinceLastBrew: 2);

      await runScheduler();

      expect(scheduled(1601), isTrue);
      expect(payloadOf(1601), equals('/beans/bean-b?focus=review&t=backlog'));

      final p = await SharedPreferences.getInstance();
      expect(p.getString('notif_bean_review_backlog_uuids'), equals('[]'));
    });
  });

  group('bean review nudge — self-healing & unique IDs', () {
    Future<void> seedBrews(String beansUuid, int count) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$beansUuid-$i',
            createdAt: DateTime.now().subtract(Duration(days: 6 - i)),
          ).copyWith(coffeeBeansUuid: beansUuid),
        );
      }
    }

    // P0: a reactive nudge must survive the next rescheduleAll instead of being
    // cancelled and forgotten.
    test('a pending nudge is recreated by a later rescheduleAll', () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'Yirgacheffe'));
      await seedBrews('bean-x', 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
              database: db, beansUuid: 'bean-x', locale: 'en');
      expect(scheduled(1601), isTrue);

      // Simulate the next app open: OS notification is gone, DB state persists.
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduled(1601), isTrue,
          reason: 'pending nudge should survive a reschedule cycle');
      expect(payloadOf(1601),
          equals('/beans/bean-x?focus=review&t=brew_count'));
    });

    // P1: two beans over threshold must occupy distinct IDs, not clobber 1601.
    test('two beans over threshold get distinct notification IDs', () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-y', name: 'Y'));
      await seedBrews('bean-x', 5);
      await seedBrews('bean-y', 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
              database: db, beansUuid: 'bean-x', locale: 'en');
      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudge(
              database: db, beansUuid: 'bean-y', locale: 'en');

      // Re-materialize from state so both pending nudges are laid out together.
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      final bandCalls = LocalNotificationSchedulerService.testScheduled
          .where((c) => c.id >= 1601 && c.id <= 1610);
      expect(bandCalls.map((c) => c.id).toSet().length, 2,
          reason: 'each bean should occupy its own slot');
      expect(
        bandCalls.map((c) => c.payload).toSet(),
        {
          '/beans/bean-x?focus=review&t=brew_count',
          '/beans/bean-y?focus=review&t=brew_count'
        },
      );
    });
  });

  group('bean review nudge — depletion', () {
    Future<void> seedBrews(String beansUuid, int count) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$beansUuid-$i',
            createdAt: DateTime.now().subtract(Duration(days: 6 - i)),
          ).copyWith(coffeeBeansUuid: beansUuid),
        );
      }
    }

    test('schedules on depletion at the 2-brew floor', () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 2);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');

      expect(scheduled(1601), isTrue);
      expect(payloadOf(1601),
          equals('/beans/bean-x?focus=review&t=depletion'));
    });

    test('does nothing on depletion with fewer than 2 brews', () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 1);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');

      expect(scheduled(1601), isFalse);
    });

    // Shared one-time guard: a bean already nudged (e.g. by the brew-count
    // trigger on the same emptying brew) must not be nudged again on depletion.
    test('does not double-nudge a bean already marked', () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'X')
            .copyWith(reviewNudgeScheduledAt: DateTime.now()),
      );
      await seedBrews('bean-x', 5);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');

      expect(scheduled(1601), isFalse);
    });

    test('does nothing when toggle is disabled', () async {
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 3);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');

      expect(scheduled(1601), isFalse);
    });
  });

  group('bean review nudge — delivery measurement', () {
    Future<void> seedBrews(String beansUuid, int count) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$beansUuid-$i',
            createdAt: DateTime.now().subtract(Duration(days: 6 - i)),
          ).copyWith(coffeeBeansUuid: beansUuid),
        );
      }
    }

    test('stamping records an in-flight entry with trigger and future fire time',
        () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 2);

      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');

      final p = await SharedPreferences.getInstance();
      final map = jsonDecode(p.getString('notif_bean_review_inflight_v1')!)
          as Map<String, dynamic>;
      expect(map.containsKey('bean-x'), isTrue);
      final entry = map['bean-x'] as Map<String, dynamic>;
      expect(entry['t'], equals('depletion'));
      expect(entry['f'] as int,
          greaterThan(DateTime.now().millisecondsSinceEpoch));
      expect(entry['i'] as int, inInclusiveRange(1601, 1610));
    });

    test('rescheduleAll flushes past-due in-flight nudges, keeps future ones',
        () async {
      final past = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      final future =
          DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'notif_bean_review_inflight_v1': jsonEncode({
          'bean-past': {'t': 'depletion', 'f': past},
          'bean-future': {'t': 'brew_count', 'f': future},
        }),
      });
      prefs = await SharedPreferences.getInstance();
      await NotificationSettingsService.instance.init();

      await runScheduler();

      final p = await SharedPreferences.getInstance();
      final map = jsonDecode(p.getString('notif_bean_review_inflight_v1')!)
          as Map<String, dynamic>;
      expect(map.containsKey('bean-past'), isFalse,
          reason: 'fired nudge should be flushed (presumed delivered)');
      expect(map.containsKey('bean-future'), isTrue,
          reason: 'not-yet-fired nudge should remain in flight');
    });
  });

  group('bean review nudge — setting off retirement', () {
    Map<String, dynamic> inflightNudges() {
      final raw = prefs.getString('notif_bean_review_inflight_v1');
      return raw == null
          ? <String, dynamic>{}
          : (jsonDecode(raw) as Map).cast<String, dynamic>();
    }

    int presumedDeliveredCount() => AnalyticsService
        .instance.bufferedEventsForTesting
        .where((event) =>
            event['event_name'] == 'notification_presumed_delivered' &&
            (event['properties'] as Map?)?['notification_type'] ==
                'bean_review_nudge')
        .length;

    Iterable<({int id, String? payload})> scheduledReviewNudges() =>
        LocalNotificationSchedulerService.testScheduled
            .where((call) => call.id >= 1601 && call.id <= 1610);

    Future<DateTime> seedNudge({required bool fireInFuture}) async {
      final decidedAt = fireInFuture
          ? DateTime.now()
          : DateTime.now().subtract(const Duration(hours: 36));
      final fireAt = fireInFuture
          ? DateTime.now().add(const Duration(days: 1))
          : DateTime.now().subtract(const Duration(hours: 1));
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'X').copyWith(
          reviewNudgeScheduledAt: decidedAt,
        ),
      );
      await prefs.setString(
        'notif_bean_review_inflight_v1',
        jsonEncode({
          'bean-x': {
            't': 'depletion',
            'f': fireAt.millisecondsSinceEpoch,
            'i': 1601,
          },
        }),
      );
      return decidedAt;
    }

    test('disabled setting retires a future in-flight nudge', () async {
      await seedNudge(fireInFuture: true);
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);

      await runScheduler();

      expect(inflightNudges(), isNot(contains('bean-x')));
      final bean = await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(
        DateTime.now().difference(bean!.reviewNudgeScheduledAt!),
        greaterThanOrEqualTo(const Duration(days: 2) -
            const Duration(seconds: 1)),
      );
      expect(presumedDeliveredCount(), 0);
    });

    test('disabled setting flushes a past-due in-flight nudge first',
        () async {
      final decidedAt = await seedNudge(fireInFuture: false);
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);

      await runScheduler();

      expect(inflightNudges(), isNot(contains('bean-x')));
      final bean = await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(
        bean!.reviewNudgeScheduledAt!.millisecondsSinceEpoch ~/ 1000,
        decidedAt.millisecondsSinceEpoch ~/ 1000,
        reason: 'past-due entries are delivered, not retired as cancellations',
      );
    });

    test('disabled setting retires a legacy pending nudge without in-flight state',
        () async {
      await db.coffeeBeansDao.insertCoffeeBeans(
        _makeBean(uuid: 'bean-x', name: 'X').copyWith(
          reviewNudgeScheduledAt: DateTime.now(),
        ),
      );
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);

      await runScheduler();

      final bean = await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(
        DateTime.now().difference(bean!.reviewNudgeScheduledAt!),
        greaterThanOrEqualTo(const Duration(days: 2) -
            const Duration(seconds: 1)),
      );
      expect(inflightNudges(), isEmpty);
    });

    test('re-enabling before the original fire time does not resurrect a nudge',
        () async {
      await seedNudge(fireInFuture: true);
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);
      await runScheduler();

      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(true);
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduledReviewNudges(), isEmpty);
      expect(presumedDeliveredCount(), 0);
    });

    test('re-enabling after the original fire time does not resurrect a nudge',
        () async {
      await seedNudge(fireInFuture: false);
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);
      await runScheduler();

      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(true);
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduledReviewNudges(), isEmpty);
      expect(presumedDeliveredCount(), 0);
    });

    test('retiring while disabled is idempotent', () async {
      await seedNudge(fireInFuture: true);
      await NotificationSettingsService.instance
          .setBeanReviewNudgeEnabled(false);
      await runScheduler();
      final firstInflight = prefs.getString('notif_bean_review_inflight_v1');
      final firstBean =
          await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      final firstEventCount =
          AnalyticsService.instance.bufferedEventsForTesting.length;

      await runScheduler();

      final secondBean =
          await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(prefs.getString('notif_bean_review_inflight_v1'), firstInflight);
      expect(secondBean!.reviewNudgeScheduledAt,
          firstBean!.reviewNudgeScheduledAt);
      expect(AnalyticsService.instance.bufferedEventsForTesting.length,
          firstEventCount);
      expect(scheduledReviewNudges(), isEmpty);
    });
  });

  group('bean review nudge — cancel on review', () {
    Future<void> seedBrews(String beansUuid, int count) async {
      for (var i = 0; i < count; i++) {
        await db.userStatsDao.insertUserStat(
          _makeStat(
            uuid: 'stat-$beansUuid-$i',
            createdAt: DateTime.now().subtract(Duration(days: 6 - i)),
          ).copyWith(coffeeBeansUuid: beansUuid),
        );
      }
    }

    List<({int id, String? payload})> pendingFor(String beansUuid) =>
        LocalNotificationSchedulerService.testScheduled
            .where((call) =>
                call.payload?.startsWith(
                    '/beans/$beansUuid?focus=review') ??
                false)
            .toList();

    Future<void> scheduleTwoBeans() async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-y', name: 'Y'));
      await seedBrews('bean-x', 2);
      await seedBrews('bean-y', 2);
      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');
      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-y', locale: 'en');

      // Make assignment order explicit: X fires first, Y one day later.
      await db.coffeeBeansDao.updateReviewNudgeScheduledAt(
          'bean-x', DateTime.now());
      await db.coffeeBeansDao.updateReviewNudgeScheduledAt(
          'bean-y', DateTime.now().add(const Duration(days: 1)));
      await runScheduler();
    }

    test('immediately removes a pending nudge and prevents re-materialize',
        () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 2);
      await LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');
      expect(scheduled(1601), isTrue);

      await LocalNotificationSchedulerService.instance
          .cancelPendingNudgeOnReview(database: db, beansUuid: 'bean-x');

      expect(pendingFor('bean-x'), isEmpty,
          reason: 'reviewed bean is removed from the pending OS queue');

      final p = await SharedPreferences.getInstance();
      final raw = p.getString('notif_bean_review_inflight_v1');
      final map = raw == null ? {} : jsonDecode(raw) as Map;
      expect(map.containsKey('bean-x'), isFalse,
          reason: 'reviewed bean removed from in-flight watchlist');

      // A later reschedule must not recreate the superseded nudge.
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();
      expect(scheduled(1601), isFalse);
    });

    test('cancelling one bean preserves another bean and its assigned ID',
        () async {
      await scheduleTwoBeans();
      final yBefore = pendingFor('bean-y').single;

      await LocalNotificationSchedulerService.instance
          .cancelPendingNudgeOnReview(database: db, beansUuid: 'bean-x');

      expect(pendingFor('bean-x'), isEmpty);
      expect(pendingFor('bean-y'), [yBefore]);
    });

    test('scheduling followed immediately by review cancellation is ordered',
        () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-x', name: 'X'));
      await seedBrews('bean-x', 2);

      final scheduling = LocalNotificationSchedulerService.instance
          .maybeScheduleBeanReviewNudgeOnDepletion(
              database: db, beansUuid: 'bean-x', locale: 'en');
      final cancellation = LocalNotificationSchedulerService.instance
          .cancelPendingNudgeOnReview(database: db, beansUuid: 'bean-x');
      await Future.wait([scheduling, cancellation]);

      expect(pendingFor('bean-x'), isEmpty);
      final raw = prefs.getString('notif_bean_review_inflight_v1');
      final map = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map;
      expect(map.containsKey('bean-x'), isFalse);
      final bean = await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-x');
      expect(bean?.reviewNudgeScheduledAt, isNotNull,
          reason: 'review keeps the one-time guard terminal');
    });

    test('legacy in-flight entry without an ID cancels the exact bean',
        () async {
      await scheduleTwoBeans();
      final yBefore = pendingFor('bean-y').single;
      final raw = prefs.getString('notif_bean_review_inflight_v1')!;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final xEntry = (map['bean-x'] as Map).cast<String, dynamic>()..remove('i');
      map['bean-x'] = xEntry;
      await prefs.setString('notif_bean_review_inflight_v1', jsonEncode(map));

      await LocalNotificationSchedulerService.instance
          .cancelPendingNudgeOnReview(database: db, beansUuid: 'bean-x');

      expect(pendingFor('bean-x'), isEmpty);
      expect(pendingFor('bean-y'), [yBefore]);
      expect(
        LocalNotificationSchedulerService.testCancelledIds,
        contains(yBefore.id - 1),
      );
    });

    test('is a no-op when no nudge is pending', () async {
      await db.coffeeBeansDao
          .insertCoffeeBeans(_makeBean(uuid: 'bean-y', name: 'Y'));

      await LocalNotificationSchedulerService.instance
          .cancelPendingNudgeOnReview(database: db, beansUuid: 'bean-y');

      final updated =
          await db.coffeeBeansDao.fetchCoffeeBeansByUuid('bean-y');
      expect(updated?.reviewNudgeScheduledAt, isNull,
          reason: 'bean with no pending nudge is not marked terminal');
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Roaster contribution nudge (IDs 1801..1810) — plan 011, Channel B
  // ─────────────────────────────────────────────────────────────────────────

  group('roaster contribution nudge', () {
    const scheduledKey = 'notif_roaster_contrib_scheduled_v1.local';
    const resolvedKey = 'roaster_contrib_resolved_v1';

    int msIn(Duration d) => DateTime.now().add(d).millisecondsSinceEpoch;

    test('materializes a scheduled nudge into the reserved band', () async {
      SharedPreferences.setMockInitialValues({
        scheduledKey: jsonEncode({
          'cluster-1': {
            'roaster': 'Onyx',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(days: 1)),
          },
        }),
      });

      await runScheduler();

      expect(scheduled(1801), isTrue);
      expect(payloadOf(1801), equals('/beans/bean-1?t=roaster_contribution'));
    });

    test('schedules multiple pending nudges, soonest first', () async {
      SharedPreferences.setMockInitialValues({
        scheduledKey: jsonEncode({
          'cluster-1': {
            'roaster': 'Onyx',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(days: 1)),
          },
          'cluster-2': {
            'roaster': 'Tim Wendelboe',
            'beanUuid': 'bean-2',
            'f': msIn(const Duration(days: 2)),
          },
        }),
      });

      await runScheduler();

      expect(scheduled(1801), isTrue);
      expect(scheduled(1802), isTrue);
      // Soonest takes the base ID.
      expect(payloadOf(1801), equals('/beans/bean-1?t=roaster_contribution'));
    });

    test('skips a cluster the user has already resolved', () async {
      SharedPreferences.setMockInitialValues({
        scheduledKey: jsonEncode({
          'cluster-1': {
            'roaster': 'Onyx',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(days: 1)),
          },
        }),
        resolvedKey: ['cluster-1'],
      });

      await runScheduler();

      expect(scheduled(1801), isFalse);
    });

    test('does not schedule a past-due (presumed-delivered) nudge', () async {
      SharedPreferences.setMockInitialValues({
        scheduledKey: jsonEncode({
          'cluster-1': {
            'roaster': 'Onyx',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(hours: -1)),
          },
        }),
      });

      await runScheduler();

      expect(scheduled(1801), isFalse);
    });

    for (final reason in ['dismissed', 'submitted']) {
      test('$reason removes only the matching scheduled roaster immediately',
          () async {
        await prefs.setString(
          scheduledKey,
          jsonEncode({
            for (final i in [1, 2])
              'cluster-$i': {
                'roaster': 'Roaster $i',
                'beanUuid': 'bean-$i',
                'f': msIn(Duration(hours: 3 - i)),
              },
          }),
        );
        await runScheduler();
        const first = '/beans/bean-1?t=roaster_contribution';
        const second = '/beans/bean-2?t=roaster_contribution';
        expect(payloadOf(1801), second);
        expect(payloadOf(1802), first);
        final pending = LocalNotificationSchedulerService.testScheduled;
        pending.add((id: 42, payload: first));
        await LocalNotificationSchedulerService.instance
            .cancelRoasterContribNudge('cluster-1', database: db, reason: reason);
        expect(scheduled(1802), isFalse);
        expect(payloadOf(1801), second);
        expect(payloadOf(42), first);
        expect((jsonDecode(prefs.getString(scheduledKey)!) as Map).keys,
            ['cluster-2']);
      });
    }

    test('a late dismissal cannot cancel another library’s matching alarm',
        () async {
      await prefs.setString(
        scheduledKey,
        jsonEncode({
          'cluster-1': {
            'roaster': 'Roaster',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(hours: 2)),
          },
        }),
      );
      await prefs.setString('notif_active_library', 'user:b');
      const link = '/beans/bean-1?t=roaster_contribution';
      LocalNotificationSchedulerService.testScheduled
          .add((id: 1801, payload: link));
      await LocalNotificationSchedulerService.instance
          .cancelRoasterContribNudge('cluster-1', database: db);
      expect(payloadOf(1801), link);
    });

    test('cancelRoasterContribNudge removes a pending nudge', () async {
      SharedPreferences.setMockInitialValues({
        scheduledKey: jsonEncode({
          'cluster-1': {
            'roaster': 'Onyx',
            'beanUuid': 'bean-1',
            'f': msIn(const Duration(days: 1)),
          },
        }),
      });

      await LocalNotificationSchedulerService.instance
          .cancelRoasterContribNudge('cluster-1', database: db);

      // Dropped from the scheduled map…
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(scheduledKey);
      expect(raw == null || !raw.contains('cluster-1'), isTrue);

      // …and a later reschedule does not recreate it.
      await runScheduler();
      expect(scheduled(1801), isFalse);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Brew later (ID 1901) — plan 065, Phase 6a
  // ─────────────────────────────────────────────────────────────────────────

  group('brew later', () {
    const pendingKey = 'notif_brew_later_v1.local';

    // The currently stored brew-later entry, or null when absent.
    Future<Map<String, dynamic>?> storedEntry() async {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(pendingKey);
      if (raw == null) return null;
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    }

    List<Map<String, dynamic>> eventsFor(String eventName) =>
        AnalyticsService.instance.bufferedEventsForTesting
            .where((e) =>
                e['event_name'] == eventName &&
                (e['properties'] as Map?)?['notification_type'] == 'brew_later')
            .toList();

    // Seeds the pending entry directly (same pattern as the roaster
    // contribution tests) so setAtMs can sit in the past.
    Future<void> seedEntry({
      required int fireAtMs,
      required int setAtMs,
      String recipeId = 'recipe-1',
      String methodId = 'method-1',
    }) async {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        pendingKey,
        jsonEncode({
          'recipeId': recipeId,
          'methodId': methodId,
          'recipeName': 'V60',
          'fireAtMs': fireAtMs,
          'setAtMs': setAtMs,
          'source': 'test',
        }),
      );
    }

    Future<bool> setReminder({
      String recipeId = 'recipe-1',
      String methodId = 'method-1',
      DateTime? fireAt,
    }) {
      return LocalNotificationSchedulerService.instance.setBrewLater(
        database: db,
        recipeId: recipeId,
        methodId: methodId,
        fireAt: fireAt ?? DateTime.now().add(const Duration(days: 1)),
        source: 'test',
        locale: 'en',
        recipeName: 'V60',
      );
    }

    test('stores the entry, schedules id 1901 with the payload and returns true',
        () async {
      final ok = await setReminder();

      expect(ok, isTrue);
      expect(scheduled(1901), isTrue);
      expect(payloadOf(1901), equals('/recipes/method-1/recipe-1?t=brew_later'));
      final entry = await storedEntry();
      expect(entry, isNotNull);
      expect(entry!['recipeId'], 'recipe-1');
      expect(entry['methodId'], 'method-1');
      expect(entry['recipeName'], 'V60');
      expect(entry['source'], 'test');
      expect(entry['fireAtMs'] as int,
          greaterThan(DateTime.now().millisecondsSinceEpoch));
      expect(entry['setAtMs'] as int,
          lessThanOrEqualTo(DateTime.now().millisecondsSinceEpoch));
    });

    test('scheduling emits notification_scheduled for brew_later', () async {
      await setReminder();

      expect(eventsFor('notification_scheduled'), hasLength(1));
    });

    test('a past fireAt returns false and stores nothing', () async {
      final ok = await setReminder(
          fireAt: DateTime.now().subtract(const Duration(hours: 1)));

      expect(ok, isFalse);
      expect(scheduled(1901), isFalse);
      expect(await storedEntry(), isNull);
      expect(eventsFor('notification_scheduled'), isEmpty);
    });

    test(
      'a request rejected at scheduling never replaces the accepted reminder',
      () async {
        await setReminder();
        final before = await storedEntry();
        // Valid at confirmation, elapsed by the time the platform is called.
        final now = DateTime.now();
        final ok = await LocalNotificationSchedulerService.instance
            .setBrewLater(
              database: db,
              recipeId: 'recipe-2',
              methodId: 'method-1',
              fireAt: now.subtract(const Duration(minutes: 1)),
              now: now.subtract(const Duration(hours: 1)),
              source: 'test',
              locale: 'en',
              recipeName: 'Rejected',
            );
        expect(ok, isFalse);
        expect(await storedEntry(), before);
        expect(payloadOf(1901), '/recipes/method-1/recipe-1?t=brew_later');
        expect(eventsFor('notification_scheduled'), hasLength(1));
      },
    );

    test('a second reminder overwrites the first (one entry, one id)',
        () async {
      await setReminder();
      await setReminder(recipeId: 'recipe-2');

      final calls = LocalNotificationSchedulerService.testScheduled
          .where((c) => c.id == 1901)
          .toList();
      expect(calls, hasLength(1));
      expect(payloadOf(1901), equals('/recipes/method-1/recipe-2?t=brew_later'));
      final entry = await storedEntry();
      expect(entry!['recipeId'], 'recipe-2');
    });

    test('pendingBrewLater returns the entry while in the future', () async {
      final fireAt = DateTime.now().add(const Duration(days: 1));
      await setReminder(fireAt: fireAt);

      final pending = await LocalNotificationSchedulerService.instance
          .pendingBrewLater(database: db);
      expect(pending, isNotNull);
      expect(pending!.recipeId, 'recipe-1');
      expect(pending.methodId, 'method-1');
      expect(pending.fireAt.millisecondsSinceEpoch,
          fireAt.millisecondsSinceEpoch);
    });

    test('pendingBrewLater returns null once the fire time has passed',
        () async {
      final now = DateTime.now();
      await seedEntry(
        fireAtMs: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
        setAtMs: now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
      );

      final pending = await LocalNotificationSchedulerService.instance
          .pendingBrewLater(database: db);
      expect(pending, isNull);
    });

    test('corrupt JSON reads as absent and removes the key', () async {
      final p = await SharedPreferences.getInstance();
      await p.setString(pendingKey, '{not json');

      final pending = await LocalNotificationSchedulerService.instance
          .pendingBrewLater(database: db);
      expect(pending, isNull);
      final after = await SharedPreferences.getInstance();
      expect(after.containsKey(pendingKey), isFalse);
    });

    test('cancelBrewLater clears the entry and cancels id 1901', () async {
      await setReminder();

      await LocalNotificationSchedulerService.instance
          .cancelBrewLater(database: db, reason: 'dismissed');

      expect(await storedEntry(), isNull);
      expect(scheduled(1901), isFalse);
      expect(
          LocalNotificationSchedulerService.testCancelledIds, contains(1901));
      final cancelled = eventsFor('notification_cancelled');
      expect(cancelled, hasLength(1));
      expect((cancelled.single['properties'] as Map)['reason'], 'dismissed');
    });

    test('cancelBrewLater with no entry does nothing', () async {
      await LocalNotificationSchedulerService.instance
          .cancelBrewLater(database: db, reason: 'dismissed');

      expect(LocalNotificationSchedulerService.testCancelledIds,
          isNot(contains(1901)));
      expect(eventsFor('notification_cancelled'), isEmpty);
    });

    test('rescheduleAll re-arms a future reminder without re-emitting',
        () async {
      await setReminder();
      expect(eventsFor('notification_scheduled'), hasLength(1));

      // Next app open: the OS notification is gone, the stored entry is not.
      LocalNotificationSchedulerService.resetTestState();
      await runScheduler();

      expect(scheduled(1901), isTrue,
          reason: 'pending reminder must be re-armed by rescheduleAll');
      expect(payloadOf(1901), equals('/recipes/method-1/recipe-1?t=brew_later'));
      expect(await storedEntry(), isNotNull);
      expect(eventsFor('notification_scheduled'), hasLength(1),
          reason: 'a re-arm does not re-emit notification_scheduled');
      expect(eventsFor('notification_cancelled'), isEmpty);
    });

    test('rescheduleAll clears the reminder once the user brewed', () async {
      final now = DateTime.now();
      // Reminder set two hours ago; a brew landed after that.
      await seedEntry(
        fireAtMs: now.add(const Duration(days: 1)).millisecondsSinceEpoch,
        setAtMs: now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
      );
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: now));

      await runScheduler();

      expect(await storedEntry(), isNull);
      expect(scheduled(1901), isFalse);
      final cancelled = eventsFor('notification_cancelled');
      expect(cancelled, hasLength(1));
      expect((cancelled.single['properties'] as Map)['reason'], 'brewed');
    });

    test(
        'rescheduleAll counts a fired reminder as delivered even if the user then brewed',
        () async {
      final now = DateTime.now();
      await seedEntry(
        fireAtMs: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
        setAtMs: now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
      );
      await db.userStatsDao.insertUserStat(_makeStat(createdAt: now));

      await runScheduler();

      expect(await storedEntry(), isNull);
      expect(eventsFor('notification_presumed_delivered'), hasLength(1));
      expect(eventsFor('notification_cancelled'), isEmpty);
    });

    test('rescheduleAll treats a past-due reminder as delivered', () async {
      final now = DateTime.now();
      await seedEntry(
        fireAtMs: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
        setAtMs: now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
      );

      await runScheduler();

      expect(await storedEntry(), isNull);
      expect(scheduled(1901), isFalse);
      expect(eventsFor('notification_presumed_delivered'), hasLength(1));
      expect(eventsFor('notification_cancelled'), isEmpty);
    });
  });

  // ─────────────────────────────────────────────────────────────────────────
  // Second brew (ID 1003) — plan 065, Phase 1
  // ─────────────────────────────────────────────────────────────────────────

  group('second brew reminder', () {
    // Seeds exactly one brew plus its recipe and localized name.
    Future<void> seedSingleBrew({DateTime? createdAt}) async {
      await db.recipesDao.insertOrUpdateRecipe(
        RecipesCompanion.insert(
          id: 'recipe-1',
          brewingMethodId: 'method-1',
          coffeeAmount: 15.0,
          waterAmount: 250.0,
          waterTemp: 93.0,
          brewTime: 240,
        ),
      );
      await db.into(db.recipeLocalizations).insert(
            RecipeLocalizationsCompanion.insert(
              id: 'recipe-1-en',
              recipeId: 'recipe-1',
              locale: 'en',
              name: 'James Hoffmann V60',
              grindSize: 'Medium',
              shortDescription: 'test',
            ),
          );
      await db.userStatsDao.insertUserStat(
        _makeStat(createdAt: createdAt ?? DateTime.now()),
      );
    }

    test('target keeps the brew time inside the 06:00–11:00 window', () {
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 3, 7, 30)),
        DateTime(2026, 11, 4, 7, 30),
      );
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 3, 11, 0)),
        DateTime(2026, 11, 4, 11, 0),
      );
    });

    test('target clamps an early brew to 06:00', () {
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 3, 5, 10)),
        DateTime(2026, 11, 4, 6, 0),
      );
    });

    test('target moves a late brew to 08:00', () {
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 3, 11, 1)),
        DateTime(2026, 11, 4, 8, 0),
      );
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 3, 21, 45)),
        DateTime(2026, 11, 4, 8, 0),
      );
    });

    test('target rolls over to the 1st after the last day of a month', () {
      expect(
        LocalNotificationSchedulerService.secondBrewReminderTarget(
            DateTime(2026, 11, 30, 9, 15)),
        DateTime(2026, 12, 1, 9, 15),
      );
    });

    test('one brew schedules id 1003 with the second_brew recipe payload',
        () async {
      await seedSingleBrew();
      expect((await runScheduler()).secondBrewScheduled, isTrue);
      expect(scheduled(1003), isTrue);
      expect(payloadOf(1003),
          equals('/recipes/method-1/recipe-1?t=second_brew'));
    });

    test(
        'notification_scheduled for second_brew is emitted once across two rescheduleAll calls',
        () async {
      await seedSingleBrew();
      await runScheduler();
      await runScheduler();

      expect(scheduledCountFor('second_brew'), 1);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt('notif_second_brew_last_tracked_ms'), isNotNull);
    });

    test('zero brews → not scheduled', () async {
      expect((await runScheduler()).secondBrewScheduled, isFalse);
      expect(scheduled(1003), isFalse);
    });

    test('missing recipe and method cannot be reported as scheduled', () async {
      await db.userStatsDao.insertUserStat(_makeStat());
      expect((await runScheduler()).secondBrewScheduled, isFalse);
      expect(scheduled(1003), isFalse);
      expect(scheduledCountFor('second_brew'), 0);
    });

    test('two brews → not scheduled', () async {
      await seedSingleBrew();
      await db.userStatsDao.insertUserStat(
        _makeStat(uuid: 'stat-2', recipeId: 'recipe-1'),
      );
      expect((await runScheduler()).secondBrewScheduled, isFalse);
      expect(scheduled(1003), isFalse);
    });

    test('morning reminder enabled → not scheduled', () async {
      SharedPreferences.setMockInitialValues({
        KEY_MORNING_REMINDER: true,
      });
      await NotificationSettingsService.instance.init();
      await seedSingleBrew();
      expect((await runScheduler()).secondBrewScheduled, isFalse);
      expect(scheduled(1003), isFalse);
    });

    test('target already in the past → not scheduled', () async {
      await seedSingleBrew(
          createdAt: DateTime.now().subtract(const Duration(days: 2)));
      expect((await runScheduler()).secondBrewScheduled, isFalse);
      expect(scheduled(1003), isFalse);
    });

    test('day-5 brew reminder still schedules for a one-brew user',
        () async {
      await seedSingleBrew(
          createdAt: DateTime.now().subtract(const Duration(days: 3)));
      await runScheduler();

      expect(scheduled(1001), isTrue);
    });
  });
}

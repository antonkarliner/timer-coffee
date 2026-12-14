import 'dart:async';

import 'package:coffee_timer/l10n/app_localizations.dart';
import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/notification_ask_service.dart';
import 'package:coffee_timer/services/notification_settings_service.dart';
import 'package:coffee_timer/widgets/finish/first_brew_reminder.dart';
import 'package:coffee_timer/widgets/first_brew_celebration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late int requests;
  late int enables;
  late int schedules;
  late NotificationAskService permissions;

  List<Map> events(String name) => AnalyticsService
      .instance
      .bufferedEventsForTesting
      .where((e) => e['event_name'] == name)
      .map((e) => e['properties'] as Map)
      .toList();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    AnalyticsService.resetForTesting();
    await AnalyticsService.initialize(prefs);
    requests = enables = schedules = 0;
  });
  tearDown(AnalyticsService.resetForTesting);

  Future<void> showOffer(
    WidgetTester tester, {
    Future<bool> Function()? request,
    Future<bool> Function()? schedule,
    bool enableFails = false,
    String language = 'en',
  }) async {
    permissions = NotificationAskService(
      prefs: prefs,
      isMasterEnabled: () async => false,
      osStatus: () async => OsPermissionStatus.notDetermined,
      requestOsPermission: () async {
        requests++;
        return request == null ? true : await request();
      },
      enableMaster: () async {
        enables++;
        if (enableFails) throw StateError('enable failed');
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(language),
        home: Scaffold(
          body: SingleChildScrollView(
            child: FirstBrewCelebration(
              brewingMethodId: 'v60',
              reminder: FirstBrewReminder(
                permissions: permissions,
                brewCount: 1,
                schedule: () async {
                  schedules++;
                  return schedule == null ? true : await schedule();
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final action = find.text('Remind me to brew again');
  final success = find.text(
    'We’ll remind you to brew this recipe tomorrow morning.',
  );
  final failure = find.text('Couldn’t set the reminder.');

  testWidgets('inline invitation never opens a prompt on its own', (
    tester,
  ) async {
    await showOffer(tester);
    await showOffer(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(Dialog), findsNothing);
    expect(action, findsOneWidget);
    expect(
      find.text(
        'Tomorrow morning’s reminder opens this recipe. Other notifications will also be enabled.',
      ),
      findsOneWidget,
    );
    expect(prefs.getBool('notif_perm_ab_shown'), isTrue);
    expect(
      await permissions.canOfferFirstBrewReminder(finishedBrewCount: 1),
      isFalse,
    );
    expect(
      events('notification_permission_shown').single,
      containsPair('copy', 'inline_tomorrow'),
    );
    expect(events('notification_permission_shown').single['brew_count'], 1);
    expect(events('notification_permission_result'), isEmpty);
    expect([requests, enables, schedules], [0, 0, 0]);
  });

  testWidgets('a newer opt-out in Settings wins over the open offer', (
    tester,
  ) async {
    await showOffer(tester);
    await prefs.setBool(KEY_MASTER_ENABLED, false);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect([requests, enables, schedules], [0, 0, 0]);
    expect(prefs.getBool(KEY_MASTER_ENABLED), isFalse);
    expect(failure, findsOneWidget);
    expect(success, findsNothing);
  });

  testWidgets(
    'dismissing leaves the celebration in place and requests nothing',
    (tester) async {
      await showOffer(tester);
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(find.byType(FirstBrewCelebration), findsOneWidget);
      expect(action, findsNothing);
      expect(success, findsNothing);
      expect(prefs.getString('notif_perm_terminal'), isNull);
      expect(
        events('notification_permission_result').single['result'],
        'skipped',
      );
      expect([requests, enables, schedules], [0, 0, 0]);
    },
  );

  testWidgets(
    'one OS request on double tap, confirmation only after scheduling',
    (tester) async {
      final grant = Completer<bool>();
      final accepted = Completer<bool>();
      await showOffer(
        tester,
        request: () => grant.future,
        schedule: () => accepted.future,
      );
      await tester.tap(action);
      await tester.tap(action);
      await tester.pump();
      expect([requests, enables, schedules], [1, 0, 0]);
      expect(success, findsNothing);
      grant.complete(true);
      await tester.pump();
      expect([requests, enables, schedules], [1, 1, 1]);
      expect(prefs.getString('notif_perm_terminal'), 'granted');
      expect(
        events('notification_permission_result').single['result'],
        'granted',
      );
      expect(success, findsNothing);
      accepted.complete(true);
      await tester.pumpAndSettle();
      expect(success, findsOneWidget);
      expect(action, findsNothing);
      expect(failure, findsNothing);
    },
  );

  testWidgets('denied permission leaves reminders off without another prompt', (
    tester,
  ) async {
    await showOffer(tester, request: () async => false);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect([requests, enables, schedules], [1, 0, 0]);
    expect(
      find.text('Notifications are off, so we can’t remind you.'),
      findsOneWidget,
    );
    expect(prefs.getString('notif_perm_terminal'), 'denied');
    expect(events('notification_permission_result').single['result'], 'denied');
    expect(action, findsNothing);
    expect(success, findsNothing);
  });

  for (final cause in ['request', 'enable', 'rejected', 'exception']) {
    testWidgets('shows failure for $cause without misreporting OS decision', (
      tester,
    ) async {
      await showOffer(
        tester,
        request: () async {
          if (cause == 'request') throw StateError('permission unavailable');
          return true;
        },
        enableFails: cause == 'enable',
        schedule: () async {
          if (cause == 'exception') throw StateError('scheduling failed');
          return false;
        },
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(failure, findsOneWidget);
      expect(success, findsNothing);
      expect(schedules, cause == 'enable' || cause == 'request' ? 0 : 1);
      expect(
        events('notification_permission_result').single['result'],
        cause == 'request' ? 'error' : 'granted',
      );
    });
  }

  testWidgets('a pending grant can finish after leaving Finish', (
    tester,
  ) async {
    final grant = Completer<bool>();
    await showOffer(tester, request: () => grant.future);
    await tester.tap(action);
    await tester.pumpWidget(const SizedBox.shrink());
    grant.complete(true);
    await tester.pump();
    expect([requests, enables, schedules], [1, 1, 1]);
    expect(tester.takeException(), isNull);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    final language = locale.languageCode;
    testWidgets('narrow screen, large text in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await showOffer(tester, language: language);
      final context = tester.element(find.byType(FirstBrewReminder));
      final loc = AppLocalizations.of(context)!;
      expect(find.text(loc.firstBrewRemindTomorrow), findsOneWidget);
      expect(find.text(loc.firstBrewReminderDisclosure), findsOneWidget);
      await tester.ensureVisible(find.text(loc.firstBrewRemindTomorrow));
      await tester.tap(find.text(loc.firstBrewRemindTomorrow));
      await tester.pumpAndSettle();
      expect(find.text(loc.firstBrewReminderScheduled), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

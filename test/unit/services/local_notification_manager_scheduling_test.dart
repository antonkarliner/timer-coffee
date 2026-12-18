import 'package:coffee_timer/services/analytics_service.dart';
import 'package:coffee_timer/services/local_notification_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  bool fail = false;
  final ids = <int>[];

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    NotificationDetails notificationDetails, {
    required AndroidScheduleMode androidScheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    ids.add(id);
    if (fail) throw PlatformException(code: 'scheduler_unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  test(
    'January failures report a category without the library alarm ID',
    () async {
      SharedPreferences.setMockInitialValues({});
      final analytics = await AnalyticsService.initialize(
        await SharedPreferences.getInstance(),
      );
      addTearDown(AnalyticsService.resetForTesting);
      final manager = LocalNotificationManager(
        _Plugin()..fail = true,
        generalChannelName: 'General',
        generalChannelDescription: 'General notifications',
      );
      addTearDown(manager.onNotificationTapped.close);
      for (final id in [0x26000000, 0x26bcdef0]) {
        expect(
          await manager.scheduleNotification(
            id: id,
            title: 'Timer.Coffee',
            body: 'Ready',
            scheduledDate: DateTime.now().add(const Duration(days: 1)),
            exact: false,
          ),
          isFalse,
        );
      }
      final failures = analytics.bufferedEventsForTesting.where(
        (e) => e['event_name'] == 'notification_schedule_failed',
      );
      expect(failures, hasLength(2));
      for (final failure in failures) {
        expect(failure['properties'], {
          'notification_type': 'january',
          'error_code': 'scheduler_unavailable',
        });
      }
    },
  );
  test(
    'manager returns the actual acceptance of the platform request',
    () async {
      final plugin = _Plugin();
      final manager = LocalNotificationManager(
        plugin,
        generalChannelName: 'General',
        generalChannelDescription: 'General notifications',
      );
      addTearDown(manager.onNotificationTapped.close);
      Future<bool> schedule() => manager.scheduleNotification(
        id: 1003,
        title: 'Brew tomorrow',
        body: 'V60',
        scheduledDate: DateTime.now().add(const Duration(days: 1)),
        exact: false,
      );

      expect(await schedule(), isTrue);
      plugin.fail = true;
      expect(await schedule(), isFalse);
      expect(plugin.ids, [1003, 1003]);
    },
  );
}

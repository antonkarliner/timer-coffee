import 'package:coffee_timer/services/local_notification_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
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
  setUpAll(tzdata.initializeTimeZones);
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

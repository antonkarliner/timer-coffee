import 'package:coffee_timer/database/database.dart';
import 'package:coffee_timer/recap/album.dart';
import 'package:coffee_timer/recap/diary.dart';
import 'package:coffee_timer/recap/january.dart';
import 'package:coffee_timer/services/local_notification_scheduler_service.dart';
import 'package:coffee_timer/widgets/app_switch_list_tile.dart';
import 'package:coffee_timer/widgets/fields/date_field.dart';
import 'package:coffee_timer/widgets/fields/time_field.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'story_test.dart' show harness;

void main() {
  testWidgets(
    'Edit restores a reservation outside the suggestions and keeps its alarm',
    (tester) async {
      final at = DateTime(2027, 1, 23, 16, 45);
      const alarm = 0x26000000;
      SharedPreferences.setMockInitialValues({
        'notif_january_2027.$alarm.local': at.toIso8601String(),
      });
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      LocalNotificationSchedulerService.testMode = true;
      LocalNotificationSchedulerService.testScheduled.add((
        id: alarm,
        payload: null,
      ));
      addTearDown(() {
        LocalNotificationSchedulerService.resetTestState();
        LocalNotificationSchedulerService.testMode = false;
      });
      tester.view.physicalSize = const Size(450, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const labels = {'a': 'First', 'b': 'Second', 'c': 'Chosen'};
      final album = Album(
        db,
        Diary([], [], DateTime(2026, 12, 24)),
        labels,
        {},
        {
          for (final id in labels.keys)
            id: Recipe(
              id: id,
              brewingMethodId: 'v60',
              coffeeAmount: 16,
              waterAmount: 250,
              waterTemp: 94,
              brewTime: 150,
              isImported: false,
              needsModerationReview: false,
              isPublic: false,
              isDeleted: false,
            ),
        },
        false,
      );
      await album.reserve('c');
      await tester.pumpWidget(
        harness(db, Scaffold(body: January(album, onExit: () {}))),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      bool selected(String label) => tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
          .selected;

      await tap('Edit');
      expect(selected('Chosen'), isTrue);
      expect(selected('Surprise me'), isFalse);
      expect(
        tester.widget<AppSwitchListTile>(find.byType(AppSwitchListTile)).value,
        isTrue,
      );
      expect(
        tester.widget<DateField>(find.byType(DateField)).initialValue,
        DateTime(2027, 1, 23).toIso8601String(),
      );
      expect(
        tester.widget<TimeField>(find.byType(TimeField)).initialValue,
        TimeOfDay.fromDateTime(at),
      );
      await tap('Save');
      expect(album.booking, 'c');
      expect(LocalNotificationSchedulerService.testCancelledIds, isEmpty);
      expect(LocalNotificationSchedulerService.testScheduled.single.id, alarm);

      await tap('Edit');
      await tap('Surprise me');
      expect(selected('Surprise me'), isTrue);
      expect(selected('Chosen'), isFalse);
      await tap('First');
      await tap('Remind me once');
      await tap('Save');
      expect(album.booking, 'a');
      expect(
        await LocalNotificationSchedulerService.instance.januaryReminder(db),
        isNull,
      );
      expect(LocalNotificationSchedulerService.testScheduled, isEmpty);
    },
  );
}

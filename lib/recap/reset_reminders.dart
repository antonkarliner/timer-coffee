import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../services/local_notification_scheduler_service.dart';
import 'fig_reminders.dart';
import 'preview.dart';

/// Cancel by ID even before notification setup. The normal notification
/// service logs and absorbs errors, but a reset must remain pending on failure.
Future<void> _cancel(int id) async {
  if (kIsWeb) return;
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    await IOSFlutterLocalNotificationsPlugin().cancel(id);
  } else if (defaultTargetPlatform == TargetPlatform.android) {
    await AndroidFlutterLocalNotificationsPlugin().cancel(id);
  }
}

/// Run outside the reset transaction. Fig mail owns its own serial queue.
Future<void> clearRecapReminders(AppDatabase db) async {
  final owner = db.accountScope;
  void checkActive() {
    if (previewWildBrews || owner?.isLocalLibraryActive == false) {
      throw StateError('Cannot reset reminders for an inactive library');
    }
  }

  checkActive();
  final prefs = await SharedPreferences.getInstance();
  final scope = FigReminders.libraryScope(owner?.databaseName ?? 'local');
  try {
    await LocalNotificationSchedulerService.instance.clearJanuaryReminder(
      db,
      prefs,
      cancel: _cancel,
    );
    await FigReminders(
      prefs,
      scope,
      FigAlerts(),
    ).forgetLibrary(checkActive: checkActive, cancel: _cancel);
    checkActive();
  } catch (_) {
    // SharedPreferences evicts a key before the platform confirms deletion.
    // Ensure a retry in this process can see any failed writes.
    await prefs.reload();
    rethrow;
  }
}

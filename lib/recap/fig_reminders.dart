import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/notification_service.dart';
import '../services/notification_settings_service.dart';
import '../services/resolved_app_locale.dart';
import 'preview.dart';

/// One local alarm for the active library. Nothing personalized goes into
/// the OS payload, analytics or notification text.
class FigAlerts {
  static const link = '/wild-brews/mail';
  static const _id = 0x27000001;
  bool get available =>
      !kIsWeb &&
      !previewWildBrews &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  Stream<bool> get changes =>
      NotificationSettingsService.instance.masterChanges;
  Future<bool> get master =>
      NotificationSettingsService.instance.isMasterEnabled();
  Future<bool> get allowed =>
      NotificationService.instance.hasNotificationPermission;
  Future<bool> ask() => NotificationService.instance.requestPermissions();
  Future<void> cancel() => NotificationService.instance.cancelNotification(_id);

  Future<bool> schedule(DateTime when) async {
    final l = await AppLocalizations.delegate.load(
      Locale(ResolvedAppLocale.languageCode.value ?? 'en'),
    );
    return NotificationService.instance.scheduleLocalNotification(
      id: _id,
      title: 'Timer.Coffee',
      body: l.wbMailWaiting,
      scheduledDate: when,
      payload: link,
    );
  }
}

/// One nudge per letter, with a rolling seven-day floor across this device.
/// Keep the original deadline on restarts, including after an OS rejection.
/// A passed deadline counts as delivered even if the OS suppressed the alert.
class FigReminders {
  FigReminders(this.prefs, this.scope, this.alerts);
  final SharedPreferences prefs;
  final String scope;
  final FigAlerts alerts;
  static const _pending = 'wb.mail.pending';
  static const _last = 'wb.mail.last';
  static String libraryScope(String name) =>
      'wb.mail.${sha256.convert(utf8.encode(name))}';

  // Serialise mailbox work across library switches. The OS has one alarm.
  static Future<void>? _tail;
  static Future<void> inOrder(Future<void> Function() work) {
    final task = (_tail ?? Future<void>.value()).then((_) => work());
    final done = task.catchError((Object _) {});
    _tail = done;
    return task.whenComplete(() {
      if (identical(_tail, done)) _tail = null;
    });
  }

  /// Called on confirmed library removal or a recap reset, never on sign-out.
  /// Keep the device-wide rate limit, which has no account identifier.
  Future<void> forgetLibrary({
    void Function()? checkActive,
    Future<void> Function(int)? cancel,
  }) => inOrder(() async {
    checkActive?.call();
    final pending = prefs.getStringList(_pending);
    if (pending != null &&
        pending.isNotEmpty &&
        pending.first.startsWith('$scope.')) {
      if (alerts.available) {
        await (cancel == null ? alerts.cancel() : cancel(FigAlerts._id));
      }
      checkActive?.call();
      if (!await prefs.remove(_pending)) {
        throw StateError('Could not clear the pending Fig reminder');
      }
    }
    for (final k in prefs.getKeys().where((k) => k.startsWith('$scope.'))) {
      checkActive?.call();
      if (!await prefs.remove(k)) {
        throw StateError('Could not clear Fig mail settings');
      }
    }
  });

  String get _consent => '$scope.alerts';
  bool get enabled => alerts.available && (prefs.getBool(_consent) ?? false);
  bool get available => alerts.available;

  Future<bool> setEnabled(bool value) async {
    if (!available) return false;
    if (value &&
        (!await alerts.master ||
            (!await alerts.allowed && !await alerts.ask()))) {
      return false;
    }
    return prefs.setBool(_consent, value);
  }

  Future<void> reconcile(
    String? key,
    DateTime now, {
    bool restore = false,
  }) async {
    if (!available) return;
    final pending = prefs.getStringList(_pending);
    final ms = now.millisecondsSinceEpoch;
    final due = pending?.length == 2 ? int.tryParse(pending!.last) : null;
    final target = key == null ? null : '$scope.$key';
    final allowed =
        target != null &&
        enabled &&
        await alerts.master &&
        await alerts.allowed;
    final same = due != null && pending!.first == target;
    if (due != null && due <= ms) {
      // The OS doesn't report delivery. Leave the alert in the tray while
      // the same letter is unread, and never enqueue it a second time.
      if ((prefs.getInt(_last) ?? 0) < due) await prefs.setInt(_last, due);
      final sent = '${pending!.first}.sent';
      if (prefs.getBool(sent) != true) await prefs.setBool(sent, true);
      if (same && allowed) return;
    }
    if (pending != null && (!same || !allowed)) {
      await alerts.cancel();
      await prefs.remove(_pending);
    }
    if (!allowed ||
        prefs.getBool('$target.sent') == true ||
        (same && !restore)) {
      return;
    }
    final first = prefs.getInt('$target.first') ?? ms;
    if (first == ms) await prefs.setInt('$target.first', first);
    final earliest = first + const Duration(hours: 48).inMilliseconds;
    final limit =
        (prefs.getInt(_last) ?? 0) + const Duration(days: 7).inMilliseconds;
    final deadline = same ? due : (earliest > limit ? earliest : limit);
    // A canceled alarm must never immediately fire on opting back in.
    final at = deadline > ms
        ? deadline
        : ms + const Duration(hours: 48).inMilliseconds;
    if (await alerts.schedule(DateTime.fromMillisecondsSinceEpoch(at))) {
      await prefs.setStringList(_pending, [target, at.toString()]);
    }
  }
}

import 'dart:async';

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, TableUpdateQuery;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import 'album.dart';
import 'album_reset.dart';
import 'fig_reminders.dart';
import 'preview.dart';

/// A mailbox lives as long as its library. A read on another device arrives
/// through the same prints table as a local tear.
class FigMailbox extends ChangeNotifier {
  FigMailbox(
    this.db,
    this.prefs, {
    FigAlerts? alerts,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    final prints = printsFor(db);
    final api = alerts ?? FigAlerts();
    reminders = FigReminders(prefs, _scope, api);
    _subscriptions.add(
      prints
          .tableUpdates(TableUpdateQuery.onTable(prints.recapPrints))
          .listen((_) => _changed()),
    );
    _subscriptions.add(
      db
          .tableUpdates(
            TableUpdateQuery.onAllTables([db.userStats, db.coffeeBeans]),
          )
          .listen((_) {
            if (_watchActivity) _changed(activity: true);
          }),
    );
    if (api.available) {
      _subscriptions.add(api.changes.listen((_) => _changed()));
    }
    refresh(restore: true);
  }

  final AppDatabase db;
  final SharedPreferences prefs;
  final DateTime Function() _clock;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  late final FigReminders reminders;
  late final String _scope = FigReminders.libraryScope(
    db.accountScope?.databaseName ?? 'local',
  );
  bool _disposed = false, _more = false, _read = false;
  bool _watchActivity = false;
  bool get active =>
      !_disposed && (db.accountScope?.isLocalLibraryActive ?? true);
  bool get offerReminders =>
      active && reminders.available && ((_read && _more) || reminders.enabled);
  FigEnvelope? _letter;
  int _generation = 0;
  FigEnvelope? get letter => active ? _letter : null;

  // A diary import can update many rows in quick succession. Queue at
  // most one follow-up check while the current snapshot is being read.
  bool _queued = false, _activityChanged = false;
  void _changed({bool activity = false}) {
    _activityChanged |= activity;
    if (_queued || !active) return;
    _queued = true;
    unawaited(_refresh());
  }

  Future<void> refresh({bool restore = false}) =>
      _refresh(restore: restore, checkHistory: true);

  Future<void> _refresh({bool restore = false, bool checkHistory = false}) {
    return FigReminders.inOrder(() async {
      try {
        _queued = false;
        if (!active) return;
        final now = _clock();
        // A pin, receipt or reminder setting doesn't change eligibility.
        // Check the rules on activity and on the first appearance of a pack.
        final scan = checkHistory || _activityChanged || !_watchActivity;
        _activityChanged = false;
        final mail = await Album.checkMail(db, now, checkHistory: scan);
        if (!active) return;
        final reset = _generation != mail.generation;
        if (reset) {
          _generation = mail.generation;
          clearRequest();
          _lastKey = null;
          _lastShown = null;
        }
        final changed =
            mail.letter?.key != _letter?.key ||
            mail.hasRead != _read ||
            mail.more != _more;
        _letter = mail.letter;
        _watchActivity = mail.watchActivity;
        _read = mail.hasRead;
        _more = mail.more;
        if (changed || reset) notifyListeners();
        // The reset owns cancellation until the OS acknowledges it. Ordinary
        // reconciliation could otherwise discard the pending alarm on error.
        if (_generation != 0 && await AlbumReset.pending(printsFor(db))) return;
        if (!active) return;
        await reminders.reconcile(_letter?.key, now, restore: restore);
      } catch (error) {
        // A closing library or unavailable OS scheduler must never block Finish.
        debugPrint('Fig mailbox refresh skipped (${error.runtimeType})');
      }
    });
  }

  Future<bool> toggle(bool value) async {
    if (!active || !offerReminders) return false;
    try {
      final generation = _generation;
      var saved = false;
      await FigReminders.inOrder(() async {
        if (await AlbumReset.generation(printsFor(db)) != generation ||
            !active) {
          return;
        }
        saved = await reminders.setEnabled(value);
      });
      if (!saved || !active) return false;
      notifyListeners();
      await refresh();
      return true;
    } catch (_) {
      return false;
    }
  }

  String? _lastKey;
  int? _lastShown;

  /// Called only when the fact slot wins. A failed diary write, another
  /// screen or a stale history import cannot claim a Finish delivery.
  Future<FigEnvelope?> forBrew(String uuid) async {
    if (!active) return null;
    await refresh();
    final item = letter;
    if (item == null) return null;
    final row =
        await (db.select(db.userStats)..where(
              (s) => s.statUuid.equals(uuid) & s.isDeleted.equals(false),
            ))
            .getSingleOrNull();
    final now = _clock();
    if (row == null ||
        row.createdAt.millisecondsSinceEpoch <= item.sent ||
        row.createdAt.isAfter(now) ||
        item.key != letter?.key) {
      return null;
    }
    final last = previewWildBrews ? _lastShown : prefs.getInt('$_scope.shown');
    final key = previewWildBrews ? _lastKey : prefs.getString('$_scope.key');
    if (key == item.key ||
        (last != null &&
            now.millisecondsSinceEpoch - last <
                const Duration(days: 1).inMilliseconds)) {
      return null;
    }
    return item;
  }

  Future<void> shown(FigEnvelope item) {
    final generation = _generation;
    return FigReminders.inOrder(() async {
      if (!active ||
          await AlbumReset.generation(printsFor(db)) != generation ||
          letter?.key != item.key) {
        return;
      }
      _lastKey = item.key;
      _lastShown = _clock().millisecondsSinceEpoch;
      if (!previewWildBrews) {
        await prefs.setString('$_scope.key', item.key);
        await prefs.setInt('$_scope.shown', _lastShown!);
      }
    });
  }

  String? _requested;
  void request(FigEnvelope item) => _requested = item.key;
  void clearRequest() => _requested = null;
  bool takeRequest(FigEnvelope item) {
    final matches = _requested == item.key;
    clearRequest();
    return matches;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}

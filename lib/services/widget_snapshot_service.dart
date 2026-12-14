import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../database/database.dart';
import '../models/brewing_method_model.dart';
import '../models/widget_snapshot.dart';
import '../utils/app_logger.dart';

/// Builds and publishes the Home Screen widget snapshot (audit finding
/// S08-16, phase 1): one JSON value under the key `widget.snapshot` in the
/// app group `group.timer.coffee`, handed to the native side over the
/// `com.coffee.timer/widgets` method channel, which stores it as `Data` and
/// asks WidgetKit to reload the timelines — a request, not a confirmation
/// that a tile has refreshed.
///
/// The native side of the channel lives only in the iOS Runner, so off iOS
/// every call throws `MissingPluginException`; this service is a no-op
/// there, and it never throws: that exception and a `PlatformException`
/// are caught and logged. Every write carries the snapshot whole, so the
/// extension never reads a half-updated value; `writtenAt` is taken before
/// the recipe lookups; and an empty library writes an empty snapshot rather
/// than removing the key (only a clear removes it).
///
/// Writes coalesce: a burst of ticks is one write plus one trailing. What
/// triggers them: a write at start, on resume, on a language change, and —
/// through the Drift table subscription this service sets up on its
/// `userStats`, `recipes` and `recipeLocalizations` tables — every change a
/// brew, an edit or a catalog sync commits to those tables, whether or not
/// a provider gets notified about it.
class WidgetSnapshotService {
  WidgetSnapshotService({
    required AppDatabase database,
    required String Function() localeLanguageCode,
    required List<BrewingMethodModel> brewingMethods,
    MethodChannel? channel,
    DateTime Function()? clock,
  }) : _database = database,
       _localeLanguageCode = localeLanguageCode,
       _methodNamesById = {
         for (final method in brewingMethods)
           method.brewingMethodId: method.brewingMethod,
       },
       _channel = channel ?? const MethodChannel(channelName),
       _clock = clock ?? DateTime.now {
    // One subscription covers the tables the snapshot is built from,
    // replacing the provider listeners that could only be attached once a
    // navigator existed (and gave up after ten frames without one). A
    // catalog sync that commits after start-up writes recipe rows directly
    // and notifies no provider; a table update always reaches this.
    _tableUpdates = _database
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            _database.userStats,
            _database.recipes,
            _database.recipeLocalizations,
          ]),
        )
        .listen((_) => scheduleRefresh());
  }

  static const String channelName = 'com.coffee.timer/widgets';

  final AppDatabase _database;
  final String Function() _localeLanguageCode;
  final Map<String, String> _methodNamesById;
  final MethodChannel _channel;
  final DateTime Function() _clock;

  StreamSubscription<Set<TableUpdate>>? _tableUpdates;

  bool _disposed = false;
  bool _refreshQueued = false;
  bool _clearQueued = false;
  bool _draining = false;

  /// Bumped by every clear request. A write whose read was in flight while
  /// the clear was asked for checks this before it saves, so an old
  /// account's snapshot can never land after the clear that was meant to
  /// remove it.
  int _generation = 0;

  /// Whether this platform can host widgets: the channel's native side is
  /// iOS-only. `defaultTargetPlatform` rather than `Platform.isIOS` keeps
  /// the check honest in tests; web is excluded outright.
  static bool get isPlatformSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Queues one snapshot write. Bursts collapse: while a write is running
  /// further requests set only a trailing write, so a sync that notifies
  /// several times in one turn reads the database and writes at most twice
  /// — usually once.
  void scheduleRefresh() {
    if (_disposed || !isPlatformSupported) return;
    _refreshQueued = true;
    unawaited(_drainQueue());
  }

  /// Removes the snapshot from the app group: what a sign-out with no
  /// account left needs, so the widget does not keep showing the account
  /// that just left. The clear goes through the same queue as the writes,
  /// in order — a write already in progress finishes (and skips its save:
  /// the generation no longer matches), any refresh queued before the clear
  /// is dropped, the clear is sent, and refreshes asked for after it follow.
  void clearSnapshot() {
    if (_disposed || !isPlatformSupported) return;
    _generation++;
    _refreshQueued = false;
    _clearQueued = true;
    unawaited(_drainQueue());
  }

  /// Removes the snapshot directly over the widget channel, on iOS only.
  /// Used by the account-partition shell when the local owner changes,
  /// before the next partition's database and [WidgetSnapshotService] exist.
  static Future<void> clearPlatformSnapshot({MethodChannel? channel}) async {
    if (!isPlatformSupported) return;
    final target = channel ?? const MethodChannel(channelName);
    try {
      await target.invokeMethod<void>('clearWidgetSnapshot');
    } on PlatformException catch (error) {
      AppLogger.warning('Widget snapshot clear failed', errorObject: error);
    } on MissingPluginException catch (error) {
      AppLogger.warning('Widget snapshot clear failed', errorObject: error);
    }
  }

  /// Stops the service: the table subscription is cancelled and a write
  /// already running publishes nothing further, so a partition switch
  /// (sign-out, account switch) cannot have the old account's snapshot
  /// land after the new one.
  void dispose() {
    _disposed = true;
    unawaited(_tableUpdates?.cancel());
  }

  Future<void> _drainQueue() async {
    // The no-op is in cost as well as in effect: off iOS nothing here
    // touches the database.
    if (!isPlatformSupported) return;
    if (_draining) return;
    _draining = true;
    try {
      while (!_disposed && (_clearQueued || _refreshQueued)) {
        if (_clearQueued) {
          _clearQueued = false;
          await _sendClear();
          continue;
        }
        _refreshQueued = false;
        try {
          await _writeSnapshot();
        } catch (error, stackTrace) {
          AppLogger.warning(
            'Could not write the widget snapshot',
            errorObject: error,
            stackTrace: stackTrace,
          );
        }
      }
    } finally {
      _draining = false;
    }
  }

  Future<void> _writeSnapshot() async {
    final generation = _generation;
    final locale = _localeLanguageCode();
    // The diary's own query: non-deleted brews, newest first, names
    // resolved from the library in the app's current language. One pass
    // gives every field of the snapshot; nothing in it looks past the
    // newest 64 brews, so the query fetches no more than those.
    final entries = await _database.userStatsDao.fetchDiaryEntries(
      locale,
      limit: widgetSnapshotMaxRecentBrewTimes,
    );
    if (_disposed || generation != _generation) return;
    // `writtenAt` is sampled before the recipe lookups below, so the
    // snapshot's clock is when the read started, not dragged along by
    // however long resolving the recipes takes.
    final snapshot = await buildWidgetSnapshot(
      entries: entries,
      localeLanguageCode: locale,
      writtenAtEpochSeconds: _clock().millisecondsSinceEpoch / 1000.0,
      resolveRecipe: _resolveRecipe,
      methodNameFor: (methodId) => _methodNamesById[methodId],
    );
    if (_disposed || generation != _generation) return;
    // The partition this database belongs to may have been switched away
    // from while the read ran. Nothing lands after the clear that follows:
    // if this partition is no longer the active one, the save is skipped.
    if (_database.accountScope?.isLocalLibraryActive == false) return;
    await _save(jsonEncode(snapshot.toJson()));
  }

  /// Whether a brew's recipe still resolves to a live recipe row, with the
  /// recipe's own method id. One light query per distinct recipe id: the
  /// builder memoises, and its `lastRecipe` walk stops at the first hit.
  Future<WidgetSnapshotRecipe?> _resolveRecipe(String recipeId) async {
    final row =
        await (_database.select(_database.recipes)
              ..where(
                (recipes) =>
                    recipes.id.equals(recipeId) &
                    recipes.isDeleted.equals(false),
              ))
            .getSingleOrNull();
    if (row == null) return null;
    return WidgetSnapshotRecipe(methodId: row.brewingMethodId);
  }

  Future<void> _sendClear() async {
    try {
      await _channel.invokeMethod<void>('clearWidgetSnapshot');
    } on PlatformException catch (error) {
      _logNativeFailure('clear', error);
    } on MissingPluginException catch (error) {
      _logNativeFailure('clear', error);
    }
  }

  Future<void> _save(String json) async {
    if (!isPlatformSupported) return;
    try {
      await _channel.invokeMethod<void>('saveWidgetSnapshot', json);
    } on PlatformException catch (error) {
      _logNativeFailure('save', error);
    } on MissingPluginException catch (error) {
      _logNativeFailure('save', error);
    }
  }

  void _logNativeFailure(String action, Object error) {
    AppLogger.warning(
      'Widget snapshot $action failed',
      errorObject: error,
    );
  }
}

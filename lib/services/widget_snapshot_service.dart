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
/// reloads the WidgetKit timelines.
///
/// No-op on every platform but iOS — the native side exists only in the
/// Runner — and it never throws: a `MissingPluginException` (tests, and an
/// iOS build without phase 2's widget extension) and a `PlatformException`
/// are caught. Every write carries the snapshot whole, so the extension
/// never reads a half-updated value.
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
       _clock = clock ?? DateTime.now;

  static const String channelName = 'com.coffee.timer/widgets';

  final AppDatabase _database;
  final String Function() _localeLanguageCode;
  final Map<String, String> _methodNamesById;
  final MethodChannel _channel;
  final DateTime Function() _clock;

  bool _disposed = false;
  bool _refreshQueued = false;
  bool _draining = false;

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
    if (_disposed) return;
    _refreshQueued = true;
    unawaited(_drainQueue());
  }

  /// The awaited counterpart of [scheduleRefresh]: queues a write and
  /// returns once everything queued has been written. Overlapping calls
  /// collapse into the running loop.
  Future<void> refresh() {
    _refreshQueued = true;
    return _drainQueue();
  }

  /// Removes the snapshot from the app group and reloads the timelines:
  /// what a sign-out with no account left needs, so the widget does not
  /// keep showing the account that just left.
  Future<void> clearSnapshot() async {
    if (!isPlatformSupported) return;
    try {
      await _channel.invokeMethod<void>('clearWidgetSnapshot');
    } on PlatformException catch (error) {
      _logNativeFailure('clear', error);
    } on MissingPluginException catch (error) {
      _logNativeFailure('clear', error);
    }
  }

  /// Stops the service: a write already running publishes nothing further,
  /// so a partition switch (sign-out, account switch) cannot have the old
  /// account's snapshot land after the new one.
  void dispose() {
    _disposed = true;
  }

  Future<void> _drainQueue() async {
    // The no-op is in cost as well as in effect: off iOS nothing here
    // touches the database.
    if (!isPlatformSupported) return;
    if (_draining) return;
    _draining = true;
    try {
      while (!_disposed && _refreshQueued) {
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
    final locale = _localeLanguageCode();
    // The diary's own query: non-deleted brews, newest first, names
    // resolved from the library in the app's current language. One pass
    // gives every field of the snapshot; nothing in it looks past the
    // newest 64 brews, so the query fetches no more than those.
    final entries = await _database.userStatsDao.fetchDiaryEntries(
      locale,
      limit: widgetSnapshotMaxRecentBrewTimes,
    );
    if (_disposed) return;
    final snapshot = await buildWidgetSnapshot(
      entries: entries,
      localeLanguageCode: locale,
      writtenAtEpochSeconds: _clock().millisecondsSinceEpoch / 1000.0,
      resolveRecipe: _resolveRecipe,
      methodNameFor: (methodId) => _methodNamesById[methodId],
    );
    if (_disposed) return;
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

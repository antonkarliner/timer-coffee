import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../database/database.dart';
import 'reset_reminders.dart';

/// This local acknowledgement belongs to the account partition. Keeping it
/// beside the prints lets SQLite commit the wipe and the new counter together.
abstract final class AlbumReset {
  static const key = 'sync:reset';
  static const _pending = 'pending';

  static Future<RecapPrint?> _marker(AppDatabase db) => (db.select(
    db.recapPrints,
  )..where((p) => p.editionKey.equals(key))).getSingleOrNull();

  static Future<int> generation(AppDatabase db) async =>
      (await _marker(db))?.cloudRevision ?? 0;

  static Future<bool> pending(AppDatabase db) async =>
      (await _marker(db))?.snapshot == _pending;

  // Only an explicit signal from this owner's authenticated RPC can reset
  // the library. Empty pulls, network errors and obsolete replies never do.
  static Future<bool> accept(
    AppDatabase db,
    PostgrestException error,
    int sent,
    bool Function() active,
  ) async {
    if (!active() ||
        error.code != 'WB001' ||
        error.message != 'Wild Brews reset required' ||
        error.details is! String) {
      return false;
    }
    final details = jsonDecode(error.details as String);
    if (details is! Map ||
        details['owner'] is! String ||
        details['owner'] != db.accountScope?.userId) {
      return false;
    }
    final next = details['generation'];
    if (next is! int || next <= sent || next > 9007199254740991) return false;
    return db.transaction(() async {
      if (await generation(db) != sent || !active()) return false;
      await db.delete(db.recapPrints).go();
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: key,
              snapshot: _pending,
              cloudRevision: Value(next),
            ),
          );
      if (!active()) throw StateError('Inactive library');
      return true;
    });
  }

  /// Resume after a quit between SQLite commit and OS cancellation. Never
  /// wait on the notification queues while holding the print transaction.
  static Future<void> finish(AppDatabase db, RecapPrint? marker) async {
    if (marker == null || marker.snapshot != _pending) return;
    await clearRecapReminders(db);
    await (db.update(db.recapPrints)..where(
          (p) =>
              p.editionKey.equals(key) &
              p.cloudRevision.equals(marker.cloudRevision!) &
              p.snapshot.equals(_pending),
        ))
        .write(const RecapPrintsCompanion(snapshot: Value('done')));
  }
}

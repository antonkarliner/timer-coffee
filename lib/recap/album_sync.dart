import 'dart:async';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import '../config/network_timeouts.dart';
import '../database/database.dart';
import 'album_reset.dart';
import 'diary.dart';
import 'letters.dart';
import 'preview.dart';

/// A library owns its network credentials, local queue and outstanding calls.
/// Only explicit pin edits and previously unacknowledged prints go upstream.
/// An empty batch restores a new device without relying on its diary.
class AlbumSync {
  static final _tails = Expando<Future<bool>>();

  // Keep the last attempted revision and value across taps and restarts.
  // Only the UUID changes on a new tap. No part of this token is uploaded.
  static String newPinEdit(String? pending) => [
    const Uuid().v4(),
    if (pending != null) ...pending.split(':').skip(1),
  ].join(':');

  static Future<Map<String, RecapPrint>> _prepare(
    AppDatabase db,
    Set<String> attempts,
  ) => db.transaction(() async {
    final before = <String, RecapPrint>{};
    for (var p in await db.select(db.recapPrints).get()) {
      final edit = p.pinEdit;
      if (edit != null && !edit.contains(':')) {
        // Write ahead of the request. A lost reply can also be a quit
        // after commit, before any response reaches this library.
        final attempt = Value(
          '$edit:${(p.cloudRevision ?? 0) + 1}:${p.pinned}',
        );
        await (db.update(db.recapPrints)
              ..where((r) => r.editionKey.equals(p.editionKey)))
            .write(RecapPrintsCompanion(pinEdit: attempt));
        attempts.add(p.editionKey);
        p = p.copyWith(pinEdit: attempt);
      }
      before[p.editionKey] = p;
    }
    return before;
  });

  static bool signedIn(AppDatabase db) {
    if (previewWildBrews) return false;
    final s = db.accountScope;
    return s != null &&
        s.isLocalLibraryActive &&
        s.isActive &&
        s.currentUser?.isAnonymous == false;
  }

  static Future<bool> run(AppDatabase db, {bool refresh = false}) {
    if (!signedIn(db)) return Future.value(false);
    final prior = _tails[db];
    if (refresh && prior != null) return prior;
    final next = _transfer(db, prior);
    _tails[db] = next;
    unawaited(
      next.then((_) {
        if (identical(_tails[db], next)) _tails[db] = null;
      }),
    );
    return next;
  }

  static bool _marker(String key) =>
      RegExp(r'^202[456]:(opened|sealed)$').hasMatch(key);

  static bool _valid(String key, String snapshot) {
    if (_marker(key)) return snapshot == '1';
    if (FigPost.marker(key, snapshot)) return true;
    if (key.contains(':stamp.')) return readStamp(key, snapshot) != null;
    if (!RegExp(r'^202[456]:wb\.[0-9]{3}$').hasMatch(key)) return false;
    return Award.decode(snapshot)?.design.key == key;
  }

  static Future<bool> _transfer(
    AppDatabase db,
    Future<bool>? prior, {
    bool allowReset = true,
  }) async {
    try {
      if (prior != null) await prior;
      if (!signedIn(db)) return false;
      final attempts = <String>{};
      final before = await _prepare(db, attempts);
      final marker = before.remove(AlbumReset.key);
      final generation = marker?.cloudRevision ?? 0;
      if (!signedIn(db)) return false;
      await AlbumReset.finish(db, marker);
      // Until the server accepts our Host, local ordinals could describe
      // completely different letters. First reconcile the immutable deal.
      final pendingHost = before[FigPost.hostKey]?.cloudRevision == null;
      final changes = [
        for (final p in before.values)
          if ((p.cloudRevision == null || p.pinEdit != null) &&
              (!pendingHost || !FigPost.ordinal(p.editionKey)) &&
              _valid(p.editionKey, p.snapshot))
            {
              'edition_key': p.editionKey,
              if (p.cloudRevision == null) 'snapshot': p.snapshot,
              'pinned': p.pinned,
              'base_revision': p.cloudRevision,
            },
      ];
      // The RPC accepts at most 256 writes and returns the complete album.
      // Keep old prints and pins syncing even before the new constraint
      // rolls out. Unacknowledged mail and stamps stay in the local queue.
      Future<List> send(List<Map<String, Object?>> rows) async {
        late List result;
        for (int i = 0; i == 0 || i < rows.length; i += 256) {
          if (!signedIn(db)) throw StateError('Inactive library');
          final batch = rows.skip(i).take(256).toList();
          try {
            result =
                await db.accountScope!.client
                        .rpc(
                          'sync_recap_prints',
                          params: {
                            'p_changes': generation == 0
                                ? batch
                                : {'generation': generation, 'changes': batch},
                          },
                        )
                        .timeout(NetworkTimeouts.smallSync)
                    as List;
          } on PostgrestException catch (error) {
            if (error.code == 'WB001') rethrow;
            // A rejected RPC did not commit. Do not mistake another phone's
            // matching edit for ours. Keep evidence of earlier lost replies
            // and of writes we are about to resend on an older schema.
            if (error.code != '23514' && attempts.isNotEmpty && signedIn(db)) {
              await db.transaction(() async {
                if (await AlbumReset.generation(db) != generation) return;
                await db.batch((b) {
                  for (final op in batch) {
                    final key = op['edition_key'] as String;
                    if (!attempts.contains(key)) continue;
                    b.update(
                      db.recapPrints,
                      RecapPrintsCompanion(pinEdit: Value(newPinEdit(null))),
                      where: (r) =>
                          r.editionKey.equals(key) & r.pinEdit.isNotNull(),
                    );
                  }
                });
              });
            }
            rethrow;
          }
        }
        return result;
      }

      // A server can support letters but not yet partial letters. Keep
      // syncing everything it accepts without losing the remaining queue.
      var supported = changes;
      late List response;
      while (true) {
        try {
          response = await send(supported);
          break;
        } on PostgrestException catch (error) {
          if (error.code == 'WB001') {
            if (!allowReset ||
                !await AlbumReset.accept(
                  db,
                  error,
                  generation,
                  () => signedIn(db),
                )) {
              return false;
            }
            // Discard the entire old batch. A different phone may already
            // have started a fresh album since the reset.
            return await _transfer(db, null, allowReset: false);
          }
          if (error.code != '23514') rethrow;
          final hasSeen = supported.any(
            (r) => (r['edition_key'] as String).startsWith('2026:seen.'),
          );
          final fallback = supported.where((r) {
            final key = r['edition_key'] as String;
            if (hasSeen) return !key.startsWith('2026:seen.');
            return _marker(key) || key.contains(':wb.');
          }).toList();
          if (fallback.length == supported.length) rethrow;
          supported = fallback;
        }
      }
      if (!signedIn(db)) return false;
      final remote = <String, RecapPrint>{};
      for (final row in response) {
        final key = row['edition_key'] as String;
        final snapshot = row['snapshot'] as String;
        final revision = row['revision'] as int;
        // A newer client can have extra designs. Never replace or delete them.
        if (revision < 1 || !_valid(key, snapshot)) continue;
        remote[key] = RecapPrint(
          editionKey: key,
          snapshot: snapshot,
          cloudRevision: revision,
          pinned: row['pinned'] as bool,
        );
      }

      // Never hold a SQLite transaction open across the network.
      var retryMail = false, retryPin = false;
      final ok = await db.transaction(() async {
        if (!signedIn(db)) return false;
        final current = {
          for (final p in await db.select(db.recapPrints).get())
            p.editionKey: p,
        };
        if (!signedIn(db) ||
            (current[AlbumReset.key]?.cloudRevision ?? 0) != generation) {
          return false;
        }
        final retained = remote[FigPost.hostKey]?.snapshot;
        final localHost = current[FigPost.hostKey]?.snapshot;
        if (retained != null && localHost != null && retained != localHost) {
          final rekeyed = FigPost.transfer({
            for (final p in current.values) p.editionKey: p.snapshot,
          }, retained);
          final old = current.keys.where(FigPost.ordinal).toList();
          await (db.delete(
            db.recapPrints,
          )..where((p) => p.editionKey.isIn(old))).go();
          for (final k in old) {
            current.remove(k);
          }
          for (final e in rekeyed.entries) {
            if (remote.containsKey(e.key)) continue;
            await db
                .into(db.recapPrints)
                .insert(
                  RecapPrintsCompanion.insert(
                    editionKey: e.key,
                    snapshot: e.value,
                  ),
                  mode: InsertMode.insertOrIgnore,
                );
            retryMail = true;
          }
        } else if (retained != null && pendingHost) {
          retryMail = current.keys.any(
            (key) => FigPost.ordinal(key) && !remote.containsKey(key),
          );
        }
        await db.batch((b) {
          for (final entry in remote.entries) {
            final key = entry.key, server = entry.value, local = current[key];
            if (local == null &&
                before.containsKey(key) &&
                !FigPost.ordinal(key)) {
              continue;
            }
            if ((local?.cloudRevision ?? 0) > server.cloudRevision!) continue;
            // A lost reply leaves the second tap based on the old revision.
            // Rebase once, only on the exact expected first edit. Ordinary
            // stale edits and later revisions still take the server state.
            final replay =
                local != null &&
                local.pinned != server.pinned &&
                local.snapshot == server.snapshot &&
                (local.cloudRevision ?? 0) + 1 == server.cloudRevision &&
                local.pinEdit?.endsWith(
                      ':${server.cloudRevision}:${server.pinned}',
                    ) ==
                    true;
            // Another tap while we were waiting already has a queued sync.
            final changed =
                local != null && local.pinEdit != before[key]?.pinEdit;
            if (replay && !changed) retryPin = true;
            final merged = local != null && (changed || replay)
                ? server.copyWith(
                    pinned: local.pinned,
                    pinEdit: Value(local.pinEdit?.split(':').first),
                  )
                : server;
            if (local != merged) {
              b.insert(
                db.recapPrints,
                merged,
                mode: InsertMode.insertOrReplace,
              );
            }
          }
        });
        return signedIn(db) &&
            changes.every((c) => remote.containsKey(c['edition_key']));
      });
      if ((retryMail || retryPin) && signedIn(db)) {
        return await _transfer(db, null, allowReset: allowReset);
      }
      return ok;
    } catch (_) {
      // The persisted rows are the retry queue. Never log the payload.
      return false;
    }
  }
}

import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';
import '../services/supporter_status_service.dart';
import 'album_sync.dart';
import 'diary.dart';
import 'earn.dart';
import 'edition.dart';

class Album extends ChangeNotifier {
  Album(
    this.db,
    this.diary,
    this.labels,
    this.bagNames,
    this.recipes,
    this.supported,
  );
  final AppDatabase db;
  final Diary diary;
  final Map<String, String> labels, bagNames;
  final Map<String, Recipe> recipes;
  final bool supported;
  final cards = <int, Award>{};
  final pins = <int>{};
  bool opened = false;
  bool kept = false;
  final openedArchives = <int>{};
  bool confirmed = false;
  bool syncing = false;
  bool get signedIn => AlbumSync.signedIn(db);
  Iterable<int> get archives => [2025, 2024].where(
    (year) =>
        diary.earlier.containsKey(year) ||
        cards.values.any((p) => p.design.year == year),
  );
  String? booking;
  static const reservationKey = '2026:reservation';
  static const openKey = '2026:opened';
  static const keptKey = '2026:sealed';
  bool get active => db.accountScope?.isLocalLibraryActive ?? true;

  static Future<Album> load(
    AppDatabase db,
    String locale, {
    DateTime? today,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final confirmed = await AlbumSync.run(db, refresh: true);
    final now = today ?? DateTime.now();
    return db.transaction(() async {
      final rows =
          await (db.select(db.userStats)
                ..where(
                  (s) =>
                      s.isDeleted.equals(false) &
                      s.createdAt.isBiggerOrEqualValue(DateTime(2024)) &
                      s.createdAt.isSmallerThanValue(DateTime(2027)),
                )
                ..orderBy([
                  (s) => OrderingTerm.asc(s.createdAt),
                  (s) => OrderingTerm.asc(s.statUuid),
                ]))
              .get();
      final beans = await (db.select(
        db.coffeeBeans,
      )..where((t) => t.isDeleted.equals(false))).get();
      final recipes = await (db.select(
        db.recipes,
      )..where((t) => t.isDeleted.equals(false))).get();
      final byId = {for (final r in recipes) r.id: r};
      final names = await (db.select(
        db.recipeLocalizations,
      )..where((t) => t.locale.isIn(['en', locale]))).get();
      final labels = {
        for (final r in names)
          if (r.locale == 'en') r.recipeId: r.name,
        for (final r in names)
          if (r.locale == locale) r.recipeId: r.name,
      };
      final diary = Diary(
        [
          for (final r in rows)
            Cup(
              r.createdAt.toLocal(),
              r.brewingMethodId,
              r.recipeId,
              r.coffeeAmount.isFinite ? r.coffeeAmount : 0,
              r.waterAmount.isFinite ? r.waterAmount : 0,
              balance: r.tasteBalance,
              bag: r.coffeeBeansUuid,
              timer: r.entrySource == 0,
              custom: byId[r.recipeId]?.vendorId?.startsWith('usr-') == true,
            ),
        ],
        [
          for (final b in beans)
            if (bagDate(b.beansUuid) case final at?)
              (id: b.beansUuid, at: at, roaster: b.roaster),
        ],
        now,
      );
      final album = Album(
        db,
        diary,
        labels,
        {for (final b in beans) b.beansUuid: b.name},
        byId,
        SupporterStatusService(prefs: prefs).hasSupported,
      );
      await album._read();
      album.confirmed = confirmed;
      return album;
    });
  }

  Future<void> _read() async {
    final rows = await db.select(db.recapPrints).get();
    cards.clear();
    pins.clear();
    openedArchives.clear();
    opened = false;
    kept = false;
    booking = null;
    for (final r in rows) {
      if (r.editionKey == '2024:opened' || r.editionKey == '2025:opened') {
        openedArchives.add(int.parse(r.editionKey.substring(0, 4)));
        continue;
      }
      if (r.editionKey == keptKey) {
        kept = true;
        continue;
      }
      if (r.editionKey == openKey) {
        opened = true;
        continue;
      }
      if (r.editionKey == reservationKey) {
        booking = r.snapshot;
        continue;
      }
      final card = Award.decode(r.snapshot);
      if (card == null || card.design.key != r.editionKey) continue;
      cards[card.no] = card;
      if (r.pinned) pins.add(card.no);
    }
  }

  Future<void> sync({bool refresh = false}) async {
    if (!active || !signedIn) return;
    final token = ++_request;
    syncing = true;
    notifyListeners();
    final ok = await AlbumSync.run(db, refresh: refresh);
    if (token != _request || !active) return;
    try {
      await _read();
      confirmed = ok;
    } finally {
      if (token == _request) {
        syncing = false;
        notifyListeners();
      }
    }
  }

  int _request = 0;

  /// Visiting Explore must never open or freeze the main pack. The check and
  /// insert share one local transaction, including when two visits coincide.
  static Future<Award?> discoverScout(
    AppDatabase db, {
    required bool Function() visible,
  }) async {
    bool active() =>
        (db.accountScope?.isLocalLibraryActive ?? true) && visible();
    if (!active()) return null;
    final key = edition[112]!.key;
    final award = await db.transaction<Award?>(() async {
      final rows = await (db.select(
        db.recapPrints,
      )..where((r) => r.editionKey.isIn([openKey, key]))).get();
      if (rows.length != 1 || rows.single.editionKey != openKey || !active()) {
        return null;
      }
      final card = Award(112, DateTime.now(), '✦');
      await db
          .into(db.recapPrints)
          .insert(
            RecapPrintsCompanion.insert(
              editionKey: key,
              snapshot: card.encode(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      return card;
    });
    if (award != null && AlbumSync.signedIn(db)) unawaited(AlbumSync.run(db));
    return award;
  }

  Future<void> collect({bool keep = false, int year = 2026}) async {
    if (!active) return;
    if (year != 2026 && !archives.contains(year)) return;
    // Replaying on a fresh install must never issue a replacement pack
    // against an empty, partially restored or differently zoned diary.
    final frozen = year == 2026
        ? opened || kept
        : openedArchives.contains(year);
    final earned = frozen ? <int, Award>{} : earn(diary);
    // Store eligible back issues with the initial pack. Their independent
    // opened markers stay absent until the collector tears each wrapper.
    if (year != 2026) earned.removeWhere((_, a) => a.design.year != year);
    await db.transaction(() async {
      await db.batch((b) {
        for (final a in earned.values) {
          b.insert(
            db.recapPrints,
            RecapPrintsCompanion.insert(
              editionKey: a.design.key,
              snapshot: a.encode(),
            ),
            mode: InsertMode.insertOrIgnore,
          );
        }
        b.insert(
          db.recapPrints,
          RecapPrintsCompanion.insert(
            editionKey: keep ? keptKey : '$year:opened',
            snapshot: '1',
          ),
          mode: InsertMode.insertOrIgnore,
        );
      });
      await _read();
    });
    if (active) {
      confirmed = false;
      notifyListeners();
      await sync();
    }
  }

  Future<void> pin(int no) async {
    if (!active || !cards.containsKey(no)) return;
    final add = !pins.contains(no);
    await (db.update(
      db.recapPrints,
    )..where((p) => p.editionKey.equals(edition[no]!.key))).write(
      RecapPrintsCompanion(
        pinned: Value(add),
        pinEdit: Value(const Uuid().v4()),
      ),
    );
    if (add) {
      pins.add(no);
    } else {
      pins.remove(no);
    }
    confirmed = false;
    notifyListeners();
    await sync();
  }

  Future<void> reserve(String? id) async {
    if (!active) return;
    if (id == null) {
      await (db.delete(
        db.recapPrints,
      )..where((p) => p.editionKey.equals(reservationKey))).go();
    } else {
      await db
          .into(db.recapPrints)
          .insertOnConflictUpdate(
            RecapPrintsCompanion.insert(
              editionKey: reservationKey,
              snapshot: id,
            ),
          );
    }
    booking = id;
    notifyListeners();
  }
}

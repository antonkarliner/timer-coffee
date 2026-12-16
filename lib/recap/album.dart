import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../services/supporter_status_service.dart';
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
      return album;
    });
  }

  Future<void> _read() async {
    final rows = await db.select(db.recapPrints).get();
    cards.clear();
    pins.clear();
    opened = false;
    kept = false;
    booking = null;
    for (final r in rows) {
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

  Future<void> collect({bool scout = false, bool keep = false}) async {
    if (!active) return;
    final earned = earn(diary);
    if (scout) earned[112] = Award(112, DateTime.now(), '✦');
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
            editionKey: keep ? keptKey : openKey,
            snapshot: '1',
          ),
          mode: InsertMode.insertOrIgnore,
        );
      });
      await _read();
    });
    if (active) notifyListeners();
  }

  Future<void> pin(int no) async {
    if (!active || !cards.containsKey(no)) return;
    final add = !pins.contains(no);
    await (db.update(db.recapPrints)
          ..where((p) => p.editionKey.equals(edition[no]!.key)))
        .write(RecapPrintsCompanion(pinned: Value(add)));
    if (add) {
      pins.add(no);
    } else {
      pins.remove(no);
    }
    notifyListeners();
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
